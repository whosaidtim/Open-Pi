import 'dart:convert';

import 'package:material_ui/material_ui.dart';

enum MetricType { cpuLoad, temperature, memory, disk, network, power }

extension MetricTypeX on MetricType {
  String get title => switch (this) {
    MetricType.cpuLoad => 'CPU-Last',
    MetricType.temperature => 'Temperatur',
    MetricType.memory => 'Speicher',
    MetricType.disk => 'Festplattennutzung',
    MetricType.network => 'Netzwerk',
    MetricType.power => 'Leistungsaufnahme',
  };

  IconData get icon => switch (this) {
    MetricType.cpuLoad => Icons.developer_board_outlined,
    MetricType.temperature => Icons.thermostat_outlined,
    MetricType.memory => Icons.memory_outlined,
    MetricType.disk => Icons.storage_outlined,
    MetricType.network => Icons.wifi_outlined,
    MetricType.power => Icons.bolt_outlined,
  };

  Color get accent => switch (this) {
    MetricType.cpuLoad => const Color(0xFF1E88E5),
    MetricType.temperature => const Color(0xFFEF6C00),
    MetricType.memory => const Color(0xFF00897B),
    MetricType.disk => const Color(0xFF7E57C2),
    MetricType.network => const Color(0xFF039BE5),
    MetricType.power => const Color(0xFFC17900),
  };

  String get unit => switch (this) {
    MetricType.cpuLoad || MetricType.memory || MetricType.disk => '%',
    MetricType.temperature => '°C',
    MetricType.network => 'Mbit/s',
    MetricType.power => 'W',
  };

  double get warningThreshold => switch (this) {
    MetricType.cpuLoad => 75,
    MetricType.temperature => 65,
    MetricType.memory => 75,
    MetricType.disk => 85,
    MetricType.network => 150,
    MetricType.power => 8,
  };

  double get criticalThreshold => switch (this) {
    MetricType.cpuLoad => 90,
    MetricType.temperature => 80,
    MetricType.memory => 90,
    MetricType.disk => 95,
    MetricType.network => 300,
    MetricType.power => 10,
  };

  bool get isPercent =>
      this == MetricType.cpuLoad ||
      this == MetricType.memory ||
      this == MetricType.disk;
}

enum CameraSource {
  none('Keine'),
  csi('CSI-Kameramodul'),
  usb('USB-Webcam');

  const CameraSource(this.label);
  final String label;
}

/// Gespeichertes Verbindungsprofil (ohne Geheimnis/Passwort).
class PiProfile {
  const PiProfile({
    required this.id,
    required this.host,
    required this.port,
    required this.username,
    this.name,
    this.model,
    this.cameraUrl,
    this.cameraSource = CameraSource.none,
    this.cameraDevice = '/dev/video0',
  });

  final String id;
  final String host;
  final int port;
  final String username;
  final String? name;
  final String? model;

  ///Legacy-Feld (Snapshot-URL) – wird nicht mehr für die Vorschau genutzt,
  /// bleibt für ältere Profile im JSON lesbar.
  final String? cameraUrl;
  final CameraSource cameraSource;
  final String cameraDevice;

  String get displayName => (name != null && name!.isNotEmpty) ? name! : host;
  String get subtitle =>
      [model, '$username@$host:$port'].whereType<String>().join(' · ');

  PiProfile copyWith({
    String? name,
    String? model,
    String? cameraUrl,
    CameraSource? cameraSource,
    String? cameraDevice,
  }) {
    return PiProfile(
      id: id,
      host: host,
      port: port,
      username: username,
      name: name ?? this.name,
      model: model ?? this.model,
      cameraUrl: cameraUrl ?? this.cameraUrl,
      cameraSource: cameraSource ?? this.cameraSource,
      cameraDevice: cameraDevice ?? this.cameraDevice,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'host': host,
    'port': port,
    'username': username,
    'name': name,
    'model': model,
    'cameraUrl': cameraUrl,
    'cameraSource': cameraSource.name,
    'cameraDevice': cameraDevice,
  };

  factory PiProfile.fromJson(Map<String, dynamic> j) => PiProfile(
    id: j['id'] as String,
    host: j['host'] as String,
    port: (j['port'] as num?)?.toInt() ?? 22,
    username: j['username'] as String? ?? 'pi',
    name: j['name'] as String?,
    model: j['model'] as String?,
    cameraUrl: j['cameraUrl'] as String?,
    cameraSource: CameraSource.values.firstWhere(
      (s) => s.name == j['cameraSource'],
      orElse: () => CameraSource.none,
    ),
    cameraDevice: j['cameraDevice'] as String? ?? '/dev/video0',
  );

  static String encodeList(List<PiProfile> profiles) =>
      jsonEncode(profiles.map((p) => p.toJson()).toList());

  static List<PiProfile> decodeList(String raw) {
    final data = jsonDecode(raw) as List;
    return data
        .map((e) => PiProfile.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}

/// Echte Messwerte vom Pi. Felder sind nullable, wenn der Pi einen Wert
/// nicht liefert (z. B. Leistungsaufnahme wird nicht von jedem Modell
/// gemeldet).
class Telemetry {
  const Telemetry({
    this.cpuLoad,
    this.temperatureC,
    this.memoryPercent,
    this.memoryUsedGb,
    this.memoryTotalGb,
    this.diskPercent,
    this.diskUsedGb,
    this.diskTotalGb,
    this.networkDownMbps,
    this.networkUpMbps,
    this.powerW,
    this.cpuGhz,
    this.maxCpuGhz,
    this.uptime,
    this.swapUsedMb,
    this.swapTotalMb,
  });

  final double? cpuLoad;
  final double? temperatureC;
  final double? memoryPercent;
  final double? memoryUsedGb;
  final double? memoryTotalGb;
  final double? diskPercent;
  final double? diskUsedGb;
  final double? diskTotalGb;
  final double? networkDownMbps;
  final double? networkUpMbps;
  final double? powerW;
  final double? cpuGhz;
  final double? maxCpuGhz;
  final Duration? uptime;
  final double? swapUsedMb;
  final double? swapTotalMb;

  double? valueFor(MetricType type) => switch (type) {
    MetricType.cpuLoad => cpuLoad,
    MetricType.temperature => temperatureC,
    MetricType.memory => memoryPercent,
    MetricType.disk => diskPercent,
    MetricType.network => networkDownMbps,
    MetricType.power => powerW,
  };

  double fractionFor(MetricType type) {
    final v = valueFor(type);
    if (v == null) return 0;
    final max = switch (type) {
      MetricType.temperature => 100.0,
      MetricType.network => 150.0,
      MetricType.power => 10.0,
      _ => 100.0,
    };
    return (v / max).clamp(0, 1).toDouble();
  }

  String formattedValue(MetricType type) {
    final v = valueFor(type);
    if (v == null) return '—';
    if (type.isPercent || type == MetricType.temperature) {
      return v.round().toString();
    }
    return v.toStringAsFixed(1);
  }

  String sublabelFor(MetricType type) => switch (type) {
    MetricType.cpuLoad =>
      cpuGhz == null ? 'Kein Wert' : '${cpuGhz!.toStringAsFixed(1)} GHz',
    MetricType.temperature =>
      temperatureC == null
          ? 'Kein Sensor'
          : temperatureC! >= 80
          ? 'Kritisch'
          : temperatureC! >= 65
          ? 'Warm'
          : 'Normal',
    MetricType.memory =>
      (memoryUsedGb == null || memoryTotalGb == null)
          ? 'Kein Wert'
          : '${memoryUsedGb!.toStringAsFixed(1)} GB/${memoryTotalGb!.toStringAsFixed(1)} GB',
    MetricType.disk =>
      (diskUsedGb == null || diskTotalGb == null)
          ? 'Kein Wert'
          : '${diskUsedGb!.round()} GB/${diskTotalGb!.round()} GB',
    MetricType.network =>
      networkUpMbps == null
          ? 'Kein Wert'
          : '↑ ${networkUpMbps!.toStringAsFixed(1)} Mbit/s',
    MetricType.power => powerW == null ? 'Nicht verfügbar' : 'Stabil',
  };

  String statusFor(MetricType type) {
    final v = valueFor(type);
    if (v == null) return 'Nicht verfügbar';
    if (v >= type.criticalThreshold) return 'Kritisch';
    if (v >= type.warningThreshold) return 'Erhöht';
    return 'Im normalen Bereich';
  }
}

class MetricSample {
  const MetricSample(this.time, this.value);
  final DateTime time;
  final double value;
}

class ServiceItem {
  ServiceItem({
    required this.id,
    required this.name,
    required this.description,
    required this.icon,
    required this.accent,
    required this.active,
    this.isContainer = false,
    this.canToggle = true,
  });

  final String id;
  final String name;
  final String description;
  final IconData icon;
  final Color accent;
  bool active;
  final bool isContainer;
  final bool canToggle;

  String get statusLabel => active ? 'Aktiv' : 'Gestoppt';
}

enum AlertSeverity { critical, warning, info }

class AlertItem {
  AlertItem({
    required this.id,
    required this.title,
    required this.body,
    required this.detail,
    required this.time,
    required this.icon,
    required this.severity,
    this.read = false,
  });

  final String id;
  final String title;
  final String body;
  final String detail;
  final DateTime time;
  final IconData icon;
  final AlertSeverity severity;
  bool read;
}

class FsEntry {
  const FsEntry({
    required this.name,
    required this.isFolder,
    required this.modified,
    this.sizeBytes,
    this.isLink = false,
  });

  final String name;
  final bool isFolder;
  final DateTime? modified;
  final int? sizeBytes;
  final bool isLink;
}

class DockerContainer {
  const DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.status,
    required this.ports,
  });

  final String id;
  final String name;
  final String image;
  final String status;
  final String ports;

  bool get running => status.toLowerCase().startsWith('up');
}

class ContainerPortBinding {
  const ContainerPortBinding({
    required this.containerPort,
    required this.protocol,
    this.hostPort,
    this.hostIp,
  });

  final int containerPort;
  final String protocol;
  final int? hostPort;
  final String? hostIp;

  bool get published => hostPort != null;
  String get exposedLabel => '$containerPort/$protocol';
  String get label =>
      published ? '$hostIp:$hostPort → $containerPort/$protocol' : exposedLabel;
}

class DockerContainerDetail {
  const DockerContainerDetail({
    required this.name,
    required this.image,
    required this.status,
    required this.running,
    required this.ports,
    required this.ipAddress,
    this.created,
    this.startedAt,
  });

  final String name;
  final String image;
  final String status;
  final bool running;
  final List<ContainerPortBinding> ports;
  final String? ipAddress;
  final String? created;
  final String? startedAt;

  String get exposedPortsLabel =>
      ports.isEmpty ? '—' : ports.map((p) => p.exposedLabel).join(', ');
}

class CronJob {
  const CronJob({
    required this.schedule,
    required this.command,
    required this.active,
    required this.source,
    required this.lineIndex,
  });

  final String schedule;
  final String command;
  final bool active;

  /// 'user' (crontab des Benutzers) oder 'system' (/etc/crontab, cron.d)
  final String source;
  final int lineIndex;

  String get humanSchedule {
    final f = schedule.trim().split(RegExp(r'\s+'));
    if (f.length < 5) return schedule;
    const dow = ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa'];
    if (f[0] == '*' &&
        f[1] == '*' &&
        f[2] == '*' &&
        f[3] == '*' &&
        f[4] == '*') {
      return 'Jede Minute';
    }
    if (f[2] == '*' && f[3] == '*' && f[4] == '*') {
      if (f[0] == '*' && f[1] == '*') return 'Stündlich';
      return 'Täglich um ${f[1].padLeft(2, '0')}:${f[0].padLeft(2, '0')} Uhr';
    }
    if (f[4] != '*') {
      // Wochentag kann 0–7 sein (7 = Sonntagnummer wird wie 0 behandelt),
      // außerdem Bereiche wie 1-5 und Monatstage mit * kombiniert.
      String dayName(int value) {
        final index = value % 7;
        return dow[index < 0 ? 0 : index];
      }

      final dayLabels = <String>[];
      for (final part in f[4].split(',')) {
        final token = part.trim();
        if (token.isEmpty || token == '*') continue;
        final range = token.split('-');
        if (range.length == 2) {
          final start = int.tryParse(range[0]);
          final end = int.tryParse(range[1]);
          if (start != null &&
              end != null &&
              end >= start &&
              end - start <= 6) {
            dayLabels.add('${dayName(start)}–${dayName(end)}');
            continue;
          }
        }
        final leading = RegExp(r'^\d+').firstMatch(token)?.group(0);
        final value = leading != null ? int.tryParse(leading) : null;
        if (value != null) dayLabels.add(dayName(value));
      }
      final days = dayLabels.isEmpty ? f[4] : dayLabels.join(', ');
      return 'Wöchentlich ($days) um ${f[1].padLeft(2, '0')}:${f[0].padLeft(2, '0')} Uhr';
    }
    return schedule;
  }
}

class ProcessInfoItem {
  const ProcessInfoItem({
    required this.pid,
    required this.ppid,
    required this.user,
    required this.cpuPercent,
    required this.memPercent,
    required this.elapsed,
    required this.command,
  });

  final int pid;
  final int ppid;
  final String user;
  final double cpuPercent;
  final double memPercent;
  final String elapsed;
  final String command;
}

/// Dekodiert das `vcgencmd get_throttled`-Bitfeld.
/// Bits 0–3: aktuell aktiv, Bits 16–19: seit Systemstart bereits aufgetreten.
List<String> throttleReasons(int flags, {bool historical = false}) {
  final shift = historical ? 16 : 0;
  bool bit(int b) => flags & (1 << (b + shift)) != 0;
  return [
    if (bit(0)) 'Unterversorgung (Under-Voltage)',
    if (bit(1)) 'ARM-Frequenz begrenzt',
    if (bit(2)) 'Leistung gedrosselt (Throttling)',
    if (bit(3)) 'Soft-Temperaturlimit aktiv',
  ];
}

class ThrottleStatus {
  const ThrottleStatus({
    this.available = false,
    this.flags = 0,
    this.voltageCore,
    this.armClockGhz,
    this.maxClockGhz,
  });

  /// Keine Werte vom Pi lieferbar (z. B. kein vcgencmd).
  final bool available;
  final int flags;
  final double? voltageCore;
  final double? armClockGhz;
  final double? maxClockGhz;

  bool get activeNow => flags & 0xF != 0;
  bool get occurredSinceBoot => flags & 0xF0000 != 0;
  List<String> get currentReasons => throttleReasons(flags);
  List<String> get historicalReasons =>
      throttleReasons(flags, historical: true);
}

class SystemEvent {
  const SystemEvent({
    required this.time,
    required this.category,
    required this.reason,
    required this.message,
  });

  final DateTime? time;
  final String category;
  final String reason;
  final String message;
}

enum PinKind { power33, power5, ground, gpio, reserved }

enum PinState { input, high, low, unknown }

class GpioPin {
  GpioPin({
    required this.physical,
    required this.label,
    required this.sublabel,
    required this.kind,
    this.bcm,
    this.state = PinState.unknown,
  });

  final int physical;
  final String label;
  final String sublabel;
  final PinKind kind;
  final int? bcm;
  PinState state;

  String get stateLabel => switch (state) {
    PinState.input => 'Input',
    PinState.high => 'HIGH',
    PinState.low => 'LOW',
    PinState.unknown => sublabel,
  };
}
