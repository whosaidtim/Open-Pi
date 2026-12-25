import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DiscoveredHost {
  const DiscoveredHost({
    required this.host,
    required this.port,
    required this.source,
    this.banner,
    this.hostname,
  });

  final String host;
  final int port;
  final String source;
  final String? banner;

  /// Über mDNS ermittelter Hostname (z. B. „raspberrypi.local“), falls
  /// der Responder ihn mitgeliefert hat.
  final String? hostname;

  String get key => '$host:$port';

  /// Anzeigeform „IP:Port“, z. B. „192.168.178.95:22“.
  String get endpoint => '$host:$port';

  /// Lesbare SSH-Server-Software aus dem Banner, z. B.
  /// „SSH-2.0-OpenSSH_9.2p1 Debian-2+deb12u7“ →
  /// „OpenSSH 9.2p1 Debian-2+deb12u7“.
  String? get softwareLabel {
    final b = banner;
    if (b == null || !b.startsWith('SSH-')) return null;
    final firstDash = b.indexOf('-');
    if (firstDash < 0) return null;
    final secondDash = b.indexOf('-', firstDash + 1);
    final raw = secondDash < 0
        ? b.substring(firstDash + 1)
        : b.substring(secondDash + 1);
    final label = raw.replaceAll('_', ' ').trim();
    return label.isEmpty ? null : label;
  }

  @override
  bool operator ==(Object other) => other is DiscoveredHost && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

const _multicastChannel = MethodChannel('de.whosaidtim.openpi/multicast');

Future<void> _acquireMulticastLock() async {
  if (!Platform.isAndroid) return;
  try {
    // Der native Code erwirbt den Lock auf einem Hintergrund-Thread und
    // antwortet erst, wenn er aktiv ist – mit Timeout, damit die Suche
    // nie am Lock hängen bleibt.
    await _multicastChannel
        .invokeMethod<bool>('acquire')
        .timeout(const Duration(seconds: 3));
  } catch (_) {
    // Ohne Lock funktionieren Subnetz- und Hostnamen-Suche trotzdem.
  }
}

Future<void> _releaseMulticastLock() async {
  if (!Platform.isAndroid) return;
  try {
    await _multicastChannel
        .invokeMethod<bool>('release')
        .timeout(const Duration(seconds: 2));
  } catch (_) {}
}

bool _isIpv4(String input) {
  final parts = input.trim().split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return false;
    if (p.length > 1 && p.startsWith('0')) return false;
  }
  return true;
}

/// Eine ermittelte Netzwerkschnittstelle mit ihrer /24-Basis.
class _LanInterface {
  const _LanInterface({
    this.iface,
    required this.address,
    required this.subnetBase,
  });

  final NetworkInterface? iface;
  final InternetAddress address;
  final String subnetBase;

  String get broadcastAddress => '$subnetBase.255';
}

const _virtualHints = [
  'vethernet',
  'hyper-v',
  'vmware',
  'virtualbox',
  'vbox',
  'docker',
  'wsl',
  'tap',
  'tun',
  'vpn',
  'tailscale',
  'zerotier',
  'loopback',
  'rmnet',
  'ccmni',
  'pdp',
  'dummy',
  'sit',
  'ip6tnl',
  'clat',
  'p2p',
];

_LanInterface _lanFor(String ip, NetworkInterface? iface) {
  final parts = ip.split('.');
  return _LanInterface(
    iface: iface,
    address: InternetAddress(ip),
    subnetBase: '${parts[0]}.${parts[1]}.${parts[2]}',
  );
}

/// Ermittelt die zu durchsuchenden /24-Netze. Bevorzugt wird die vom
/// nativen Android-Code gelieferte WLAN-/Ethernet-Adresse; nur ohne sie
/// werden die Interfaces aufgezählt (läuft im Hintergrund-Isolat, daher
/// darf das dort auch etwas dauern).
Future<List<_LanInterface>> _resolveInterfaces(String? primaryIp) async {
  if (primaryIp != null && _isIpv4(primaryIp)) {
    return [_lanFor(primaryIp, null)];
  }
  try {
    final all = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    ).timeout(const Duration(seconds: 4));
    final candidates = <(_LanInterface, int)>[];
    for (final iface in all) {
      final lower = iface.name.toLowerCase();
      if (_virtualHints.any(lower.contains)) continue;
      for (final addr in iface.addresses) {
        if (!_isIpv4(addr.address)) continue;
        final parts = addr.address.split('.');
        final a = int.tryParse(parts[0]) ?? -1;
        final b = int.tryParse(parts[1]) ?? -1;
        if (a <= 0 || a >= 224 || a == 127) continue;
        if (a == 169 && b == 254) continue;
        var score = 0;
        if (lower.startsWith('wlan') ||
            lower.startsWith('eth') ||
            lower.startsWith('en')) {
          score += 5;
        }
        if (a == 192 && b == 168) {
          score += 30;
        } else if (a == 10) {
          score += 20;
        } else if (a == 172 && b >= 16 && b <= 31) {
          score += 20;
        } else {
          score -= 10;
        }
        candidates.add((_lanFor(addr.address, iface), score));
      }
    }
    if (candidates.isEmpty) return const [];
    candidates.sort((x, y) => y.$2.compareTo(x.$2));
    final bestScore = candidates.first.$2;
    final result = <_LanInterface>[];
    final usedSubnets = <String>{};
    for (final (lan, score) in candidates) {
      if (score < bestScore) break;
      if (usedSubnets.add(lan.subnetBase)) result.add(lan);
    }
    return result;
  } catch (_) {
    return const [];
  }
}

enum _Outcome { found, closed, retry }

class _ProbeResult {
  const _ProbeResult(this.outcome, this.host);
  final _Outcome outcome;
  final DiscoveredHost? host;
}

/// Prüft einen Host auf einem SSH-Port und liefert Ergebnis + Ursache.
Future<_ProbeResult> _probeHostDetailed(
  String host,
  int port,
  String source, {
  required int connectTimeoutMs,
  String? hostname,
}) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      timeout: Duration(milliseconds: connectTimeoutMs),
    );
  } on SocketException catch (e) {
    final code = e.osError?.errorCode;
    // Verbindung abgelehnt: Host antwortet, Port ist aber zu.
    if (code == 111 || code == 10061 || code == 61) {
      return const _ProbeResult(_Outcome.closed, null);
    }
    return const _ProbeResult(_Outcome.retry, null);
  } catch (_) {
    return const _ProbeResult(_Outcome.retry, null);
  }
  try {
    var banner = '';
    try {
      final data = await socket.first.timeout(
        const Duration(milliseconds: 800),
      );
      banner = String.fromCharCodes(data).trim();
    } catch (_) {
      banner = '';
    }
    if (banner.startsWith('SSH-')) {
      return _ProbeResult(
        _Outcome.found,
        DiscoveredHost(
          host: host,
          port: port,
          source: source,
          banner: banner,
          hostname: hostname,
        ),
      );
    }
    if (banner.isEmpty) {
      return _ProbeResult(
        _Outcome.found,
        DiscoveredHost(
          host: host,
          port: port,
          source: '$source · Port offen',
          hostname: hostname,
        ),
      );
    }
    return const _ProbeResult(_Outcome.closed, null);
  } finally {
    socket.destroy();
  }
}

/// Kompatibilitäts-Wrapper: Liefert nur das SSH-Banner (oder null).
Future<String?> probeSshBanner(String host, int port) async {
  final result = await _probeHostDetailed(
    host,
    port,
    'Probe',
    connectTimeoutMs: 1500,
  );
  final banner = result.host?.banner;
  return (banner != null && banner.startsWith('SSH-')) ? banner : null;
}

/// Zustand eines laufenden Scans inklusive Deduplizierung.
class _ScanState {
  _ScanState(this.send);

  final void Function(Map<String, Object?> message) send;
  final Set<String> seen = {};
  final Map<String, _Outcome> outcomes = {};

  /// Über mDNS gelernte Zuordnung IP → Hostname (z. B. „raspberrypi.local“).
  final Map<String, String> hostNamesByIp = {};

  void add(DiscoveredHost host) {
    if (seen.add(host.key)) {
      send({
        'type': 'found',
        'host': host.host,
        'port': host.port,
        'source': host.source,
        'banner': host.banner,
        'hostname': host.hostname,
      });
    }
  }

  void progress(String status, int scanned, int total) {
    send({
      'type': 'progress',
      'status': status,
      'scanned': scanned,
      'total': total,
    });
  }

  /// Diagnoseausgabe – landet über den Haupt-Isolat-Callback im Logcat.
  /// Nur im Debug-Build aktiv (kDebugMode ist konstant, wird im Release
  /// herausoptimiert).
  void log(String message) {
    if (!kDebugMode) return;
    send({'type': 'log', 'message': message});
  }
}

/// Prüft eine Hostliste in Batches. Jede Einzelprüfung ist zusätzlich
/// hart begrenzt, sodass ein Batch immer zügig abgeschlossen wird.
Future<void> _probeList(
  List<String> hosts,
  int port,
  String source,
  _ScanState state, {
  required int concurrency,
  required int connectTimeoutMs,
  required bool Function() isCancelled,
  void Function(int done, int total)? onProgress,
}) async {
  if (hosts.isEmpty) return;
  final hardLimit = Duration(milliseconds: connectTimeoutMs + 700);
  var done = 0;
  for (var i = 0; i < hosts.length; i += concurrency) {
    if (isCancelled()) return;
    final batch = hosts.sublist(i, min(i + concurrency, hosts.length));
    if (i == 0) {
      state.log('$source: erster Batch mit ${batch.length} Hosts …');
    }
    final results = await Future.wait(
      batch.map((h) async {
        final result =
            await _probeHostDetailed(
              h,
              port,
              source,
              connectTimeoutMs: connectTimeoutMs,
              hostname: state.hostNamesByIp[h],
            ).timeout(
              hardLimit,
              onTimeout: () => const _ProbeResult(_Outcome.retry, null),
            );
        return (host: h, result: result);
      }),
    );
    for (final item in results) {
      state.outcomes[item.host] = item.result.outcome;
      final host = item.result.host;
      if (host != null) state.add(host);
    }
    done += batch.length;
    if (i == 0) {
      state.log('$source: erster Batch fertig ($done/${hosts.length})');
    }
    onProgress?.call(done, hosts.length);
  }
}

Future<Set<String>> _resolveSeedHosts(
  List<String> seeds,
  Set<String> exclude,
) async {
  final ips = <String>{};
  await Future.wait(
    seeds.map((seed) async {
      final trimmed = seed.trim();
      if (trimmed.isEmpty) return;
      if (_isIpv4(trimmed)) {
        if (!exclude.contains(trimmed)) ips.add(trimmed);
        return;
      }
      try {
        final addresses = await InternetAddress.lookup(trimmed)
            .timeout(const Duration(milliseconds: 1200));
        for (final a in addresses) {
          if (a.type == InternetAddressType.IPv4 &&
              !a.isLoopback &&
              !exclude.contains(a.address)) {
            ips.add(a.address);
          }
        }
      } catch (_) {}
    }),
  );
  return ips;
}

/// Bekannte `.local`-Namen auflösen und die Treffer prüfen.
Future<void> _hostnamePhase(
  _ScanState state,
  int port,
  bool Function() isCancelled,
) async {
  const names = [
    'raspberrypi.local',
    'garage.pi.local',
    'openpi.local',
    'pi.local',
  ];
  final ips = <String>{};
  await Future.wait(
    names.map((name) async {
      try {
        final addresses = await InternetAddress.lookup(name)
            .timeout(const Duration(milliseconds: 1600));
        for (final a in addresses) {
          if (a.type == InternetAddressType.IPv4 && !a.isLoopback) {
            ips.add(a.address);
            state.hostNamesByIp.putIfAbsent(a.address, () => name);
          }
        }
      } catch (_) {}
    }),
  );
  if (ips.isEmpty || isCancelled()) return;
  await _probeList(
    ips.toList(),
    port,
    'Hostname',
    state,
    concurrency: 8,
    connectTimeoutMs: 900,
    isCancelled: isCancelled,
  );
}

/// Klassische mDNS-Abfrage per Multicast. Alle Sockets werden auf einem
/// freien Quellport gebunden, damit Avahi/Bonjour als Unicast-Antwort
/// antworten. Bewusst KEIN Broadcast-Versand: Dart setzt kein
/// SO_BROADCAST, Android quittiert Sendungen an die Broadcast-Adresse
/// asynchron mit „Permission denied" und würde sonst das Isolat beenden.
Future<void> _mdnsMulticastPhase(
  List<_LanInterface> interfaces,
  _ScanState state,
  int port,
  bool Function() isCancelled,
) async {
  final ips = <String>{};
  final names = <String>{};
  final sockets = <RawDatagramSocket>[];
  final subs = <StreamSubscription<RawSocketEvent>>[];
  final multicast = InternetAddress('224.0.0.251');

  void attach(RawDatagramSocket socket) {
    subs.add(
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          try {
            final parsed = parseMdnsResponses(datagram.data);
            ips.addAll(parsed.ips);
            names.addAll(parsed.names);
            state.hostNamesByIp.addAll(parsed.hostNames);
            final addr = datagram.address;
            if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
              ips.add(addr.address);
            }
          } catch (_) {}
        },
        // Ohne onError würde ein Socket-Fehler als uncaught async error
        // das gesamte Scan-Isolat beenden.
        onError: (_) {},
      ),
    );
  }

  try {
    if (interfaces.isEmpty) {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
      ).timeout(const Duration(seconds: 2));
      sockets.add(socket);
      attach(socket);
      try {
        socket.joinMulticast(multicast);
      } catch (_) {}
    } else {
      for (final lan in interfaces) {
        RawDatagramSocket? socket;
        try {
          socket = await RawDatagramSocket.bind(
            lan.address,
            0,
          ).timeout(const Duration(seconds: 2));
        } catch (_) {
          try {
            socket = await RawDatagramSocket.bind(
              InternetAddress.anyIPv4,
              0,
            ).timeout(const Duration(seconds: 2));
          } catch (_) {}
        }
        if (socket == null) continue;
        sockets.add(socket);
        attach(socket);
        try {
          final iface = lan.iface;
          if (iface != null) {
            socket.joinMulticast(multicast, iface);
          } else {
            socket.joinMulticast(multicast);
          }
        } catch (_) {}
      }
    }
    if (sockets.isEmpty) return;

    final queries = <(String, int)>[
      ('_ssh._tcp.local', 12),
      ('_ssh._tcp.local', 33),
      ('raspberrypi.local', 1),
      ('garage.pi.local', 1),
      ('openpi.local', 1),
    ];
    for (var round = 0; round < 3; round++) {
      if (isCancelled()) break;
      for (final (name, type) in queries) {
        final packet = buildMdnsQuery(name, type);
        for (final socket in sockets) {
          try {
            socket.send(packet, multicast, 5353);
          } catch (_) {}
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 650));
    }
  } catch (_) {
  } finally {
    for (final sub in subs) {
      await sub.cancel();
    }
    for (final socket in sockets) {
      socket.close();
    }
  }

  // Hostnamen aus den Antworten (PTR/SRV/CNAME) in Adressen auflösen.
  final hostNames = names
      .where(
        (n) => n.endsWith('.local') && !n.startsWith('_') && !n.contains('._'),
      )
      .toSet();
  if (hostNames.isNotEmpty && !isCancelled()) {
    await Future.wait(
      hostNames.map((name) async {
        try {
          final addresses = await InternetAddress.lookup(name)
              .timeout(const Duration(milliseconds: 1200));
          for (final a in addresses) {
            if (a.type == InternetAddressType.IPv4 && !a.isLoopback) {
              ips.add(a.address);
              state.hostNamesByIp.putIfAbsent(a.address, () => name);
            }
          }
        } catch (_) {}
      }),
    );
  }
  if (ips.isEmpty || isCancelled()) return;
  await _probeList(
    ips.toList(),
    port,
    'mDNS',
    state,
    concurrency: 8,
    connectTimeoutMs: 900,
    isCancelled: isCancelled,
  );
}

/// Schneller mDNS-Sweep: schickt an jede Adresse des /24 eine
/// Unicast-mDNS-Anfrage. Geräte mit mDNS-Responder (üblicherweise auch
/// der Pi mit Avahi) antworten innerhalb von Millisekunden – lange bevor
/// der TCP-Scan bei ihnen ankommt. Ausgewertet wird die Absenderadresse.
Future<void> _unicastSweepPhase(
  List<_LanInterface> interfaces,
  _ScanState state,
  int port,
  bool Function() isCancelled,
) async {
  final hosts = <String>{};
  for (final lan in interfaces) {
    for (var i = 1; i <= 254; i++) {
      final ip = '${lan.subnetBase}.$i';
      if (ip != lan.address.address) hosts.add(ip);
    }
  }
  if (hosts.isEmpty) return;

  RawDatagramSocket? socket;
  StreamSubscription<RawSocketEvent>? sub;
  final responders = <String>{};
  try {
    socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      0,
    ).timeout(const Duration(seconds: 2));
    sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket?.receive();
      if (datagram == null) return;
      final addr = datagram.address;
      if (addr.type != InternetAddressType.IPv4 || addr.isLoopback) return;
      responders.add(addr.address);
      // Der Responder liefert in der Antwort oft seinen Hostnamen mit
      // (A-Record raspberrypi.local → IP) – direkt mit übernehmen.
      try {
        final parsed = parseMdnsResponses(datagram.data);
        state.hostNamesByIp.addAll(parsed.hostNames);
        if (!state.hostNamesByIp.containsKey(addr.address)) {
          final names = parsed.names
              .where(
                (n) =>
                    n.endsWith('.local') &&
                    !n.startsWith('_') &&
                    !n.contains('._'),
              )
              .toList();
          if (names.isNotEmpty) {
            state.hostNamesByIp[addr.address] = names.first;
          }
        }
      } catch (_) {}
    }, onError: (_) {});
    final packets = [
      buildMdnsQuery('_ssh._tcp.local', 12),
      buildMdnsQuery('raspberrypi.local', 1),
    ];
    for (final host in hosts) {
      if (isCancelled()) break;
      final target = InternetAddress(host);
      for (final packet in packets) {
        try {
          socket.send(packet, target, 5353);
        } catch (_) {}
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 1300));
  } catch (_) {
  } finally {
    await sub?.cancel();
    socket?.close();
  }
  if (responders.isEmpty || isCancelled()) return;
  await _probeList(
    responders.toList(),
    port,
    'mDNS-Antwort',
    state,
    concurrency: 8,
    connectTimeoutMs: 900,
    isCancelled: isCancelled,
  );
}

/// Paralleler Prüf-Pool mit fester Anzahl gleichzeitiger Verbindungen:
/// Sobald eine Prüfung fertig ist (auch durch Ablehnung oder Timeout),
/// rückt sofort der nächste Host nach. Anders als bei starren Batches
/// warten schnelle Antworten nicht auf den langsamsten Host des Blocks.
Future<void> _probePool(
  List<String> hosts,
  int port,
  String source,
  _ScanState state, {
  required int concurrency,
  required int connectTimeoutMs,
  required bool Function() isCancelled,
  required void Function() onHostDone,
}) async {
  if (hosts.isEmpty) return;
  final hardLimit = Duration(milliseconds: connectTimeoutMs + 700);
  var next = 0;

  Future<void> slot() async {
    while (!isCancelled()) {
      if (next >= hosts.length) return;
      final h = hosts[next++];
      final result =
          await _probeHostDetailed(
            h,
            port,
            source,
            connectTimeoutMs: connectTimeoutMs,
            hostname: state.hostNamesByIp[h],
          ).timeout(
            hardLimit,
            onTimeout: () => const _ProbeResult(_Outcome.retry, null),
          );
      state.outcomes[h] = result.outcome;
      final host = result.host;
      if (host != null) state.add(host);
      onHostDone();
    }
  }

  await Future.wait([
    for (var i = 0; i < min(concurrency, hosts.length); i++) slot(),
  ]);
}

/// TCP-Scan des eigenen /24-Netzes in zwei Richtungen: ein Arbeiterpool
/// zählt von unten hoch (von .1 aufwärts), ein zweiter von oben runter
/// (von .254 abwärts), bis sich beide in der Mitte treffen. Zusammen
/// halbiert das die Suchzeit; jeder Pool hält 20 Verbindungen offen.
/// Nur falls der schnelle Durchlauf keinen SSH-Host findet, folgt ein
/// gründlicher zweiter Durchlauf mit längerem Timeout.
Future<void> _tcpSweepPhase(
  List<_LanInterface> interfaces,
  _ScanState state,
  int port,
  bool Function() isCancelled,
) async {
  if (interfaces.isEmpty) return;
  final ownIps = interfaces.map((i) => i.address.address).toSet();
  final upHosts = <String>[];
  final downHosts = <String>[];
  for (final lan in interfaces) {
    final lanHosts = <String>[];
    for (var i = 1; i <= 254; i++) {
      final ip = '${lan.subnetBase}.$i';
      if (!ownIps.contains(ip)) lanHosts.add(ip);
    }
    // Innerhalb jedes /24: untere Hälfte aufwärts, obere Hälfte abwärts.
    final mid = lanHosts.length ~/ 2;
    upHosts.addAll(lanHosts.sublist(0, mid));
    downHosts.addAll(lanHosts.sublist(mid).reversed);
  }
  final hosts = [...upHosts, ...downHosts];
  if (hosts.isEmpty) return;
  final total = hosts.length;
  final label = interfaces.length == 1
      ? 'Durchsuche ${interfaces.first.subnetBase}.0/24 …'
      : 'Durchsuche ${interfaces.map((i) => '${i.subnetBase}.0/24').join(', ')} …';

  // Gemeinsamer Fortschritt beider Richtungen; Meldungen an die Oberfläche
  // werden gedrosselt (max. ca. alle 150 ms), damit nicht 253 Rebuilds
  // in wenigen Sekunden anfallen.
  var scanned = 0;
  final watch = Stopwatch()..start();
  var lastReportMs = -1000;
  void onHostDone() {
    scanned++;
    final now = watch.elapsedMilliseconds;
    if (scanned == total || now - lastReportMs >= 150) {
      lastReportMs = now;
      state.progress(label, scanned, total);
    }
  }

  const perDirection = 20;
  const fastTimeoutMs = 750;
  state.log(
    'TCP-Scan: ${upHosts.length} aufwärts + ${downHosts.length} abwärts, '
    'je $perDirection parallel, Timeout $fastTimeoutMs ms',
  );
  state.progress(label, 0, total);
  await Future.wait([
    _probePool(
      upHosts,
      port,
      'Netzwerk-Scan',
      state,
      concurrency: perDirection,
      connectTimeoutMs: fastTimeoutMs,
      isCancelled: isCancelled,
      onHostDone: onHostDone,
    ),
    _probePool(
      downHosts,
      port,
      'Netzwerk-Scan',
      state,
      concurrency: perDirection,
      connectTimeoutMs: fastTimeoutMs,
      isCancelled: isCancelled,
      onHostDone: onHostDone,
    ),
  ]);
  if (isCancelled()) return;
  if (state.seen.isNotEmpty) return;

  // Zweiter, gründlicher Durchlauf nur, wenn noch kein SSH-Host gefunden
  // wurde – fängt langsam antwortende Geräte (träges WLAN/ARP) ein.
  final retryHosts = hosts
      .where(
        (h) =>
            state.outcomes[h] != _Outcome.closed &&
            state.outcomes[h] != _Outcome.found,
      )
      .toList();
  if (retryHosts.isEmpty) return;
  await _probeList(
    retryHosts,
    port,
    'Netzwerk-Scan',
    state,
    concurrency: 12,
    connectTimeoutMs: 1800,
    isCancelled: isCancelled,
    onProgress: (done, total) =>
        state.progress('Zweiter Durchlauf – gründlicher …', done, total),
  );
}

/// Kompletter Scanablauf, aufrufbar im Hintergrund-Isolat oder (falls das
/// Isolat nicht startet) lokal als Fallback.
Future<void> _runScan({
  required void Function(Map<String, Object?> message) send,
  required int port,
  required String? primaryIp,
  required List<String> seedHosts,
  required bool Function() isCancelled,
}) async {
  send({'type': 'started'});
  final state = _ScanState(send);
  try {
    state.log('Start: primaryIp=$primaryIp, seeds=$seedHosts');
    final interfaces = await _resolveInterfaces(primaryIp);
    state.log(
      'Interfaces: ${interfaces.map((i) => '${i.address.address}(${i.subnetBase})').join(', ')}',
    );
    if (interfaces.isEmpty) {
      state.progress(
        'Keine lokale Schnittstelle gefunden – prüfe Hostnamen und mDNS …',
        0,
        0,
      );
    } else {
      state.progress(
        'Suche im Netz ${interfaces.map((i) => '${i.subnetBase}.0/24').join(', ')} …',
        0,
        0,
      );
    }

    // 1) Bereits bekannte Hosts (gespeicherte Geräte, eingetippte Adresse)
    //    sofort prüfen – der eigene Pi ist damit meist in <1 Sekunde da.
    final ownIps = interfaces.map((i) => i.address.address).toSet();
    final seedIps = await _resolveSeedHosts(seedHosts, ownIps);
    state.log('Seeds aufgelöst: ${seedIps.join(', ')}');
    if (seedIps.isNotEmpty && !isCancelled()) {
      state.progress('Prüfe gespeicherte Geräte …', 0, 0);
      await _probeList(
        seedIps.toList(),
        port,
        'Gespeichertes Gerät',
        state,
        concurrency: 8,
        connectTimeoutMs: 1000,
        isCancelled: isCancelled,
      );
    }

    Future<void> safe(
      String name,
      Future<void> Function() task,
      Duration limit,
    ) async {
      final watch = Stopwatch()..start();
      state.log('Phase $name startet');
      try {
        await task().timeout(
          limit,
          onTimeout: () => state.log('Phase $name: Zeitlimit erreicht'),
        );
        state.log('Phase $name beendet (${watch.elapsedMilliseconds} ms)');
      } catch (e) {
        state.log('Phase $name Fehler: $e');
      }
    }

    // 2) mDNS, Hostnamen, UDP-Sweep und TCP-Scan parallel.
    await Future.wait([
      safe(
        'Hostnamen',
        () => _hostnamePhase(state, port, isCancelled),
        const Duration(seconds: 15),
      ),
      safe(
        'mDNS',
        () => _mdnsMulticastPhase(interfaces, state, port, isCancelled),
        const Duration(seconds: 15),
      ),
      safe(
        'UDP-Sweep',
        () => _unicastSweepPhase(interfaces, state, port, isCancelled),
        const Duration(seconds: 15),
      ),
      safe(
        'TCP-Scan',
        () => _tcpSweepPhase(interfaces, state, port, isCancelled),
        const Duration(seconds: 80),
      ),
    ]);
  } catch (e) {
    send({'type': 'error', 'message': '$e'});
  } finally {
    send({'type': 'done'});
  }
}

Future<void> _scanIsolateEntry(Map<String, Object?> args) async {
  final sendPort = args['sendPort'] as SendPort;
  await _runScan(
    send: sendPort.send,
    port: args['port'] as int,
    primaryIp: args['primaryIp'] as String?,
    seedHosts: (args['seedHosts'] as List?)?.cast<String>() ?? const [],
    isCancelled: () => false,
  );
}

/// Sucht SSH-Server im lokalen Netz. Der komplette Scan (DNS, mDNS,
/// UDP-Sweep, TCP-Prüfungen) läuft in einem Hintergrund-Isolat, damit
/// die Oberfläche reaktionsfähig bleibt. Die Oberfläche erhält nur
/// kleine Fortschritts- und Fund-Nachrichten.
Future<List<DiscoveredHost>> scanNetwork({
  required void Function(DiscoveredHost) onFound,
  required bool Function() isCancelled,
  int port = 22,
  List<String> seedHosts = const [],
  void Function(String status, int scanned, int total)? onProgress,
}) async {
  final found = <DiscoveredHost>[];
  final seen = <String>{};

  void add(DiscoveredHost host) {
    if (seen.add(host.key)) {
      found.add(host);
      onFound(host);
    }
  }

  onProgress?.call('Suche läuft…', 0, 0);
  await _acquireMulticastLock();

  String? primaryIp;
  if (Platform.isAndroid) {
    try {
      primaryIp = await _multicastChannel
          .invokeMethod<String>('localIpv4')
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  final receivePort = ReceivePort();
  Isolate? isolate;
  StreamSubscription<dynamic>? sub;
  Timer? cancelTimer;

  void handleMessage(dynamic message) {
    if (message is List) {
      // Vom Isolat gemeldeter Fehler (onError-Callback).
      if (kDebugMode) {
        debugPrint(
          '[OpenPiScan] Isolatfehler: ${message.isEmpty ? '' : message.first}',
        );
      }
      return;
    }
    if (message is! Map) return;
    switch (message['type']) {
      case 'log':
        debugPrint('[OpenPiScan] ${message['message']}');
      case 'found':
        add(
          DiscoveredHost(
            host: message['host'] as String,
            port: (message['port'] as num).toInt(),
            source: message['source'] as String,
            banner: message['banner'] as String?,
            hostname: message['hostname'] as String?,
          ),
        );
      case 'progress':
        onProgress?.call(
          message['status'] as String,
          (message['scanned'] as num).toInt(),
          (message['total'] as num).toInt(),
        );
    }
  }

  try {
    void startWatchdog() {
      cancelTimer?.cancel();
      cancelTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (isCancelled()) {
          isolate?.kill(priority: Isolate.immediate);
        }
      });
    }

    startWatchdog();
    try {
      // errorsAreFatal: false + onError/onExit: Ein unbehandelter Fehler
      // im Isolat beendet den Scan nicht mehr lautlos – er wird gemeldet
      // und der Scan läuft weiter. onExit meldet null, sobald das Isolat
      // endet (auch bei einem Absturz), damit die Oberfläche nie hängt.
      isolate = await Isolate.spawn(
        _scanIsolateEntry,
        <String, Object?>{
          'sendPort': receivePort.sendPort,
          'port': port,
          'primaryIp': primaryIp,
          'seedHosts': seedHosts,
        },
        errorsAreFatal: false,
        onError: receivePort.sendPort,
        onExit: receivePort.sendPort,
      ).timeout(const Duration(seconds: 4));
    } catch (_) {
      isolate = null;
    }

    if (isolate == null) {
      await _runScan(
        send: handleMessage,
        port: port,
        primaryIp: primaryIp,
        seedHosts: seedHosts,
        isCancelled: isCancelled,
      );
      return found..sort((a, b) => _compareHosts(a.host, b.host));
    }

    final ready = Completer<void>();
    final done = Completer<void>();
    sub = receivePort.listen((dynamic message) {
      if (message == null) {
        // onExit: Das Isolat hat geendet (normal oder unerwartet).
        if (!ready.isCompleted) ready.complete();
        if (!done.isCompleted) done.complete();
        return;
      }
      if (message is Map) {
        if (!ready.isCompleted) ready.complete();
        if (message['type'] == 'done' && !done.isCompleted) {
          done.complete();
          return;
        }
      }
      handleMessage(message);
    });

    var handshakeOk = false;
    try {
      await ready.future.timeout(const Duration(seconds: 5));
      handshakeOk = true;
    } on TimeoutException {
      handshakeOk = false;
    }

    if (!handshakeOk) {
      // Isolat antwortet nicht (z. B. im Debugger pausiert) – lokal
      // weiterscannen, damit die Suche nie still stehen bleibt.
      await sub.cancel();
      sub = null;
      isolate.kill(priority: Isolate.immediate);
      isolate = null;
      await _runScan(
        send: handleMessage,
        port: port,
        primaryIp: primaryIp,
        seedHosts: seedHosts,
        isCancelled: isCancelled,
      );
    } else {
      try {
        await done.future.timeout(const Duration(seconds: 95));
      } on TimeoutException {
        isolate.kill(priority: Isolate.immediate);
        if (!isCancelled()) {
          onProgress?.call('Suchzeit abgelaufen.', 0, 0);
        }
      }
    }
  } finally {
    cancelTimer?.cancel();
    await sub?.cancel();
    isolate?.kill(priority: Isolate.immediate);
    receivePort.close();
    await _releaseMulticastLock();
  }

  found.sort((a, b) => _compareHosts(a.host, b.host));
  return found;
}

/// Baut eine mDNS-Anfrage (kein Antwortpaket nötig).
Uint8List buildMdnsQuery(String name, int type) {
  final builder = BytesBuilder();
  final header = ByteData(12);
  header.setUint16(0, Random().nextInt(65535));
  header.setUint16(4, 1); // QDCOUNT
  builder.add(header.buffer.asUint8List());
  for (final label in name.split('.')) {
    if (label.isEmpty) continue;
    builder.addByte(label.length);
    builder.add(label.codeUnits);
  }
  builder.addByte(0);
  final tail = ByteData(4)
    ..setUint16(0, type)
    ..setUint16(2, 0x8001); // IN + QU-Bit (Unicast-Antwort erbeten)
  builder.add(tail.buffer.asUint8List());
  return builder.toBytes();
}

({String name, int next}) _readDnsName(Uint8List data, int offset) {
  final labels = <String>[];
  var pos = offset;
  var jumps = 0;
  var next = -1;
  while (pos < data.length) {
    final len = data[pos];
    if (len == 0) {
      pos++;
      break;
    }
    if ((len & 0xC0) == 0xC0) {
      if (pos + 1 >= data.length) break;
      final pointer = ((len & 0x3F) << 8) | data[pos + 1];
      if (next < 0) next = pos + 2;
      pos = pointer;
      if (++jumps > 16) break;
      continue;
    }
    final start = pos + 1;
    final end = start + len;
    if (end > data.length) break;
    labels.add(String.fromCharCodes(data.sublist(start, end)));
    pos = end;
  }
  return (name: labels.join('.'), next: next < 0 ? pos : next);
}

/// Parst A-Einträge (IPv4) samt zugehörigem Hostnamen sowie
/// PTR/CNAME/SRV-Zielnamen aus einer mDNS-Antwort.
({Set<String> ips, Set<String> names, Map<String, String> hostNames})
parseMdnsResponses(Uint8List data) {
  final ips = <String>{};
  final names = <String>{};
  final hostNames = <String, String>{};
  if (data.length < 12) return (ips: ips, names: names, hostNames: hostNames);
  final view = ByteData.sublistView(data);
  final qd = view.getUint16(4);
  final an = view.getUint16(6) + view.getUint16(8) + view.getUint16(10);
  var pos = 12;
  for (var i = 0; i < qd; i++) {
    pos = _readDnsName(data, pos).next;
    pos += 4;
  }
  for (var i = 0; i < an && pos + 10 <= data.length; i++) {
    final owner = _readDnsName(data, pos);
    pos = owner.next;
    if (pos + 10 > data.length) break;
    final type = view.getUint16(pos);
    final rdlen = view.getUint16(pos + 8);
    final rdataStart = pos + 10;
    if (rdataStart + rdlen > data.length) break;
    if (type == 1 && rdlen == 4) {
      final ip =
          '${data[rdataStart]}.${data[rdataStart + 1]}.'
          '${data[rdataStart + 2]}.${data[rdataStart + 3]}';
      ips.add(ip);
      // A-Record-Eigentümer ist der Hostname (z. B. raspberrypi.local).
      // Dienstnamen (_ssh._tcp.local) sind keine Hostnamen.
      final ownerName = owner.name;
      if (ownerName.endsWith('.local') &&
          !ownerName.startsWith('_') &&
          !ownerName.contains('._')) {
        hostNames[ip] = ownerName;
      }
    } else if (type == 5 || type == 12) {
      final target = _readDnsName(data, rdataStart).name;
      if (target.isNotEmpty) names.add(target);
    } else if (type == 33 && rdlen > 6) {
      final target = _readDnsName(data, rdataStart + 6).name;
      if (target.isNotEmpty) names.add(target);
    }
    pos = rdataStart + rdlen;
  }
  return (ips: ips, names: names, hostNames: hostNames);
}

int _compareHosts(String a, String b) {
  int key(String h) {
    final parts = h.split('.');
    if (parts.length != 4) return 0;
    var value = 0;
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null) return 0;
      value = value * 256 + n;
    }
    return value;
  }

  final ka = key(a);
  final kb = key(b);
  return (ka != 0 && kb != 0) ? ka.compareTo(kb) : a.compareTo(b);
}
