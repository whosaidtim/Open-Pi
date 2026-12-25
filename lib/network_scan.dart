import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';

class DiscoveredHost {
  const DiscoveredHost({
    required this.host,
    required this.port,
    required this.source,
    this.banner,
  });

  final String host;
  final int port;
  final String source;
  final String? banner;

  String get key => '$host:$port';

  @override
  bool operator ==(Object other) => other is DiscoveredHost && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

const _multicastChannel = MethodChannel('de.whosaidtim.openpi/multicast');

Future<void> _acquireMulticastLock() async {
  if (!Platform.isAndroid) return;
  try {
    await _multicastChannel
        .invokeMethod<bool>('acquire')
        .timeout(const Duration(seconds: 2));
  } catch (_) {
    // mDNS läuft ggf. auch ohne Lock; der Subnetz-Scan funktioniert trotzdem.
  }
}

Future<void> _releaseMulticastLock() async {
  if (!Platform.isAndroid) return;
  try {
    await _multicastChannel.invokeMethod<bool>('release');
  } catch (_) {}
}

/// Eine echte lokale Netzwerkschnittstelle mit ihrer /24-Basis.
/// Virtuelle Adapter (WSL, Hyper-V, VPN …) werden aussortiert, damit der
/// Scan nicht in fremden Subnetzen landet.
class _LanInterface {
  const _LanInterface({
    required this.iface,
    required this.address,
    required this.subnetBase,
    required this.broadcastAddress,
  });

  /// Kann null sein, wenn die Schnittstelle über den UDP-Connect-Trick
  /// ermittelt wurde (keine Enumeration nötig – wichtig gegen ANR).
  final NetworkInterface? iface;
  final InternetAddress address;
  final String subnetBase;
  final String broadcastAddress;
}

/// Ermittelt die primäre LAN-Schnittstelle (Default-Route) ohne
/// Interface-Enumeration: unter Android über die WLAN-Info des
/// Plattform-Kanals, sonst über einen kurzen TCP-Connect, dessen
/// Quelladresse die lokale Adresse verrät. Das ist schnell und vermeidet
/// die Enumeration, die auf manchen Android-Geräten den UI-Thread
/// sekundenlang blockieren kann (ANR-Gefahr).
Future<_LanInterface?> _primaryLanInterface() async {
  InternetAddress? addr;
  // Android: lokale WLAN-Adresse direkt per Plattform-Kanal (kein Enum).
  if (Platform.isAndroid) {
    try {
      final ip = await _multicastChannel
          .invokeMethod<String>('localIpv4')
          .timeout(const Duration(seconds: 2));
      if (ip != null && ip.isNotEmpty) {
        addr = InternetAddress(ip);
      }
    } catch (_) {}
  }
  // Sonst: TCP-Connect-Trick zu einer öffentlichen Adresse. Der Socket
  // verrät über sourceAddress seine lokale Adresse der Default-Route.
  Socket? socket;
  if (addr == null) {
    try {
      socket = await Socket.connect(
        '8.8.8.8',
        80,
        timeout: const Duration(milliseconds: 1500),
      );
      addr = socket.address;
    } catch (_) {
      addr = null;
    } finally {
      socket?.destroy();
    }
  }
  try {
    if (addr == null) return null;
    final parts = addr.address.split('.');
    if (parts.length != 4 || addr.isLoopback || addr.address == '0.0.0.0') {
      return null;
    }
    final a = int.tryParse(parts[0]) ?? -1;
    final b = int.tryParse(parts[1]) ?? -1;
    if (a == 169 && b == 254) return null;
    final base = '${parts[0]}.${parts[1]}.${parts[2]}';
    return _LanInterface(
      iface: null,
      address: addr,
      subnetBase: base,
      broadcastAddress: '$base.255',
    );
  } catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

Future<List<_LanInterface>> _lanInterfaces() async {
  // Schnellweg: nur die primäre Schnittstelle (genau das Netz, in dem
  // der Pi üblicherweise hängt). Enumeration nur als Fallback.
  final primary = await _primaryLanInterface();
  if (primary != null) return [primary];
  try {
    return await _enumerateLanInterfaces().timeout(const Duration(seconds: 3));
  } catch (_) {
    return const [];
  }
}

Future<List<_LanInterface>> _enumerateLanInterfaces() async {
  final interfaces = await NetworkInterface.list(
    includeLoopback: false,
    type: InternetAddressType.IPv4,
  );
  final bySubnet = <String, _LanInterface>{};
  final scores = <String, int>{};

  int scoreFor(String name, String address) {
    final lower = name.toLowerCase();
    const virtualHints = [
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
    ];
    if (virtualHints.any(lower.contains)) return -1000;
    final parts = address.split('.');
    if (parts.length != 4) return -1000;
    final a = int.tryParse(parts[0]) ?? -1;
    final b = int.tryParse(parts[1]) ?? -1;
    if (a == 169 && b == 254) return -1000; // Link-Local ohne DHCP
    var score = 0;
    if (a == 192 && b == 168) score += 30;
    if (a == 10) score += 20;
    if (a == 172 && b >= 16 && b <= 31) score += 20;
    if (a == 127) return -1000;
    return score;
  }

  for (final iface in interfaces) {
    for (final addr in iface.addresses) {
      if (addr.address == '0.0.0.0' || addr.isLoopback) continue;
      final parts = addr.address.split('.');
      if (parts.length != 4) continue;
      final score = scoreFor(iface.name, addr.address);
      if (score <= -1000) continue;
      final base = '${parts[0]}.${parts[1]}.${parts[2]}';
      final existingScore = scores[base];
      if (existingScore == null || score > existingScore) {
        scores[base] = score;
        bySubnet[base] = _LanInterface(
          iface: iface,
          address: addr,
          subnetBase: base,
          broadcastAddress: '$base.255',
        );
      }
    }
  }
  final result = bySubnet.values.toList()
    ..sort((a, b) {
      final byScore = (scores[b.subnetBase] ?? 0).compareTo(
        scores[a.subnetBase] ?? 0,
      );
      return byScore != 0
          ? byScore
          : a.address.address.compareTo(b.address.address);
    });
  return result;
}

/// Prüft einen Host: Verbindet sich per TCP und wertet die SSH-Banner aus.
/// Ein offener Port zählt auch dann als Treffer, wenn (noch) kein Banner
/// kam – nur ein fremdes Banner wird verworfen.
Future<DiscoveredHost?> _probeHost(String host, int port, String source) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      // Android/WLAN braucht für ARP + SYN oft deutlich länger als
      // Ethernet am PC – großzügige Timeouts sind hier entscheidend.
      timeout: const Duration(milliseconds: 2000),
    );
    var banner = '';
    try {
      final data = await socket.first.timeout(
        const Duration(milliseconds: 1500),
      );
      banner = String.fromCharCodes(data).trim();
    } catch (_) {
      banner = '';
    }
    if (banner.startsWith('SSH-')) {
      return DiscoveredHost(
        host: host,
        port: port,
        source: source,
        banner: banner,
      );
    }
    if (banner.isEmpty) {
      return DiscoveredHost(
        host: host,
        port: port,
        source: '$source · Port offen',
      );
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

/// Kompatibilitäts-Wrapper: Liefert nur das SSH-Banner (oder null).
Future<String?> probeSshBanner(String host, int port) async {
  final found = await _probeHost(host, port, 'Probe');
  final banner = found?.banner;
  return (banner != null && banner.startsWith('SSH-')) ? banner : null;
}

Future<List<DiscoveredHost>> _probeHosts(
  Iterable<String> hosts,
  int port,
  String source,
  void Function(DiscoveredHost) onFound,
  bool Function() isCancelled, {
  void Function(int scanned, int total)? onProgress,
}) async {
  final found = <DiscoveredHost>[];
  final hostList = hosts.toList();
  // Klein halten: Viele gleichzeitige Connects werden von Routern/Stacks
  // und SSH-Servern (MaxStartups) verworfen – der Scan würde sonst
  // selbst vorhandene Pis übersehen.
  const batchSize = 10;
  var scanned = 0;
  for (var start = 0; start < hostList.length; start += batchSize) {
    if (isCancelled()) break;
    final batch = hostList.skip(start).take(batchSize).toList();
    // Harte Obergrenze pro Batch: Selbst wenn einzelne Sockets auf
    // Android im ARP-/Connect-Zustand hängen bleiben sollten, läuft
    // der Fortschritt weiter und der Scan hängt niemals bei 0 fest.
    final results = await Future.wait(
      batch.map(
        (h) => _probeHost(
          h,
          port,
          source,
        ).timeout(const Duration(seconds: 5), onTimeout: () => null),
      ),
    ).timeout(const Duration(seconds: 6), onTimeout: () => []);
    scanned += batch.length;
    onProgress?.call(scanned, hostList.length);
    // Deduplizierung erfolgt ausschließlich im zentralen add()-Callback
    // von scanNetwork – hier nichts vormerken, sonst würde jeder Treffer
    // dort als „schon gesehen“ verworfen.
    for (final result in results) {
      if (result != null) {
        found.add(result);
        onFound(result);
      }
    }
  }
  return found;
}

/// IPv4-Adressen und Hostnamen über mDNS (Bonjour) ermitteln.
/// Für jede echte Netzwerkschnittstelle wird ein eigener Socket an die
/// jeweilige lokale Adresse gebunden (damit Abfrage und Antwort über das
/// richtige Netz laufen) und an die Multicast-Gruppe sowie ans
/// Subnetz-Broadcast gesendet.
Future<({Set<String> ips, Set<String> names})> _mdnsDiscovery(
  List<_LanInterface> interfaces,
  bool Function() isCancelled,
) async {
  final ips = <String>{};
  final names = <String>{};
  final sockets = <RawDatagramSocket>[];
  final subs = <StreamSubscription<RawSocketEvent>>[];
  final multicast = InternetAddress('224.0.0.251');

  void listen(RawDatagramSocket socket) {
    subs.add(
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        try {
          final parsed = parseMdnsResponses(datagram.data);
          ips.addAll(parsed.ips);
          names.addAll(parsed.names);
        } catch (_) {}
      }),
    );
  }

  try {
    if (interfaces.isEmpty) {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
      ).timeout(const Duration(seconds: 2));
      sockets.add(socket);
      listen(socket);
      try {
        final all = await NetworkInterface.list(
          includeLoopback: false,
          type: InternetAddressType.IPv4,
        );
        for (final iface in all) {
          try {
            socket.joinMulticast(multicast, iface);
          } catch (_) {}
        }
      } catch (_) {}
    } else {
      for (final lan in interfaces) {
        RawDatagramSocket socket;
        try {
          socket = await RawDatagramSocket.bind(
            lan.address,
            5353,
          ).timeout(const Duration(seconds: 2));
        } catch (_) {
          socket = await RawDatagramSocket.bind(
            lan.address,
            0,
          ).timeout(const Duration(seconds: 2));
        }
        sockets.add(socket);
        listen(socket);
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

    final queries = <(String, int)>[
      ('_ssh._tcp.local', 12), // PTR
      ('_ssh._tcp.local', 33), // SRV
      ('raspberrypi.local', 1), // A
      ('garage.pi.local', 1),
      ('openpi.local', 1),
    ];
    for (var round = 0; round < 3; round++) {
      if (isCancelled()) break;
      for (final (name, type) in queries) {
        final packet = buildMdnsQuery(name, type);
        for (var i = 0; i < sockets.length; i++) {
          final socket = sockets[i];
          try {
            socket.send(packet, multicast, 5353);
          } catch (_) {}
          if (interfaces.isNotEmpty && i < interfaces.length) {
            try {
              socket.send(
                packet,
                InternetAddress(interfaces[i].broadcastAddress),
                5353,
              );
            } catch (_) {}
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }
  } catch (_) {
    // Ohne mDNS bleibt der Subnetz-Scan als Fallback.
  } finally {
    for (final sub in subs) {
      await sub.cancel();
    }
    for (final socket in sockets) {
      socket.close();
    }
  }
  return (ips: ips, names: names);
}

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
    ..setUint16(2, 0x8001); // IN + Cache-Flush-Bit (Unicast-Antwort erlaubt)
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

/// Parst A-Einträge (IPv4) sowie PTR/CNAME/SRV-Zielnamen aus einer
/// mDNS-Antwort.
({Set<String> ips, Set<String> names}) parseMdnsResponses(Uint8List data) {
  final ips = <String>{};
  final names = <String>{};
  if (data.length < 12) return (ips: ips, names: names);
  final view = ByteData.sublistView(data);
  final qd = view.getUint16(4);
  final an = view.getUint16(6) + view.getUint16(8) + view.getUint16(10);
  var pos = 12;
  for (var i = 0; i < qd; i++) {
    pos = _readDnsName(data, pos).next;
    pos += 4;
  }
  for (var i = 0; i < an && pos + 10 <= data.length; i++) {
    pos = _readDnsName(data, pos).next;
    if (pos + 10 > data.length) break;
    final type = view.getUint16(pos);
    final rdlen = view.getUint16(pos + 8);
    final rdataStart = pos + 10;
    if (rdataStart + rdlen > data.length) break;
    if (type == 1 && rdlen == 4) {
      ips.add(
        '${data[rdataStart]}.${data[rdataStart + 1]}.'
        '${data[rdataStart + 2]}.${data[rdataStart + 3]}',
      );
    } else if (type == 5 || type == 12) {
      final target = _readDnsName(data, rdataStart).name;
      if (target.isNotEmpty) names.add(target);
    } else if (type == 33 && rdlen > 6) {
      // SRV: Priority(2) + Weight(2) + Port(2) + Zielname
      final target = _readDnsName(data, rdataStart + 6).name;
      if (target.isNotEmpty) names.add(target);
    }
    pos = rdataStart + rdlen;
  }
  return (ips: ips, names: names);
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

/// Liest die ARP-Nachbartabelle (`/proc/net/arp`), falls lesbar. Die
/// darin gelisteten Hosts sind im lokalen Netz tatsächlich aktiv – der
/// Pi ist darunter meist schon nach kurzem Handy-Betrieb zu finden,
/// lange bevor der komplette /24-Scan bis zu ihm vorgedrungen ist.
Future<Set<String>> _arpNeighborIps(Set<String> subnetBases) async {
  final result = <String>{};
  if (subnetBases.isEmpty) return result;
  try {
    // Kein exists() vorher: Auf modernen Android-Versionen verweigert
    // SELinux den Zugriff auf /proc/net/arp, und die Prüfung kann dort
    // hängen bleiben. Hartes Timeout auf dem Lesen selbst schützt davor.
    final lines = await File('/proc/net/arp')
        .readAsLines()
        .timeout(const Duration(seconds: 1));
    for (final line in lines.skip(1)) {
      final parts = line
          .trim()
          .split(RegExp(r'\s+'))
          .where((p) => p.isNotEmpty)
          .toList();
      if (parts.length < 6) continue;
      final ip = parts[0];
      final flags = parts[2];
      if (flags == '0x0') continue;
      final ipParts = ip.split('.');
      if (ipParts.length != 4) continue;
      final base = '${ipParts[0]}.${ipParts[1]}.${ipParts[2]}';
      if (subnetBases.contains(base)) result.add(ip);
    }
  } catch (_) {}
  return result;
}

/// Führt die drei Suchphasen parallel aus. Läuft im Scan-Isolat (siehe
/// [scanNetwork]), damit DNS, Enumeration, mDNS-Verarbeitung und hunderte
/// Socket-Versuche niemals den UI-Thread blockieren (ANR-Schutz).
Future<void> _scanPhases({
  required List<_LanInterface> interfaces,
  required int port,
  required void Function(DiscoveredHost) add,
  required bool Function() isCancelled,
  void Function(String status, int scanned, int total)? onProgress,
}) async {
  onProgress?.call(
    interfaces.isEmpty
        ? 'Keine lokale Schnittstelle ermittelt – prüfe mDNS und Hostnamen …'
        : 'Durchsuche ${interfaces.map((i) => '${i.subnetBase}.0/24').join(', ')} und mDNS …',
    0,
    0,
  );

  Future<void> mdnsPhase() async {
    try {
      final result = await _mdnsDiscovery(interfaces, isCancelled);
      if (isCancelled()) return;
      final candidates = <String>{...result.ips};
      for (final name in result.names) {
        candidates.add(name);
        try {
          final addresses = await InternetAddress.lookup(name)
              .timeout(const Duration(milliseconds: 1200));
          for (final a in addresses) {
            if (a.type == InternetAddressType.IPv4) {
              candidates.add(a.address);
            }
          }
        } catch (_) {}
      }
      if (candidates.isNotEmpty && !isCancelled()) {
        await _probeHosts(candidates, port, 'mDNS', add, isCancelled);
      }
    } catch (_) {}
  }

  Future<void> namesPhase() async {
    try {
      const names = [
        'raspberrypi.local',
        'garage.pi.local',
        'openpi.local',
        'pi.local',
      ];
      final candidates = <String>{...names};
      await Future.wait(
        names.map((name) async {
          try {
            final addresses = await InternetAddress.lookup(name)
                .timeout(const Duration(seconds: 2));
            for (final a in addresses) {
              if (a.type == InternetAddressType.IPv4) {
                candidates.add(a.address);
              }
            }
          } catch (_) {}
        }),
      );
      if (!isCancelled()) {
        await _probeHosts(candidates, port, 'Hostname', add, isCancelled);
      }
    } catch (_) {}
  }

  Future<void> subnetPhase() async {
    try {
      final own = interfaces.map((i) => i.address.address).toSet();
      var total = 0;
      final hostsPerSubnet = <String, List<String>>{};
      for (final lan in interfaces) {
        final hosts = [
          for (var i = 1; i <= 254; i++)
            if (!own.contains('${lan.subnetBase}.$i')) '${lan.subnetBase}.$i',
        ];
        hostsPerSubnet[lan.subnetBase] = hosts;
        total += hosts.length;
      }
      if (interfaces.isNotEmpty) {
        onProgress?.call(
          'Durchsuche ${interfaces.first.subnetBase}.0/24 …',
          0,
          total,
        );
      }
      // Zuerst die Hosts aus der ARP-Tabelle prüfen – der Pi ist dort
      // meist schon gelistet und wird nicht erst nach Dutzenden toten
      // Adressen erreicht.
      final arpIps = await _arpNeighborIps(
        interfaces.map((i) => i.subnetBase).toSet(),
      );
      if (arpIps.isNotEmpty && !isCancelled()) {
        await _probeHosts(arpIps, port, 'ARP-Cache', add, isCancelled);
      }
      var scannedBefore = 0;
      for (final lan in interfaces) {
        if (isCancelled()) break;
        final hosts = hostsPerSubnet[lan.subnetBase] ?? const <String>[];
        await _probeHosts(
          hosts,
          port,
          'Netzwerk-Scan',
          add,
          isCancelled,
          onProgress: (scanned, _) => onProgress?.call(
            'Durchsuche ${lan.subnetBase}.0/24 …',
            scannedBefore + scanned,
            total,
          ),
        );
        scannedBefore += hosts.length;
      }
    } catch (_) {}
  }

  // Jede Phase hat eine harte Obergrenze, damit der Scan niemals
  // endlos läuft (die Arbeit im Isolat wird danach ohnehin beendet).
  await Future.wait([
    mdnsPhase().timeout(const Duration(seconds: 30)),
    namesPhase().timeout(const Duration(seconds: 25)),
    subnetPhase().timeout(const Duration(seconds: 110)),
  ]);
}

/// Einstiegspunkt für das Hintergrund-Isolat des Scans. Alle schweren
/// Arbeiten (Interface-Enumeration als Fallback, mDNS-Pakete, DNS-Lookups,
/// hunderte TCP-Versuche) laufen hier – der UI-Thread bleibt frei.
Future<void> _scanIsolateEntry(Map<String, Object?> args) async {
  final sendPort = args['sendPort'] as SendPort;
  final scanPort = args['scanPort'] as int;
  try {
    List<_LanInterface> interfaces;
    final primaryAddress = args['primaryAddress'] as String?;
    final primarySubnet = args['primarySubnet'] as String?;
    if (primaryAddress != null && primarySubnet != null) {
      interfaces = [
        _LanInterface(
          iface: null,
          address: InternetAddress(primaryAddress),
          subnetBase: primarySubnet,
          broadcastAddress: '$primarySubnet.255',
        ),
      ];
    } else {
      interfaces = await _lanInterfaces().catchError((_) => <_LanInterface>[]);
    }
    await _scanPhases(
      interfaces: interfaces,
      port: scanPort,
      add: (host) => sendPort.send({
        'type': 'found',
        'host': host.host,
        'port': host.port,
        'source': host.source,
        'banner': host.banner,
      }),
      isCancelled: () => false,
      onProgress: (status, scanned, total) => sendPort.send({
        'type': 'progress',
        'status': status,
        'scanned': scanned,
        'total': total,
      }),
    );
    sendPort.send({'type': 'done'});
  } catch (e) {
    sendPort.send({'type': 'error', 'message': '$e'});
    sendPort.send({'type': 'done'});
  }
}

/// Sucht SSH-Server im lokalen Netz. Alle drei Wege laufen parallel:
/// mDNS (pro Interface), bekannte `.local`-Namen und der Subnetz-Scan
/// der eigenen /24-Netze (ohne virtuelle Adapter).
///
/// Der eigentliche Scan läuft in einem Hintergrund-Isolat, damit die
/// Oberfläche während der Suche nie blockiert (kein ANR). Nur die
/// Ermittlung der primären Schnittstelle und der Multicast-Lock laufen
/// kurz auf dem Haupt-Isolat.
Future<List<DiscoveredHost>> scanNetwork({
  required void Function(DiscoveredHost) onFound,
  required bool Function() isCancelled,
  int port = 22,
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
  Isolate? isolate;
  ReceivePort? receivePort;
  StreamSubscription<dynamic>? sub;
  Timer? cancelTimer;
  try {
    _LanInterface? primary;
    try {
      primary = await _primaryLanInterface();
    } catch (_) {}

    receivePort = ReceivePort();
    try {
      isolate = await Isolate.spawn(_scanIsolateEntry, <String, Object?>{
        'sendPort': receivePort.sendPort,
        'scanPort': port,
        'primaryAddress': primary?.address.address,
        'primarySubnet': primary?.subnetBase,
      }).timeout(const Duration(seconds: 5));
    } catch (_) {
      isolate = null;
    }

    if (isolate == null) {
      // Fallback: Scan auf dem aktuellen Isolat (z. B. Spawn nicht möglich).
      final interfaces = primary != null ? [primary] : await _lanInterfaces();
      await _scanPhases(
        interfaces: interfaces,
        port: port,
        add: add,
        isCancelled: isCancelled,
        onProgress: onProgress,
      );
    } else {
      final done = Completer<void>();
      sub = receivePort.listen((dynamic msg) {
        if (msg is Map) {
          switch (msg['type']) {
            case 'found':
              add(
                DiscoveredHost(
                  host: msg['host'] as String,
                  port: (msg['port'] as num).toInt(),
                  source: msg['source'] as String,
                  banner: msg['banner'] as String?,
                ),
              );
            case 'progress':
              onProgress?.call(
                msg['status'] as String,
                (msg['scanned'] as num).toInt(),
                (msg['total'] as num).toInt(),
              );
            case 'done':
              if (!done.isCompleted) done.complete();
          }
        }
      });
      cancelTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
        if (isCancelled()) {
          isolate?.kill(priority: Isolate.immediate);
          if (!done.isCompleted) done.complete();
        }
      });
      // Globaler Watchdog: Der Scan darf niemals endlos laufen. Nach
      // Ablauf zählt, was bis dahin gefunden wurde.
      try {
        await done.future.timeout(const Duration(seconds: 115));
      } catch (_) {
        onProgress?.call('Suchzeit abgelaufen – Übersicht wird gezeigt.', 0, 0);
      }
    }
  } finally {
    cancelTimer?.cancel();
    await sub?.cancel();
    isolate?.kill(priority: Isolate.immediate);
    receivePort?.close();
    await _releaseMulticastLock();
  }

  found.sort((a, b) => _compareHosts(a.host, b.host));
  return found;
}
