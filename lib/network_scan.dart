import 'dart:async';
import 'dart:io';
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
    await _multicastChannel.invokeMethod<bool>('acquire');
  } catch (_) {
    // mDNS läuft ggf. auch ohne Lock; Subnetz-Scan funktioniert trotzdem.
  }
}

Future<void> _releaseMulticastLock() async {
  if (!Platform.isAndroid) return;
  try {
    await _multicastChannel.invokeMethod<bool>('release');
  } catch (_) {}
}

/// Prüft, ob auf host:port ein SSH-Server antwortet (Banner "SSH-...").
Future<String?> probeSshBanner(String host, int port) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(milliseconds: 900),
    );
    final banner = await socket
        .map((data) => String.fromCharCodes(data))
        .first
        .timeout(const Duration(milliseconds: 900));
    final trimmed = banner.trim();
    return trimmed.startsWith('SSH-') ? trimmed : null;
  } catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

Future<List<DiscoveredHost>> _probeHosts(
  Iterable<String> hosts,
  int port,
  String source,
  void Function(DiscoveredHost) onFound,
  bool Function() isCancelled,
  Set<String> seen,
) async {
  final found = <DiscoveredHost>[];
  final hostList = hosts.toList();
  const batchSize = 32;
  for (var start = 0; start < hostList.length; start += batchSize) {
    if (isCancelled()) break;
    final batch = hostList.skip(start).take(batchSize);
    final results = await Future.wait(
      batch.map((h) async {
        final banner = await probeSshBanner(h, port);
        return banner == null
            ? null
            : DiscoveredHost(
                host: h,
                port: port,
                source: source,
                banner: banner,
              );
      }),
    );
    for (final result in results) {
      if (result != null && seen.add(result.key)) {
        found.add(result);
        onFound(result);
      }
    }
  }
  return found;
}

/// IPv4-Adressen im lokalen Netz über mDNS (Bonjour) ermitteln.
/// Fragt _ssh._tcp.local (PTR/SRV) und gängige Pi-Hostnamen (A) ab.
Future<Set<String>> _mdnsIps(bool Function() isCancelled) async {
  final ips = <String>{};
  RawDatagramSocket? socket;
  StreamSubscription<RawSocketEvent>? sub;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final multicast = InternetAddress('224.0.0.251');
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        try {
          socket.joinMulticast(multicast, iface);
        } catch (_) {}
      }
    } catch (_) {}

    sub = socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final datagram = socket!.receive();
        if (datagram == null) return;
        try {
          ips.addAll(parseMdnsResponses(datagram.data));
        } catch (_) {}
      }
    });

    final queries = <(String, int)>[
      ('_ssh._tcp.local', 12), // PTR
      ('_ssh._tcp.local', 33), // SRV
      ('raspberrypi.local', 1), // A
      ('garage.pi.local', 1),
      ('openpi.local', 1),
    ];
    for (var round = 0; round < 2; round++) {
      for (final (name, type) in queries) {
        if (isCancelled()) return ips;
        final packet = buildMdnsQuery(name, type);
        socket.send(packet, multicast, 5353);
        // Auch als Broadcast ins Subnetz, hilft auf manchen Android-Geräten.
      }
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
  } catch (_) {
    // Ohne mDNS bleibt der Subnetz-Scan als Fallback.
  } finally {
    await sub?.cancel();
    socket?.close();
  }
  return ips;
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
    ..setUint16(2, 0x8001); // IN + Cache-Flush-Bit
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

/// Parst A-Einträge (IPv4) aus einer mDNS-Antwort.
Set<String> parseMdnsResponses(Uint8List data) {
  final ips = <String>{};
  if (data.length < 12) return ips;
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
    if (type == 1 && rdlen == 4 && rdataStart + 4 <= data.length) {
      ips.add(
        '${data[rdataStart]}.${data[rdataStart + 1]}.'
        '${data[rdataStart + 2]}.${data[rdataStart + 3]}',
      );
    }
    pos = rdataStart + rdlen;
  }
  return ips;
}

/// Sucht SSH-Server im lokalen Netz:
/// mDNS → bekannte `.local`-Namen → Subnetz-Scan (TCP-Connect + SSH-Banner).
Future<List<DiscoveredHost>> scanNetwork({
  required void Function(DiscoveredHost) onFound,
  required bool Function() isCancelled,
  int port = 22,
}) async {
  final found = <DiscoveredHost>[];
  final seen = <String>{};

  void add(DiscoveredHost host) {
    if (seen.add(host.key)) {
      found.add(host);
      onFound(host);
    }
  }

  await _acquireMulticastLock();
  try {
    // 1) mDNS
    final mdns = await _mdnsIps(isCancelled);
    if (!isCancelled() && mdns.isNotEmpty) {
      await _probeHosts(mdns, port, 'mDNS', add, isCancelled, seen);
    }

    // 2) Bekannte Hostnamen auflösen
    if (!isCancelled()) {
      const names = [
        'raspberrypi.local',
        'garage.pi.local',
        'openpi.local',
        'pi.local',
      ];
      final resolved = <String>[];
      await Future.wait(
        names.map((name) async {
          try {
            final addresses = await InternetAddress.lookup(name)
                .timeout(const Duration(seconds: 2));
            for (final a in addresses) {
              if (a.type == InternetAddressType.IPv4) {
                resolved.add(a.address);
              }
            }
          } catch (_) {}
        }),
      );
      if (resolved.isNotEmpty && !isCancelled()) {
        await _probeHosts(
          resolved.toSet(),
          port,
          'Hostname',
          add,
          isCancelled,
          seen,
        );
      }
    }

    // 3) Subnetz-Scan /24 aller eigenen IPv4-Netze
    if (!isCancelled()) {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final subnets = <String>{};
      final own = <String>{};
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          own.add(addr.address);
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            subnets.add('${parts[0]}.${parts[1]}.${parts[2]}');
          }
        }
      }
      for (final base in subnets) {
        final hosts = [
          for (var i = 1; i <= 254; i++)
            if (!own.contains('$base.$i')) '$base.$i',
        ];
        await _probeHosts(hosts, port, 'Netzwerk-Scan', add, isCancelled, seen);
        if (isCancelled()) break;
      }
    }
  } finally {
    await _releaseMulticastLock();
  }

  found.sort((a, b) => a.host.compareTo(b.host));
  return found;
}
