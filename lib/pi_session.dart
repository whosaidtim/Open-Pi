import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'models.dart';

enum PiConnectionStatus { disconnected, connecting, connected }

enum AuthType { password, privateKey }

class PiSecret {
  const PiSecret.password(this.password)
    : type = AuthType.password,
      privateKeyPem = null,
      keyPassphrase = null;

  const PiSecret.privateKey(this.privateKeyPem, {this.keyPassphrase})
    : type = AuthType.privateKey,
      password = null;

  final AuthType type;
  final String? password;
  final String? privateKeyPem;
  final String? keyPassphrase;

  bool get hasSudoPassword =>
      type == AuthType.password && (password?.isNotEmpty ?? false);
}

class PiConnectionException implements Exception {
  PiConnectionException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PiCommandException implements Exception {
  PiCommandException(this.message);
  final String message;
  @override
  String toString() => message;
}

///callback vom UI für unbekannte Host-Keys.
typedef HostKeyPrompt = Future<({bool trust, bool remember})> Function(
  String type,
  String fingerprint,
);

/// Verwaltet die echte SSH-Verbindung zu einem Raspberry Pi und alle
/// darüber geladenen Daten (Telemetrie, Dienste, Docker, Dateien, GPIO).
class PiSession extends ChangeNotifier {
  PiConnectionStatus _status = PiConnectionStatus.disconnected;
  String? _lastError;
  PiProfile? _activeProfile;
  PiSecret? _activeSecret;
  SSHClient? _client;
  SftpClient? _sftp;
  Timer? _pollTimer;
  bool _polling = false;
  bool _disposed = false;

  List<PiProfile> profiles = [];
  final Map<String, String> _knownHosts = {}; // "host:port" -> fingerprint

  Telemetry? telemetry;
  DateTime? lastSampleAt;
  final Map<MetricType, List<MetricSample>> _history = {
    for (final m in MetricType.values) m: <MetricSample>[],
  };
  List<AlertItem> alerts = [];
  ThrottleStatus throttleStatus = const ThrottleStatus();
  List<SystemEvent> systemEvents = [];

  /// Messwerte von VOR dieser Verbindung: lokal gespeicherte frühere
  /// Sitzungen plus sysstat-Daten (`sar`) der letzten 7 Tage vom Pi.
  Map<MetricType, List<MetricSample>> historicalSamples = {
    for (final m in MetricType.values) m: <MetricSample>[],
  };
  Map<String, Map<MetricType, List<MetricSample>>>? _sarByDayCache;

  bool get hasHistoricalData =>
      historicalSamples.values.any((list) => list.isNotEmpty);

  /// Frühere + aktuelle Messwerte einer Metrik, chronologisch zusammengeführt.
  List<MetricSample> allSamplesFor(MetricType metric) {
    final merged = [
      ...?(historicalSamples[metric]),
      ...(_history[metric] ?? const <MetricSample>[]),
    ]..sort((a, b) => a.time.compareTo(b.time));
    final result = <MetricSample>[];
    for (final sample in merged) {
      if (result.isNotEmpty &&
          result.last.time.millisecondsSinceEpoch ==
              sample.time.millisecondsSinceEpoch) {
        result[result.length - 1] = sample;
      } else {
        result.add(sample);
      }
    }
    return result;
  }

  List<ServiceItem> services = [];
  List<DockerContainer> containers = [];
  bool? dockerAvailable;

  /// sysstat (7-Tage-Verlauf): null = noch nicht geprüft, false = fehlt.
  bool? sysstatInstalled;
  bool _sysstatInstalling = false;
  bool _aptAvailable = false;
  bool _sudoNoPass = false;

  bool get sysstatInstalling => _sysstatInstalling;

  /// Automatische Installation ist möglich, wenn apt vorhanden ist und
  /// wir entweder passwortlos sudo nutzen können oder das SSH-Passwort
  /// für `sudo -S` kennen.
  bool get canInstallSysstat =>
      sysstatInstalled == false &&
      _aptAvailable &&
      (_sudoNoPass || (_activeSecret?.hasSudoPassword ?? false));
  List<GpioPin> pins = _buildPinHeader();
  String? homeDirectory;
  bool servicesLoaded = false;
  bool containersLoaded = false;

  ({int rx, int tx, DateTime at})? _lastNetCounter;
  final Map<String, DateTime> _lastAlertAt = {};
  final Map<String, SSHPortForward> _tunnels = {};
  File? _historyFile;

  /// Wird bei neuen Schwellenwert-Alarmen aufgerufen (z. B. für
  /// lokale Benachrichtigungen / Push-Alarme).
  void Function(AlertItem alert)? onAlertCreated;

  PiConnectionStatus get status => _status;
  bool get isConnected =>
      _status == PiConnectionStatus.connected && _client != null;
  String? get lastError => _lastError;
  PiProfile? get activeProfile => _activeProfile;
  SSHClient? get client => _client;

  Map<MetricType, List<MetricSample>> get history => _history;

  int get unreadAlerts => alerts.where((a) => !a.read).length;

  static List<GpioPin> _buildPinHeader() {
    GpioPin gpio(int n, String label, int bcm) => GpioPin(
      physical: n,
      label: label,
      sublabel: 'Unbekannt',
      kind: PinKind.gpio,
      bcm: bcm,
    );
    GpioPin power(int n, String label, String sub) => GpioPin(
      physical: n,
      label: label,
      sublabel: sub,
      kind: label.startsWith('3.3') ? PinKind.power33 : PinKind.power5,
    );
    GpioPin gnd(int n) => GpioPin(
      physical: n,
      label: 'Ground (GND)',
      sublabel: '0V Reference',
      kind: PinKind.ground,
    );
    return [
      power(1, '3.3V Power', 'DC 3.3V Supply'),
      power(2, '5V Power', 'DC 5.0V Supply'),
      gpio(3, 'GPIO2', 2),
      power(4, '5V Power', 'DC 5.0V Supply'),
      gpio(5, 'GPIO3', 3),
      gnd(6),
      gpio(7, 'GPIO4', 4),
      gpio(8, 'GPIO14', 14),
      gnd(9),
      gpio(10, 'GPIO15', 15),
      gpio(11, 'GPIO17', 17),
      gpio(12, 'GPIO18', 18),
      gpio(13, 'GPIO27', 27),
      gnd(14),
      gpio(15, 'GPIO22', 22),
      gpio(16, 'GPIO23', 23),
      power(17, '3.3V Power', 'DC 3.3V Supply'),
      gpio(18, 'GPIO24', 24),
      gpio(19, 'GPIO10', 10),
      gnd(20),
      gpio(21, 'GPIO9', 9),
      gpio(22, 'GPIO25', 25),
      gpio(23, 'GPIO11', 11),
      gpio(24, 'GPIO8', 8),
      gnd(25),
      gpio(26, 'GPIO7', 7),
    ];
  }

  // ---------- Persistenz (Profile + bekannte Host-Keys, keine Passwörter) ----------

  Future<void> loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawProfiles = prefs.getString('pi_profiles');
      if (rawProfiles != null && rawProfiles.isNotEmpty) {
        profiles = PiProfile.decodeList(rawProfiles);
      }
      final rawHosts = prefs.getString('known_host_keys');
      if (rawHosts != null && rawHosts.isNotEmpty) {
        final decoded = jsonDecode(rawHosts) as Map<String, dynamic>;
        _knownHosts.addAll(decoded.map((k, v) => MapEntry(k, v as String)));
      }
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pi_profiles', PiProfile.encodeList(profiles));
    } catch (_) {}
  }

  Future<void> _saveKnownHosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('known_host_keys', jsonEncode(_knownHosts));
    } catch (_) {}
  }

  void updateActiveProfile({
    String? cameraUrl,
    CameraSource? cameraSource,
    String? cameraDevice,
  }) {
    final current = _activeProfile;
    if (current == null) return;
    _activeProfile = current.copyWith(
      cameraUrl: cameraUrl,
      cameraSource: cameraSource,
      cameraDevice: cameraDevice,
    );
    upsertProfile(_activeProfile!);
    notifyListeners();
  }

  void deleteProfile(String id) {
    profiles.removeWhere((p) => p.id == id);
    _saveProfiles();
    notifyListeners();
  }

  void upsertProfile(PiProfile profile) {
    final i = profiles.indexWhere((p) => p.id == profile.id);
    if (i >= 0) {
      profiles[i] = profile;
    } else {
      profiles.add(profile);
    }
    _saveProfiles();
  }

  // ---------- Verbindung ----------

  Future<void> connect({
    required PiProfile profile,
    required PiSecret secret,
    required HostKeyPrompt onUnknownHostKey,
  }) async {
    await disconnect();
    _status = PiConnectionStatus.connecting;
    _lastError = null;
    notifyListeners();
    SSHClient? client;
    try {
      final socket = await SSHSocket.connect(
        profile.host,
        profile.port,
      ).timeout(const Duration(seconds: 10));
      final key = '${profile.host}:${profile.port}';
      List<SSHKeyPair>? identities;
      if (secret.type == AuthType.privateKey &&
          (secret.privateKeyPem?.isNotEmpty ?? false)) {
        identities = SSHKeyPair.fromPem(
          secret.privateKeyPem!,
          secret.keyPassphrase,
        );
      }
      client = SSHClient(
        socket,
        username: profile.username,
        identities: identities,
        onPasswordRequest: secret.type == AuthType.password
            ? () => secret.password
            : null,
        handshakeTimeout: const Duration(seconds: 15),
        onVerifyHostKey: (type, fingerprint) async {
          final fp = utf8.decode(fingerprint);
          final known = _knownHosts[key];
          if (known != null) return known == fp;
          final answer = await onUnknownHostKey(type, fp);
          if (answer.trust && answer.remember) {
            _knownHosts[key] = fp;
            await _saveKnownHosts();
          }
          return answer.trust;
        },
      );
      await client.authenticated.timeout(const Duration(seconds: 20));

      _client = client;
      _activeSecret = secret;
      _sftp = null;
      _resetLiveData();

      // Identität des Geräts laden
      final identity = await _runText(
        "hostname 2>/dev/null; "
        "tr -d '\\0' < /proc/device-tree/model 2>/dev/null; echo; "
        'cd ~ 2>/dev/null && pwd; '
        ". /etc/os-release 2>/dev/null && echo \"\$PRETTY_NAME\"",
      );
      final lines = identity.split('\n').map((e) => e.trim()).toList();
      final hostName = lines.isNotEmpty && lines[0].isNotEmpty
          ? lines[0]
          : null;
      final model = lines.length > 1 && lines[1].isNotEmpty ? lines[1] : null;
      homeDirectory = lines.length > 2 && lines[2].startsWith('/')
          ? lines[2]
          : (lines.length > 2 ? lines[2] : null);

      _activeProfile = profile.copyWith(name: hostName, model: model);
      upsertProfile(_activeProfile!);
      unawaited(_initHistoryFile());

      _status = PiConnectionStatus.connected;
      notifyListeners();

      await pollNow();
      unawaited(loadSystemEvents());
      unawaited(loadHistoricalMetrics());
      unawaited(_checkSysstat());
      unawaited(refreshServices());
      unawaited(refreshContainers());
      unawaited(refreshGpio());

      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        unawaited(pollNow());
      });
    } catch (e) {
      _status = PiConnectionStatus.disconnected;
      _lastError = _friendlyError(e, profile);
      try {
        await client?.close();
      } catch (_) {}
      _client = null;
      notifyListeners();
      rethrow;
    }
  }

  String _friendlyError(Object e, PiProfile profile) {
    final text = e.toString();
    if (text.contains('SSHAuth') ||
        text.contains('Authentication') ||
        text.contains('auth')) {
      return 'Authentifizierung fehlgeschlagen. Bitte Benutzername und '
          'Passwort/Schlüssel prüfen (Standard auf dem Pi: „pi“).';
    }
    if (text.contains('Socket') ||
        text.contains('Handshake') ||
        text.contains('Timeout') ||
        text.contains('timed out')) {
      return 'Keine Verbindung zu ${profile.host}:${profile.port}. '
          'Ist der Pi eingeschaltet, im selben Netz und läuft SSH (Port ${profile.port})?';
    }
    if (text.contains('Hostkey') || text.contains('host key')) {
      return 'Host-Key wurde abgelehnt. Die Verbindung wurde aus Sicherheitsgründen abgebrochen.';
    }
    return 'Verbindung fehlgeschlagen: $text';
  }

  Future<void> disconnect() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_cameraTunnel != null && !_cameraTunnel!.isClosed) {
      try {
        await stopCameraStream();
      } catch (_) {}
    }
    for (final tunnel in _tunnels.values) {
      try {
        await tunnel.close();
      } catch (_) {}
    }
    _tunnels.clear();
    try {
      await _client?.close();
    } catch (_) {}
    _client = null;
    _sftp = null;
    _activeSecret = null;
    if (_status != PiConnectionStatus.disconnected) {
      _status = PiConnectionStatus.disconnected;
    }
    _activeProfile = null;
    _resetLiveData();
    if (!_disposed) notifyListeners();
  }

  void _resetLiveData() {
    telemetry = null;
    lastSampleAt = null;
    for (final list in _history.values) {
      list.clear();
    }
    alerts = [];
    for (final list in historicalSamples.values) {
      list.clear();
    }
    _sarByDayCache = null;
    throttleStatus = const ThrottleStatus();
    systemEvents = [];
    services = [];
    containers = [];
    dockerAvailable = null;
    sysstatInstalled = null;
    _sysstatInstalling = false;
    _aptAvailable = false;
    _sudoNoPass = false;
    servicesLoaded = false;
    containersLoaded = false;
    _lastNetCounter = null;
    _lastAlertAt.clear();
    pins = _buildPinHeader();
  }

  // ---------- SSH-Ausführung ----------

  Future<SSHRunResult> run(String command) async {
    final client = _client;
    if (client == null) throw PiConnectionException('Nicht verbunden.');
    return client.runWithResult(command);
  }

  Future<String> _runText(String command) async {
    final result = await run(command);
    final out = utf8.decode(result.stdout);
    if (result.exitCode != null && result.exitCode != 0) {
      final err = utf8.decode(result.stderr).trim();
      throw PiCommandException(
        err.isNotEmpty
            ? err
            : 'Befehl fehlgeschlagen (Exit ${result.exitCode}).',
      );
    }
    return out;
  }

  Future<SSHRunResult> _runCaptured(
    String command, {
    String? stdinText,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final client = _client;
    if (client == null) throw PiConnectionException('Nicht verbunden.');
    final session = await client.execute(command);
    final out = BytesBuilder(copy: false);
    final err = BytesBuilder(copy: false);
    final subs = [
      session.stdout.listen(out.add),
      session.stderr.listen(err.add),
    ];
    if (stdinText != null) {
      session.stdin.add(Uint8List.fromList(utf8.encode(stdinText)));
    }
    await session.stdin.close();
    final code = await session.waitForExit(timeout: timeout);
    for (final s in subs) {
      await s.cancel();
    }
    final stdoutBytes = out.takeBytes();
    final stderrBytes = err.takeBytes();
    return SSHRunResult(
      output: Uint8List.fromList([...stdoutBytes, ...stderrBytes]),
      stdout: stdoutBytes,
      stderr: stderrBytes,
      exitCode: code,
      exitSignal: null,
    );
  }

  /// Führt einen Befehl ggf. mit sudo aus: erst `sudo -n` (passwortlos),
  /// sonst mit dem hinterlegten SSH-Passwort über stdin (`sudo -S`).
  Future<SSHRunResult> _runPrivileged(
    String command, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final plain = await _runCaptured(
      'sudo -n $command 2>/dev/null',
      timeout: timeout,
    );
    if (plain.exitCode == 0) return plain;
    final secret = _activeSecret;
    if (secret != null && secret.hasSudoPassword) {
      final result = await _runCaptured(
        'sudo -S sh -c ${_shellQuote(command)}',
        stdinText: '${secret.password}\n',
        timeout: timeout,
      );
      return result;
    }
    return plain;
  }

  // ---------- sysstat (7-Tage-Verlauf) ----------

  /// Prüft, ob `sar` (sysstat) installiert ist und ob eine Installation
  /// per apt möglich wäre. Läuft nach jedem Verbinden automatisch.
  Future<void> _checkSysstat() async {
    if (!isConnected) return;
    try {
      final result = await _runCaptured(
        'if command -v sar >/dev/null 2>&1; then echo "have-sar"; fi; '
        'if command -v apt-get >/dev/null 2>&1 && command -v dpkg >/dev/null 2>&1; '
        'then echo "have-apt"; fi; '
        'if sudo -n true >/dev/null 2>&1; then echo "sudo-nopass"; fi',
      );
      final lines = utf8
          .decode(result.stdout)
          .split('\n')
          .map((e) => e.trim())
          .toSet();
      if (!isConnected) return;
      sysstatInstalled = lines.contains('have-sar');
      _aptAvailable = lines.contains('have-apt');
      _sudoNoPass = lines.contains('sudo-nopass');
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  /// Installiert sysstat per apt (nur mit passenden Rechten) und lädt
  /// anschließend die Historie neu.
  Future<void> installSysstat() async {
    if (!isConnected) throw PiConnectionException('Nicht verbunden.');
    if (_sysstatInstalling) return;
    if (sysstatInstalled == true) return;
    if (!_aptAvailable) {
      throw PiCommandException(
        'Automatisch geht es nur mit apt. Bitte sysstat auf dem Pi von Hand installieren.',
      );
    }
    _sysstatInstalling = true;
    notifyListeners();
    try {
      final result = await _runPrivileged(
        'env DEBIAN_FRONTEND=noninteractive apt-get install -y '
        '-o Dpkg::Options::=--force-confdef '
        '-o Dpkg::Options::=--force-confold sysstat',
        timeout: const Duration(seconds: 180),
      );
      if (result.exitCode != 0) {
        final err = _cleanPackageOutput(
          utf8.decode(result.stdout) + utf8.decode(result.stderr),
        );
        throw PiCommandException(
          err.isEmpty
              ? 'Installation fehlgeschlagen. Fehlen sudo-Rechte?'
              : 'Installation fehlgeschlagen: $err',
        );
      }
      // Dienst gleich aktivieren; wenn das scheitert, ist sysstat trotzdem da.
      try {
        await _runPrivileged(
          'systemctl enable --now sysstat',
          timeout: const Duration(seconds: 15),
        );
      } catch (_) {}
      await _checkSysstat();
      unawaited(loadHistoricalMetrics());
    } finally {
      _sysstatInstalling = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Filtert Paketverwaltungs-Rauschen und sudo-Passwortzeilen aus der
  /// Fehlermeldung, damit in der App nur die brauchbare Zeile steht.
  String _cleanPackageOutput(String raw) {
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where(
          (l) =>
              l.isNotEmpty &&
              !l.startsWith('[sudo]') &&
              !l.startsWith('Reading package') &&
              !l.startsWith('Building dependency') &&
              !l.startsWith('Reading state'),
        )
        .toList();
    final tail = lines.length > 3 ? lines.sublist(lines.length - 3) : lines;
    var text = tail.join(' ');
    if (text.length > 220) text = '${text.substring(0, 220)}…';
    return text;
  }

  static String _shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  /// Erstellt eine interaktive PTY-Shell (echtes SSH-Terminal).
  Future<SSHSession> openShell({int width = 100, int height = 30}) async {
    final client = _client;
    if (client == null) throw PiConnectionException('Nicht verbunden.');
    // Wichtig: kein `environment` mitsenden. Viele SSH-Server (u. a. auf dem
    // Pi) akzeptieren nur bestimmte Variablen (AcceptEnv) und lehnen den
    // Session-Request sonst komplett ab („Failed to set environment
    // variable: TERM“). Der Terminal-Typ wird bereits über die PTY-
    // Konfiguration übermittelt.
    return client.shell(
      pty: SSHPtyConfig(width: width, height: height),
    );
  }

  // ---------- Telemetrie-Polling ----------

  static const _pollScript = r'''
echo __UPTIME__
awk '{print int($1)}' /proc/uptime 2>/dev/null
echo __CPU__
cpu=$(vmstat 1 2 2>/dev/null | tail -n 1 | awk '{print 100-$15-$16}')
if [ -z "$cpu" ]; then cpu=$(top -bn1 2>/dev/null | awk '/Cpu\(s\)/{print 100-$8}'); fi
echo "$cpu"
echo __TEMP__
vcgencmd measure_temp 2>/dev/null || awk '{printf "%.1f", $1/1000}' /sys/class/thermal/thermal_zone0/temp 2>/dev/null
echo
echo __MEM__
free -m 2>/dev/null | awk 'NR==2{print $2,$3,$7} NR==3{print $2,$3}'
echo __DISK__
df -m / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $2,$3,$5}'
echo __FREQ__
awk '{print $1}' /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null
echo
echo __MAXFREQ__
awk '{print $1}' /sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq 2>/dev/null
echo
echo __THROTTLE__
vcgencmd get_throttled 2>/dev/null
echo __CLOCK__
vcgencmd measure_clock arm 2>/dev/null
echo __VOLT__
vcgencmd measure_volts core 2>/dev/null
echo __NET__
cat /proc/net/dev 2>/dev/null
''';

  Future<void> pollNow() async {
    if (_polling || !isConnected) return;
    _polling = true;
    try {
      final result = await run(_pollScript);
      final text = utf8.decode(result.stdout);
      final sections = _parseSections(text);

      double? parseDouble(String? s) =>
          s == null ? null : double.tryParse(s.trim());

      final uptimeSec = parseDouble(sections['UPTIME']?.split('\n').first);
      final cpu = parseDouble(sections['CPU']?.split('\n').first);
      final tempRaw = (sections['TEMP'] ?? '')
          .replaceAll("temp=", '')
          .replaceAll("'C", '')
          .trim();
      final temp = parseDouble(
        tempRaw.split('\n').firstWhere((e) => e.isNotEmpty, orElse: () => ''),
      );

      String? memLine;
      String? swapLine;
      final memLines = (sections['MEM'] ?? '')
          .split('\n')
          .where((e) => e.trim().isNotEmpty)
          .toList();
      if (memLines.isNotEmpty) memLine = memLines[0];
      if (memLines.length > 1) swapLine = memLines[1];
      final memParts = memLine?.split(RegExp(r'\s+')) ?? [];
      double? memTotal, memUsed, swapTotal, swapUsed;
      if (memParts.length >= 3) {
        memTotal = parseDouble(memParts[0]);
        memUsed = parseDouble(memParts[1]);
      }
      final swapParts = swapLine?.split(RegExp(r'\s+')) ?? [];
      if (swapParts.length >= 2) {
        swapTotal = parseDouble(swapParts[0]);
        swapUsed = parseDouble(swapParts[1]);
      }

      final diskLine = (sections['DISK'] ?? '').trim().split('\n').first;
      final diskParts = diskLine.split(RegExp(r'\s+'));
      double? diskTotalMb, diskUsedMb, diskPct;
      if (diskParts.length >= 3) {
        diskTotalMb = parseDouble(diskParts[0]);
        diskUsedMb = parseDouble(diskParts[1]);
        diskPct = parseDouble(diskParts[2]);
      }

      // scaling_cur_freq liefert je nach Kernel Hz oder kHz – robust normieren.
      final freq = _toGhz(
        parseDouble((sections['FREQ'] ?? '').trim().split('\n').first),
      );
      final maxFreq = _toGhz(
        parseDouble((sections['MAXFREQ'] ?? '').trim().split('\n').first),
      );

      // Drosselungs-Status von vcgencmd (aktuelle + historische Bits)
      final throttleText = sections['THROTTLE'] ?? '';
      final throttleMatch = RegExp(r'0x([0-9a-fA-F]+)')
          .firstMatch(throttleText);
      final throttleFlags = throttleMatch != null
          ? int.tryParse(throttleMatch.group(1)!, radix: 16)
          : null;
      final clockText = sections['CLOCK'] ?? '';
      final clockMatch = RegExp(r'=([0-9]+(?:\.[0-9]+)?)')
          .firstMatch(clockText);
      final armClockGhz = clockMatch != null
          ? _toGhz(double.tryParse(clockMatch.group(1)!))
          : null;
      final voltMatch = RegExp(r'([0-9]+\.[0-9]+)V')
          .firstMatch(sections['VOLT'] ?? '');
      final voltage = voltMatch != null
          ? double.tryParse(voltMatch.group(1)!)
          : null;
      final newThrottleStatus = throttleFlags != null
          ? ThrottleStatus(
              available: true,
              flags: throttleFlags,
              voltageCore: voltage ?? throttleStatus.voltageCore,
              armClockGhz: armClockGhz ?? freq,
              maxClockGhz: maxFreq,
            )
          : throttleStatus;

      // Netzwerk: Byte-Zähler (ohne loopback) zwischen Polls differenzieren.
      int rxTotal = 0, txTotal = 0;
      for (final line in (sections['NET'] ?? '').split('\n')) {
        final colon = line.indexOf(':');
        if (colon < 0) continue;
        final iface = line.substring(0, colon).trim();
        if (iface == 'lo') continue;
        final fields = line.substring(colon + 1).trim().split(RegExp(r'\s+'));
        if (fields.length >= 10) {
          rxTotal += int.tryParse(fields[0]) ?? 0;
          txTotal += int.tryParse(fields[8]) ?? 0;
        }
      }
      final now = DateTime.now();
      double? downMbps, upMbps;
      final last = _lastNetCounter;
      if (last != null && (rxTotal >= last.rx)) {
        final seconds = now.difference(last.at).inMilliseconds / 1000;
        if (seconds > 0.2) {
          downMbps = (rxTotal - last.rx) * 8 / seconds / 1000000;
          upMbps = (txTotal - last.tx) * 8 / seconds / 1000000;
        }
      }
      _lastNetCounter = (rx: rxTotal, tx: txTotal, at: now);

      final previous = telemetry;
      telemetry = Telemetry(
        cpuLoad: cpu ?? previous?.cpuLoad,
        temperatureC: temp ?? previous?.temperatureC,
        memoryPercent: (memUsed != null && memTotal != null && memTotal > 0)
            ? memUsed / memTotal * 100
            : previous?.memoryPercent,
        memoryUsedGb: memUsed != null ? memUsed / 1024 : previous?.memoryUsedGb,
        memoryTotalGb: memTotal != null
            ? memTotal / 1024
            : previous?.memoryTotalGb,
        diskPercent: diskPct ?? previous?.diskPercent,
        diskUsedGb: diskUsedMb != null
            ? diskUsedMb / 1024
            : previous?.diskUsedGb,
        diskTotalGb: diskTotalMb != null
            ? diskTotalMb / 1024
            : previous?.diskTotalGb,
        networkDownMbps: downMbps,
        networkUpMbps: upMbps,
        powerW: previous?.powerW,
        cpuGhz: freq ?? previous?.cpuGhz,
        maxCpuGhz: maxFreq ?? previous?.maxCpuGhz,
        uptime: uptimeSec != null
            ? Duration(seconds: uptimeSec.round())
            : previous?.uptime,
        swapUsedMb: swapUsed ?? previous?.swapUsedMb,
        swapTotalMb: swapTotal ?? previous?.swapTotalMb,
      );
      lastSampleAt = now;

      final t = telemetry!;
      for (final metric in MetricType.values) {
        final v = t.valueFor(metric);
        if (v != null) {
          final list = _history[metric]!;
          list.add(MetricSample(now, v));
          if (list.length > 600) list.removeRange(0, list.length - 600);
        }
      }
      unawaited(_appendHistorySample(t, now));
      _checkThresholds(t, now);
      _updateThrottleStatus(newThrottleStatus, now);
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Poll-Fehler sind transient (z. B. kurze Lastspitze); nächster Zyklus versucht es erneut.
    } finally {
      _polling = false;
    }
  }

  Map<String, String> _parseSections(String text) {
    final sections = <String, String>{};
    String? current;
    final buffer = StringBuffer();
    void flush() {
      if (current != null) sections[current] = buffer.toString();
      buffer.clear();
    }

    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('__') && trimmed.endsWith('__')) {
        flush();
        current = trimmed.substring(2, trimmed.length - 2);
      } else {
        buffer.writeln(line);
      }
    }
    flush();
    return sections;
  }

  // ---------- Lokale Tages-Historie (für den Aktivitätsvergleich) ----------

  Future<File> _historyFileFor(PiProfile profile) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/openpi_history');
    await dir.create(recursive: true);
    final safe = profile.id.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return File('${dir.path}/$safe.jsonl');
  }

  Future<void> _initHistoryFile() async {
    final profile = _activeProfile;
    if (profile == null) return;
    try {
      _historyFile = await _historyFileFor(profile);
    } catch (_) {}
  }

  Future<void> _appendHistorySample(Telemetry t, DateTime at) async {
    final file = _historyFile;
    if (file == null) return;
    try {
      final record = <String, dynamic>{
        't': at.millisecondsSinceEpoch,
        if (t.cpuLoad != null) 'cpu': t.cpuLoad,
        if (t.temperatureC != null) 'temp': t.temperatureC,
        if (t.memoryPercent != null) 'mem': t.memoryPercent,
        if (t.diskPercent != null) 'disk': t.diskPercent,
        if (t.networkDownMbps != null) 'net': t.networkDownMbps,
        if (t.powerW != null) 'pow': t.powerW,
      };
      await file.writeAsString(
        '${jsonEncode(record)}\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  /// Lädt alle lokal gespeicherten Messwerte, gruppiert nach Kalendertag
  /// (lokale Zeit) und Metrik. So lassen sich verschiedene Tage echt
  /// vergleichen.
  Future<Map<String, Map<MetricType, List<MetricSample>>>>
  loadStoredHistory() async {
    final result = <String, Map<MetricType, List<MetricSample>>>{};
    final profile = _activeProfile;
    if (profile == null) return result;
    try {
      final file = await _historyFileFor(profile);
      if (!await file.exists()) return result;
      final lines = await file.readAsLines();
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        try {
          final j = jsonDecode(line) as Map<String, dynamic>;
          final at = DateTime.fromMillisecondsSinceEpoch(
            (j['t'] as num).toInt(),
          );
          final day =
              '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
          final byMetric = result.putIfAbsent(
            day,
            () => {for (final m in MetricType.values) m: []},
          );
          void add(MetricType metric, String key) {
            final v = j[key];
            if (v is num) byMetric[metric]?.add(MetricSample(at, v.toDouble()));
          }

          add(MetricType.cpuLoad, 'cpu');
          add(MetricType.temperature, 'temp');
          add(MetricType.memory, 'mem');
          add(MetricType.disk, 'disk');
          add(MetricType.network, 'net');
          add(MetricType.power, 'pow');
        } catch (_) {}
      }
    } catch (_) {}
    return result;
  }

  /// Führt lokal gespeicherte Messwerte mit `sar`-Werten vom Pi zusammen.
  /// Lokale Werte (höhere Auflösung) haben Vorrang, wenn ein sar-Wert
  /// innerhalb von zwei Minuten um einen lokalen Messwert liegt.
  List<MetricSample> _mergePreferLocal(
    List<MetricSample> local,
    List<MetricSample> sar,
  ) {
    final sortedLocal = [...local]..sort((a, b) => a.time.compareTo(b.time));
    final result = [...sortedLocal];
    for (final sample in sar) {
      if (!_hasSampleNear(sortedLocal, sample.time)) {
        result.add(sample);
      }
    }
    result.sort((a, b) => a.time.compareTo(b.time));
    return result;
  }

  bool _hasSampleNear(List<MetricSample> sorted, DateTime time) {
    var lo = 0;
    var hi = sorted.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final diff =
          sorted[mid].time.millisecondsSinceEpoch - time.millisecondsSinceEpoch;
      if (diff.abs() < 120000) return true;
      if (diff < 0) {
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return false;
  }

  /// Lädt die Historie von VOR der Verbindung: lokal gespeicherte Werte
  /// früherer Sitzungen (letzte 8 Tage) plus sysstat-Daten der letzten
  /// 7 Tage direkt vom Pi (`sar`), falls dort vorhanden.
  Future<void> loadHistoricalMetrics() async {
    if (!isConnected) return;
    try {
      final localByDay = await loadStoredHistory();
      final sarByDay = await _loadSarHistory();
      final cutoff = DateTime.now().subtract(const Duration(days: 8));
      for (final metric in MetricType.values) {
        final local = <MetricSample>[];
        for (final byMetric in localByDay.values) {
          local.addAll(
            (byMetric[metric] ?? const <MetricSample>[]).where(
              (s) => s.time.isAfter(cutoff),
            ),
          );
        }
        final sar = <MetricSample>[];
        for (final byMetric in sarByDay.values) {
          sar.addAll(byMetric[metric] ?? const <MetricSample>[]);
        }
        historicalSamples[metric] = _mergePreferLocal(local, sar);
      }
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  /// Komplette Historie nach Tagen für den Tagesvergleich:
  /// lokale Datei plus `sar`-Daten vom Pi, zusammengeführt.
  Future<Map<String, Map<MetricType, List<MetricSample>>>>
  loadAllHistoryByDay() async {
    final result = await loadStoredHistory();
    final sarByDay = _sarByDayCache ?? await _loadSarHistory();
    _sarByDayCache = sarByDay;
    for (final entry in sarByDay.entries) {
      final dayMap = result.putIfAbsent(
        entry.key,
        () => {for (final m in MetricType.values) m: <MetricSample>[]},
      );
      for (final metric in MetricType.values) {
        final local = dayMap[metric] ?? const <MetricSample>[];
        final sar = entry.value[metric] ?? const <MetricSample>[];
        dayMap[metric] = _mergePreferLocal(local, sar);
      }
    }
    return result;
  }

  static const _sarScript = r'''
for offset in 0 1 2 3 4 5 6; do
  day=$(date -d "-$offset days" +%Y-%m-%d 2>/dev/null) || continue
  dd=$(date -d "-$offset days" +%d)
  f=/var/log/sysstat/sa$dd
  [ -f "$f" ] || continue
  echo "__DAY__ $day"
  echo "__CPU__"; sar -u -f "$f" 2>/dev/null
  echo "__MEM__"; sar -r -f "$f" 2>/dev/null
  echo "__NET__"; sar -n DEV -f "$f" 2>/dev/null
  echo "__DISK__"; sar -F -f "$f" 2>/dev/null
done
''';

  ({DateTime? time, int next}) _sarTimestamp(String day, List<String> tokens) {
    if (tokens.isEmpty) return (time: null, next: 0);
    final parts = day.split('-');
    final timeParts = tokens[0].split(':');
    if (parts.length != 3 || timeParts.length < 2) {
      return (time: null, next: 1);
    }
    var hour = int.tryParse(timeParts[0]) ?? 0;
    final minute = int.tryParse(timeParts[1]) ?? 0;
    final second = timeParts.length > 2 ? (int.tryParse(timeParts[2]) ?? 0) : 0;
    var next = 1;
    if (tokens.length > 1 && (tokens[1] == 'AM' || tokens[1] == 'PM')) {
      if (tokens[1] == 'PM' && hour < 12) hour += 12;
      if (tokens[1] == 'AM' && hour == 12) hour = 0;
      next = 2;
    }
    return (
      time: DateTime(
        int.tryParse(parts[0]) ?? 2026,
        int.tryParse(parts[1]) ?? 1,
        int.tryParse(parts[2]) ?? 1,
        hour,
        minute,
        second,
      ),
      next: next,
    );
  }

  Future<Map<String, Map<MetricType, List<MetricSample>>>>
  _loadSarHistory() async {
    final result = <String, Map<MetricType, List<MetricSample>>>{};
    if (!isConnected) return result;
    try {
      final runResult = await _runCaptured(
        _sarScript,
        timeout: const Duration(seconds: 60),
      );
      final text = utf8.decode(runResult.stdout);
      if (text.trim().isEmpty) return result;
      String? day;
      String section = '';
      final netTotals = <DateTime, double>{};

      void ensureDay(String d) {
        result.putIfAbsent(
          d,
          () => {for (final m in MetricType.values) m: <MetricSample>[]},
        );
      }

      void addSample(String d, MetricType metric, DateTime time, double value) {
        ensureDay(d);
        result[d]![metric]!.add(MetricSample(time, value));
      }

      for (final rawLine in text.split('\n')) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('__DAY__')) {
          day = line.substring(7).trim();
          section = '';
          continue;
        }
        if (line.startsWith('__') && line.endsWith('__')) {
          section = line.substring(2, line.length - 2);
          continue;
        }
        if (day == null) continue;
        final tokens = line.split(RegExp(r'\s+'));
        final stamp = _sarTimestamp(day, tokens);
        final time = stamp.time;
        if (time == null) continue;
        final rest = tokens.skip(stamp.next).toList();
        if (rest.isEmpty) continue;
        switch (section) {
          case 'CPU':
            if (rest.first != 'all') break;
            final nums = rest
                .skip(1)
                .map(double.tryParse)
                .whereType<double>()
                .toList();
            if (nums.isEmpty) break;
            final idle = nums.last;
            final iowait = nums.length >= 2 ? nums[nums.length - 2] : 0.0;
            final load = (100 - idle - iowait).clamp(0, 100).toDouble();
            addSample(day, MetricType.cpuLoad, time, load);
          case 'MEM':
            final nums = rest.map(double.tryParse).whereType<double>().toList();
            if (nums.length < 4) break;
            final pct = nums[3];
            final value = (pct >= 0 && pct <= 100)
                ? pct
                : (nums[0] + nums[1] + nums[2] > 0
                      ? nums[2] / (nums[0] + nums[1] + nums[2]) * 100
                      : 0.0);
            addSample(day, MetricType.memory, time, value);
          case 'NET':
            final iface = rest.first;
            if (iface == 'lo' || iface == 'IFACE') break;
            final nums = rest
                .skip(1)
                .map(double.tryParse)
                .whereType<double>()
                .toList();
            if (nums.length < 3) break;
            // rxkB/s (Spalte 3) in Mbit/s umrechnen und über alle Interfaces summieren.
            netTotals[time] =
                (netTotals[time] ?? 0) + nums[2] * 8 * 1024 / 1000000;
          case 'DISK':
            if (rest.first != '/') break;
            for (final token in rest.skip(1)) {
              if (token.endsWith('%')) {
                final value = double.tryParse(token.replaceAll('%', ''));
                if (value != null) {
                  addSample(day, MetricType.disk, time, value);
                }
                break;
              }
            }
        }
      }
      for (final entry in netTotals.entries) {
        final d =
            '${entry.key.year}-${entry.key.month.toString().padLeft(2, '0')}-${entry.key.day.toString().padLeft(2, '0')}';
        addSample(d, MetricType.network, entry.key, entry.value);
      }
      for (final byMetric in result.values) {
        for (final list in byMetric.values) {
          list.sort((a, b) => a.time.compareTo(b.time));
        }
      }
    } catch (_) {}
    return result;
  }

  /// Normiert eine Frequenzangabe (Hz, kHz oder MHz) nach GHz.
  /// Entscheidend gegen Anzeige-Fehler wie „1200.0 GHz“.
  static double? _toGhz(double? raw) {
    if (raw == null || raw <= 0) return null;
    if (raw >= 1e7) return raw / 1e9; // Hz
    if (raw >= 1e5) return raw / 1e6; // kHz (z. B. 1 200 000 = 1,2 GHz)
    if (raw >= 1e3) return raw / 1e3; // MHz
    return raw; // bereits GHz
  }

  void _updateThrottleStatus(ThrottleStatus next, DateTime now) {
    final previousFlags = throttleStatus.available ? throttleStatus.flags : 0;
    throttleStatus = next;
    if (!next.available) return;
    final newlyActive = (next.flags & 0xF) & ~(previousFlags & 0xF);
    if (newlyActive == 0) return;
    final reasons = next.currentReasons;
    final alert = AlertItem(
      id: '${now.millisecondsSinceEpoch}-throttle',
      title: 'Leistung gedrosselt',
      body: reasons.isEmpty
          ? 'Der Pi meldet eine Drosselung (vcgencmd 0x${next.flags.toRadixString(16)}).'
          : 'Grund: ${reasons.join(', ')}.',
      detail:
          '${now.day}.${now.month}.${now.year} · vcgencmd 0x${next.flags.toRadixString(16)}',
      time: now,
      icon: Icons.speed_outlined,
      severity: AlertSeverity.warning,
    );
    alerts.insert(0, alert);
    onAlertCreated?.call(alert);
  }

  /// Lädt relevante Ereignisse aus dem Systemjournal seit Systemstart –
  /// also auch solche, die vor der aktuellen App-Sitzung passiert sind:
  /// Drosselung, Unterspannung, Temperaturlimit und OOM-Killer.
  Future<void> loadSystemEvents() async {
    if (!isConnected) return;
    try {
      const pattern =
          'throttl|under-voltage|undervoltage|voltage|thermal|temperature|frequency capped|Out of memory|oom-killer|Killed process';
      final result = await _runCaptured(
        "journalctl -b -o short-iso --no-hostname --no-pager -g '$pattern' 2>/dev/null | tail -n 300",
        timeout: const Duration(seconds: 20),
      );
      final text = utf8.decode(result.stdout);
      final events = <SystemEvent>[];
      for (final line in text.split('\n')) {
        final event = _parseJournalLine(line);
        if (event != null) events.add(event);
      }
      systemEvents = events;
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  SystemEvent? _parseJournalLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    String? category;
    String? reason;
    if (lower.contains('out of memory') ||
        lower.contains('oom-killer') ||
        lower.contains('killed process')) {
      category = 'Speicher (OOM)';
      reason = 'Arbeitsspeicher erschöpft, Prozess wurde beendet';
    } else if (lower.contains('under-voltage') ||
        lower.contains('undervoltage') ||
        lower.contains('voltage droop')) {
      category = 'Drosselung';
      reason = 'Unterspannung';
    } else if (lower.contains('throttl') ||
        lower.contains('frequency capped')) {
      category = 'Drosselung';
      reason = 'Frequenz gedrosselt / begrenzt';
    } else if (lower.contains('thermal') ||
        lower.contains('temperature') ||
        lower.contains('over-temperature')) {
      category = 'Drosselung';
      reason = 'Temperaturlimit erreicht';
    } else if (lower.contains('voltage')) {
      category = 'Drosselung';
      reason = 'Spannungsproblem';
    } else {
      return null;
    }
    final space = trimmed.indexOf(' ');
    DateTime? time;
    var message = trimmed;
    if (space > 0) {
      var stamp = trimmed.substring(0, space);
      message = trimmed.substring(space + 1).trim();
      // journalctl liefert z. B. +0100 statt +01:00 – normalisieren.
      stamp = stamp.replaceFirstMapped(
        RegExp(r'([+-]\d{2})(\d{2})$'),
        (m) => '${m.group(1)}:${m.group(2)}',
      );
      time = DateTime.tryParse(stamp)?.toLocal();
    }
    return SystemEvent(
      time: time,
      category: category,
      reason: reason,
      message: message,
    );
  }

  void _checkThresholds(Telemetry t, DateTime now) {
    for (final metric in [
      MetricType.cpuLoad,
      MetricType.temperature,
      MetricType.memory,
      MetricType.disk,
    ]) {
      final v = t.valueFor(metric);
      if (v == null) continue;
      final isCritical = v >= metric.criticalThreshold;
      final isWarning = v >= metric.warningThreshold;
      if (!isCritical && !isWarning) continue;
      final severity = isCritical
          ? AlertSeverity.critical
          : AlertSeverity.warning;
      final key = '${metric.name}:${severity.name}';
      final last = _lastAlertAt[key];
      if (last != null && now.difference(last) < const Duration(minutes: 10)) {
        continue;
      }
      _lastAlertAt[key] = now;
      final valueLabel = metric == MetricType.temperature
          ? '${v.round()}°C'
          : '${v.round()}%';
      final alert = AlertItem(
        id: '${now.millisecondsSinceEpoch}-$key',
        title: isCritical
            ? 'Kritischer Wert: ${metric.title}'
            : 'Warnung: ${metric.title}',
        body:
            '${metric.title} bei $valueLabel '
            '(Schwelle ${isCritical ? metric.criticalThreshold : metric.warningThreshold}'
            '${metric == MetricType.temperature ? '°C' : '%'}).',
        detail: '$valueLabel · ${now.day}.${now.month}.${now.year}',
        time: now,
        icon: metric.icon,
        severity: severity,
      );
      alerts.insert(0, alert);
      onAlertCreated?.call(alert);
    }
  }

  void markAlertRead(String id) {
    for (final a in alerts) {
      if (a.id == id) a.read = true;
    }
    notifyListeners();
  }

  void markAllAlertsRead() {
    for (final a in alerts) {
      a.read = true;
    }
    notifyListeners();
  }

  // ---------- Systemdienste (systemctl) ----------

  static const _serviceCandidates = <String, (String, String, IconData)>{
    'ssh': ('SSH', 'SSH-Server', Icons.terminal),
    'docker': ('Docker', 'Docker Engine', Icons.directions_boat_outlined),
    'containerd': (
      'containerd',
      'Container-Laufzeit (CNCF)',
      Icons.apps_outlined,
    ),
    'smbd': ('Samba', 'Dateifreigabe (SMB)', Icons.folder_shared_outlined),
    'nmbd': ('nmbd', 'NetBIOS Namensdienst', Icons.folder_outlined),
    'avahi-daemon': ('Avahi', 'mDNS / Bonjour', Icons.wifi_tethering_outlined),
    'bluetooth': ('Bluetooth', 'Bluetooth-Dienst', Icons.bluetooth_outlined),
    'cron': ('Cron', 'Zeitgesteuerte Aufgaben', Icons.schedule_outlined),
  };

  Future<void> refreshServices() async {
    if (!isConnected) return;
    try {
      final units = <String>[];
      for (final key in _serviceCandidates.keys) {
        units.add(key == 'ssh' ? 'ssh:sshd' : key);
      }
      final script = units
          .map((u) {
            final parts = u.split(':');
            final display = parts.first;
            final check = parts.length > 1
                ? '(systemctl cat ${parts[0]} >/dev/null 2>&1 && echo ${parts[0]} || echo ${parts[1]})'
                : 'echo $u';
            return 'unit=\$($check); '
                'if systemctl cat \$unit >/dev/null 2>&1; then '
                'echo "$display|\$unit|\$(systemctl is-active \$unit 2>/dev/null)"; fi';
          })
          .join('\n');
      final output = await _runText(script);
      final loaded = <ServiceItem>[];
      for (final line in output.split('\n')) {
        final parts = line.trim().split('|');
        if (parts.length < 3) continue;
        final info = _serviceCandidates[parts[0]];
        if (info == null) continue;
        loaded.add(
          ServiceItem(
            id: parts[1],
            name: info.$1,
            description: '${info.$2} · ${parts[1]}.service',
            icon: info.$3,
            accent: parts[2] == 'active'
                ? const Color(0xFF2E7D32)
                : const Color(0xFF8D6E63),
            active: parts[2] == 'active',
          ),
        );
      }
      services = loaded;
      servicesLoaded = true;
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<void> setServiceActive(ServiceItem item, bool active) async {
    if (!RegExp(r'^[A-Za-z0-9_.@-]+$').hasMatch(item.id)) {
      throw PiCommandException('Ungültiger Dienstname.');
    }
    final action = active ? 'start' : 'stop';
    final result = await _runPrivileged('systemctl $action ${item.id}');
    if (result.exitCode == 0) {
      item.active = active;
      if (!_disposed) notifyListeners();
    } else {
      final err = utf8.decode(result.stderr).trim();
      throw PiCommandException(
        err.isNotEmpty
            ? err
            : 'Dienst konnte nicht ${active ? 'gestartet' : 'gestoppt'} werden. '
                  'Möglicherweise fehlen sudo-Rechte.',
      );
    }
  }

  // ---------- Docker ----------

  bool _validDockerName(String name) =>
      RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(name);

  Future<void> refreshContainers() async {
    if (!isConnected) return;
    try {
      final check = await _runCaptured(
        'docker info >/dev/null 2>&1; echo docker-exit:\$?',
      );
      final checkText = utf8.decode(check.stdout);
      if (!checkText.contains('docker-exit:0')) {
        // Evtl. nur mit sudo erreichbar.
        final sudoCheck = await _runPrivileged('docker info >/dev/null');
        dockerAvailable = sudoCheck.exitCode == 0;
        if (!dockerAvailable!) {
          containers = [];
          containersLoaded = true;
          if (!_disposed) notifyListeners();
          return;
        }
      } else {
        dockerAvailable = true;
      }
      final output = await _runText(
        "docker ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}' 2>/dev/null",
      );
      containers = [];
      for (final line in output.split('\n')) {
        final parts = line.trim().split('|');
        if (parts.length < 4) continue;
        containers.add(
          DockerContainer(
            id: parts[0],
            name: parts[1].replaceFirst('/', ''),
            image: parts[2],
            status: parts[3],
            ports: parts.length > 4 ? parts[4] : '',
          ),
        );
      }
      containersLoaded = true;
      if (!_disposed) notifyListeners();
    } catch (_) {
      dockerAvailable = false;
      containersLoaded = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<DockerContainerDetail> inspectContainer(String name) async {
    if (!_validDockerName(name)) {
      throw PiCommandException('Ungültiger Containername.');
    }
    final raw = await _runText(
      'docker inspect ${_shellQuote(name)} 2>/dev/null',
    );
    final decoded = jsonDecode(raw) as List;
    final j = decoded.first as Map<String, dynamic>;
    final config = j['Config'] as Map<String, dynamic>? ?? {};
    final state = j['State'] as Map<String, dynamic>? ?? {};
    final netSettings = j['NetworkSettings'] as Map<String, dynamic>? ?? {};
    final networks = netSettings['Networks'] as Map<String, dynamic>? ?? {};
    String? ip;
    for (final net in networks.values) {
      final addr = (net as Map<String, dynamic>)['IPAddress'] as String?;
      if (addr != null && addr.isNotEmpty) {
        ip = addr;
        break;
      }
    }
    final portsMap = netSettings['Ports'] as Map<String, dynamic>? ?? {};
    final ports = <ContainerPortBinding>[];
    portsMap.forEach((key, bindings) {
      final split = key.split('/');
      final containerPort = int.tryParse(split.first) ?? 0;
      final protocol = split.length > 1 ? split[1] : 'tcp';
      if (bindings == null) {
        ports.add(
          ContainerPortBinding(
            containerPort: containerPort,
            protocol: protocol,
          ),
        );
      } else {
        for (final b in (bindings as List)) {
          final map = b as Map<String, dynamic>;
          ports.add(
            ContainerPortBinding(
              containerPort: containerPort,
              protocol: protocol,
              hostPort: int.tryParse('${map['HostPort'] ?? ''}'),
              hostIp: map['HostIp'] as String?,
            ),
          );
        }
      }
    });
    ports.sort((a, b) => a.containerPort.compareTo(b.containerPort));
    final rawName = (j['Name'] as String? ?? name).replaceFirst('/', '');
    return DockerContainerDetail(
      name: rawName,
      image: config['Image'] as String? ?? '',
      status: state['Status'] as String? ?? '',
      running: state['Running'] as bool? ?? false,
      ports: ports,
      ipAddress: ip,
      created: j['Created'] as String?,
      startedAt: state['StartedAt'] as String?,
    );
  }

  Future<String> containerLogs(String name, {int tail = 300}) async {
    if (!_validDockerName(name)) {
      throw PiCommandException('Ungültiger Containername.');
    }
    final result = await run('docker logs --tail $tail ${_shellQuote(name)}');
    return utf8.decode(result.stdout) + utf8.decode(result.stderr);
  }

  Future<void> containerAction(String name, String action) async {
    if (!_validDockerName(name)) {
      throw PiCommandException('Ungültiger Containername.');
    }
    if (!['start', 'stop', 'restart'].contains(action)) {
      throw PiCommandException('Unbekannte Aktion.');
    }
    final result = await _runCaptured('docker $action ${_shellQuote(name)}');
    if (result.exitCode != 0) {
      final sudo = await _runPrivileged('docker $action ${_shellQuote(name)}');
      if (sudo.exitCode != 0) {
        final err = (utf8.decode(sudo.stderr) + utf8.decode(result.stderr))
            .trim();
        throw PiCommandException(
          err.isNotEmpty ? err : 'Docker-Aktion fehlgeschlagen.',
        );
      }
    }
    await refreshContainers();
  }

  Future<void> deleteContainer(
    String name, {
    required String image,
    bool andImage = false,
  }) async {
    if (!_validDockerName(name)) {
      throw PiCommandException('Ungültiger Containername.');
    }
    var result = await _runCaptured('docker rm -f ${_shellQuote(name)}');
    if (result.exitCode != 0) {
      result = await _runPrivileged('docker rm -f ${_shellQuote(name)}');
    }
    if (result.exitCode != 0) {
      throw PiCommandException(
        utf8.decode(result.stderr).trim().isNotEmpty
            ? utf8.decode(result.stderr).trim()
            : 'Container konnte nicht gelöscht werden.',
      );
    }
    if (andImage && image.isNotEmpty) {
      final imgResult = await _runCaptured('docker rmi ${_shellQuote(image)}');
      if (imgResult.exitCode != 0) {
        final sudo = await _runPrivileged('docker rmi ${_shellQuote(image)}');
        if (sudo.exitCode != 0) {
          throw PiCommandException(
            'Container gelöscht, aber Image „$image“ konnte nicht entfernt werden '
            '(wird evtl. noch verwendet): ${utf8.decode(sudo.stderr).trim()}',
          );
        }
      }
    }
    await refreshContainers();
  }

  /// Öffnet den Web-UI eines Containers im Browser. Bei veröffentlichten
  /// Ports direkt über die Pi-IP, sonst über einen SSH-Tunnel zur
  /// Container-IP (wie in der Vorlage beschrieben).
  Future<Uri> openContainerInBrowser(DockerContainerDetail detail) async {
    final profile = _activeProfile;
    if (profile == null) throw PiConnectionException('Nicht verbunden.');
    final client = _client;
    if (client == null) throw PiConnectionException('Nicht verbunden.');

    ContainerPortBinding? pick(bool published) {
      final candidates = detail.ports
          .where((p) => p.protocol == 'tcp' && p.published == published)
          .toList();
      if (candidates.isEmpty) return null;
      candidates.sort((a, b) {
        int rank(ContainerPortBinding p) => p.containerPort == 80
            ? 0
            : p.containerPort == 443
            ? 1
            : 2;
        return rank(a).compareTo(rank(b));
      });
      return candidates.first;
    }

    final published = pick(true);
    Uri uri;
    if (published != null) {
      final host =
          published.hostIp != null &&
              published.hostIp!.isNotEmpty &&
              published.hostIp != '0.0.0.0'
          ? published.hostIp!
          : profile.host;
      final scheme = published.containerPort == 443 ? 'https' : 'http';
      uri = Uri(scheme: scheme, host: host, port: published.hostPort);
    } else {
      final exposed = pick(false);
      if (exposed == null) {
        throw PiCommandException(
          'Dieser Container veröffentlicht keinen TCP-Port. '
          'Es kann kein Browser-Ziel abgeleitet werden.',
        );
      }
      final targetHost = detail.ipAddress;
      if (targetHost == null || targetHost.isEmpty) {
        throw PiCommandException(
          'Keine Container-IP verfügbar. Läuft der Container?',
        );
      }
      final tunnelKey = '${detail.name}:${exposed.containerPort}';
      var tunnel = _tunnels[tunnelKey];
      if (tunnel == null || tunnel.isClosed) {
        tunnel = await client.forwardLocalPort(
          targetHost,
          exposed.containerPort,
          onConnectionError: (error, _) {
            _tunnels.remove(tunnelKey);
          },
        );
        _tunnels[tunnelKey] = tunnel;
      }
      final scheme = exposed.containerPort == 443 ? 'https' : 'http';
      uri = Uri(scheme: scheme, host: '127.0.0.1', port: tunnel.port);
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      throw PiCommandException('Browser konnte nicht geöffnet werden: $uri');
    }
    return uri;
  }

  // ---------- Dateien (SFTP) ----------

  Future<SftpClient> sftp() async {
    final client = _client;
    if (client == null) throw PiConnectionException('Nicht verbunden.');
    return _sftp ??= await client.sftp();
  }

  static String joinPath(String base, String name) {
    if (base.endsWith('/')) return '$base$name';
    return '$base/$name';
  }

  Future<String> resolvedHome() async {
    if (homeDirectory != null && homeDirectory!.startsWith('/')) {
      return homeDirectory!;
    }
    final out = await _runText('cd ~ && pwd');
    homeDirectory = out.trim().split('\n').first;
    return homeDirectory!;
  }

  Future<List<FsEntry>> listDirectory(String path) async {
    final client = await sftp();
    final items = await client.listdir(path);
    final entries = items
        .where((i) => i.filename != '.' && i.filename != '..')
        .map(
          (i) => FsEntry(
            name: i.filename,
            isFolder: i.attr.isDirectory,
            modified: i.attr.modifyTime != null
                ? DateTime.fromMillisecondsSinceEpoch(i.attr.modifyTime! * 1000)
                : null,
            sizeBytes: i.attr.isDirectory ? null : i.attr.size,
            isLink: i.attr.isSymbolicLink,
          ),
        )
        .toList();
    entries.sort((a, b) {
      if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  Future<void> createFolder(String path, String name) async {
    final client = await sftp();
    await client.mkdir(joinPath(path, name));
  }

  Future<void> createFile(String path, String name) async {
    final client = await sftp();
    final file = await client.open(
      joinPath(path, name),
      mode: SftpFileOpenMode.create | SftpFileOpenMode.write,
    );
    await file.close();
  }

  Future<void> renameEntry(String oldPath, String newPath) async {
    final client = await sftp();
    await client.rename(oldPath, newPath);
  }

  Future<void> deleteEntry(FsEntry entry, String dirPath) async {
    final client = await sftp();
    final full = joinPath(dirPath, entry.name);
    if (entry.isFolder) {
      await client.rmdir(full);
    } else {
      await client.remove(full);
    }
  }

  Future<String> readTextFile(String path, {int maxBytes = 256 * 1024}) async {
    final client = await sftp();
    final file = await client.open(path);
    try {
      final bytes = await file.readBytes(length: maxBytes);
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      await file.close();
    }
  }

  // ---------- Dienste: Neustart + Logs ----------

  Future<void> restartService(ServiceItem item) async {
    if (!RegExp(r'^[A-Za-z0-9_.@-]+$').hasMatch(item.id)) {
      throw PiCommandException('Ungültiger Dienstname.');
    }
    final result = await _runPrivileged('systemctl restart ${item.id}');
    if (result.exitCode != 0) {
      final err = utf8.decode(result.stderr).trim();
      throw PiCommandException(
        err.isNotEmpty
            ? err
            : 'Dienst konnte nicht neu gestartet werden. sudo-Rechte prüfen.',
      );
    }
    item.active = true;
    notifyListeners();
    unawaited(refreshServices());
  }

  Future<String> serviceLogs(String unit, {int lines = 300}) async {
    if (!RegExp(r'^[A-Za-z0-9_.@-]+$').hasMatch(unit)) {
      throw PiCommandException('Ungültiger Dienstname.');
    }
    final result = await run(
      'journalctl -u ${_shellQuote(unit)} --no-pager -n $lines 2>&1',
    );
    final text = utf8.decode(result.stdout) + utf8.decode(result.stderr);
    if (text.trim().isEmpty) {
      throw PiCommandException('Keine Logs für „$unit“ gefunden.');
    }
    return text;
  }

  // ---------- Dateien: Bearbeiten / Kopieren / Verschieben / Übertragung ----------

  Future<void> writeTextFile(String path, String content) async {
    final client = await sftp();
    final file = await client.open(
      path,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    try {
      await file.writeBytes(Uint8List.fromList(utf8.encode(content)));
    } finally {
      await file.close();
    }
  }

  /// Kopiert eine Datei/einen Ordner auf dem Pi (Ziel = vollständiger Pfad).
  Future<void> copyEntry(String sourcePath, String destinationPath) async {
    final result = await _runCaptured(
      'cp -a ${_shellQuote(sourcePath)} ${_shellQuote(destinationPath)}',
    );
    if (result.exitCode != 0) {
      throw PiCommandException(
        utf8.decode(result.stderr).trim().isNotEmpty
            ? utf8.decode(result.stderr).trim()
            : 'Kopieren fehlgeschlagen.',
      );
    }
  }

  Future<void> downloadToFile(String remotePath, File destination) async {
    final client = await sftp();
    final sink = destination.openWrite();
    try {
      await client.download(remotePath, sink, closeDestination: true);
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      rethrow;
    }
  }

  Stream<Uint8List> downloadStream(String remotePath) async* {
    final client = await sftp();
    final file = await client.open(remotePath);
    try {
      yield* file.read();
    } finally {
      await file.close();
    }
  }

  Future<void> uploadStream(String remotePath, Stream<Uint8List> data) async {
    final client = await sftp();
    final file = await client.open(
      remotePath,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    try {
      final writer = file.write(data);
      await writer.done;
    } finally {
      await file.close();
    }
  }

  Future<void> uploadFromFile(File source, String remotePath) async {
    final client = await sftp();
    final file = await client.open(
      remotePath,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.truncate |
          SftpFileOpenMode.write,
    );
    try {
      final writer = file.write(source.openRead().cast<Uint8List>());
      await writer.done;
    } finally {
      await file.close();
    }
  }

  // ---------- Kamera (CSI via rpicam-vid, USB via ffmpeg) ----------

  static const cameraPort = 8554;
  static const _cameraPidFile = '/tmp/openpi-camera.pid';
  static const _cameraLogFile = '/tmp/openpi-camera.log';

  SSHPortForward? _cameraTunnel;

  /// Startet den Stream-Prozess auf dem Pi (bindet nur auf Loopback) und
  /// baut einen SSH-Tunnel dorthin auf. Gibt den lokalen Tunnel-Port zurück.
  Future<int> startCameraStream() async {
    final profile = _activeProfile;
    final client = _client;
    if (profile == null || client == null) {
      throw PiConnectionException('Nicht verbunden.');
    }
    await stopCameraStream(killProcessOnly: true);
    final String command;
    if (profile.cameraSource == CameraSource.csi) {
      command =
          'nohup rpicam-vid -t 0 --codec mjpeg --width 1280 --height 720 '
          '--framerate 15 --listen -o tcp://127.0.0.1:$cameraPort '
          '>$_cameraLogFile 2>&1 < /dev/null & echo \$! > $_cameraPidFile';
    } else if (profile.cameraSource == CameraSource.usb) {
      final device = profile.cameraDevice.isEmpty
          ? '/dev/video0'
          : profile.cameraDevice;
      if (!RegExp(r'^/dev/video\d+$').hasMatch(device)) {
        throw PiCommandException('Ungültiges Kamera-Gerät: $device');
      }
      command =
          'nohup ffmpeg -f v4l2 -input_format mjpeg -video_size 1280x720 '
          '-i $device -c:v copy -f mpjpeg tcp://127.0.0.1:$cameraPort?listen=1 '
          '>$_cameraLogFile 2>&1 < /dev/null & echo \$! > $_cameraPidFile';
    } else {
      throw PiCommandException(
        'Keine Kameraquelle eingestellt. In den Einstellungen CSI-Modul '
        'oder USB-Webcam wählen.',
      );
    }
    final result = await _runCaptured(command);
    if (result.exitCode != 0) {
      throw PiCommandException(
        'Kamera konnte nicht gestartet werden: ${utf8.decode(result.stderr).trim()}',
      );
    }
    // Kurz warten, bis der Prozess lauscht.
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final probe = await _runCaptured(
        'ss -ltn 2>/dev/null | grep -q ":$cameraPort " && echo ok || echo no',
      );
      if (utf8.decode(probe.stdout).contains('ok')) break;
      if (i == 9) {
        final log = await _cameraLogTail();
        throw PiCommandException(
          'Kamera-Stream startet nicht.${log.isEmpty ? '' : '\n$log'}',
        );
      }
    }
    if (_cameraTunnel == null || _cameraTunnel!.isClosed) {
      _cameraTunnel = await client.forwardLocalPort(
        '127.0.0.1',
        cameraPort,
        onConnectionError: (e, _) {
          _cameraTunnel = null;
        },
      );
    }
    return _cameraTunnel!.port;
  }

  Future<String> _cameraLogTail() async {
    try {
      final result = await _runCaptured(
        'tail -n 8 $_cameraLogFile 2>/dev/null',
      );
      return stripAnsi(utf8.decode(result.stdout)).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> stopCameraStream({bool killProcessOnly = false}) async {
    try {
      await _runCaptured(
        'if [ -f $_cameraPidFile ]; then kill \$(cat $_cameraPidFile) 2>/dev/null; rm -f $_cameraPidFile; fi',
      );
    } catch (_) {}
    if (!killProcessOnly) {
      try {
        await _cameraTunnel?.close();
      } catch (_) {}
      _cameraTunnel = null;
    }
  }

  bool get cameraStreaming => _cameraTunnel != null && !_cameraTunnel!.isClosed;

  // ---------- Cron / geplante Aufgaben ----------

  Future<({List<CronJob> jobs, List<String> lines})> loadUserCron() async {
    final result = await _runCaptured('crontab -l 2>/dev/null; echo exit:\$?');
    final text = utf8.decode(result.stdout);
    final hasCron = text.contains('exit:0');
    final body = hasCron ? text.replaceFirst(RegExp(r'\nexit:0\s*$'), '') : '';
    final lines = body.isEmpty ? <String>[] : body.split('\n');
    // Führende/trailing leere Zeilen entfernen, Inhalte bleiben erhalten.
    while (lines.isNotEmpty && lines.first.isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return (jobs: _parseCronLines(lines, 'user'), lines: lines);
  }

  List<CronJob> _parseCronLines(
    List<String> lines,
    String source, {
    bool systemFormat = false,
  }) {
    final jobs = <CronJob>[];
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (line.isEmpty) continue;
      var active = true;
      if (line.startsWith('#')) {
        final uncommented = line.substring(1).trim();
        if (!_looksLikeCron(uncommented, systemFormat)) continue;
        active = false;
        line = uncommented;
      }
      if (!_looksLikeCron(line, systemFormat)) continue;
      final fields = line.split(RegExp(r'\s+'));
      final schedule = fields.take(5).join(' ');
      final command = systemFormat
          ? fields.skip(6).join(' ')
          : fields.skip(5).join(' ');
      jobs.add(
        CronJob(
          schedule: schedule,
          command: command,
          active: active,
          source: source,
          lineIndex: i,
        ),
      );
    }
    return jobs;
  }

  bool _looksLikeCron(String line, bool systemFormat) {
    final fields = line.split(RegExp(r'\s+'));
    final needed = systemFormat ? 7 : 6;
    if (fields.length < needed) return false;
    bool fieldOk(String f) =>
        RegExp(r'^[\d\*\/,-]+$').hasMatch(f) || f.startsWith('@');
    if (fields[0].startsWith('@')) return fields.length >= 2;
    return fieldOk(fields[0]) &&
        fieldOk(fields[1]) &&
        fieldOk(fields[2]) &&
        fieldOk(fields[3]) &&
        fieldOk(fields[4]);
  }

  Future<List<CronJob>> loadSystemCron() async {
    final result = await _runCaptured(
      'echo __CRONTAB__; cat /etc/crontab 2>/dev/null; '
      'for f in /etc/cron.d/*; do [ -f "\$f" ] && echo "__FILE__ \$f" && cat "\$f"; done 2>/dev/null; echo __END__',
    );
    final text = utf8.decode(result.stdout);
    final jobs = <CronJob>[];
    var indexBase = 0;
    for (final chunk in text.split('__FILE__')) {
      final trimmed = chunk.trim();
      if (trimmed.isEmpty) continue;
      final lines = trimmed.split('\n');
      // Erste Zeile ist der Dateiname bzw. das __CRONTAB__-Markerfragment.
      final contentLines = lines.skip(1).toList();
      final parsed = _parseCronLines(contentLines, 'system', systemFormat: true)
          .map(
            (j) => CronJob(
              schedule: j.schedule,
              command: j.command,
              active: j.active,
              source: 'system',
              lineIndex: indexBase + j.lineIndex,
            ),
          );
      jobs.addAll(parsed);
      indexBase += contentLines.length + 1;
    }
    return jobs;
  }

  /// Schreibt die komplette Benutzer-Crontab neu (Kommentare/Env bleiben
  /// durch die übergebene Zeilenliste erhalten).
  Future<void> saveUserCrontab(List<String> lines) async {
    final content = '${lines.join('\n')}\n';
    final result = await _runCaptured('crontab -', stdinText: content);
    if (result.exitCode != 0) {
      throw PiCommandException(
        utf8.decode(result.stderr).trim().isNotEmpty
            ? utf8.decode(result.stderr).trim()
            : 'Crontab konnte nicht gespeichert werden.',
      );
    }
  }

  Future<void> runCronCommandNow(String command) async {
    final result = await _runCaptured(
      command,
      timeout: const Duration(minutes: 2),
    );
    if (result.exitCode != 0) {
      throw PiCommandException(
        stripAnsi(utf8.decode(result.stderr) + utf8.decode(result.stdout))
            .trim(),
      );
    }
  }

  // ---------- Aktive Prozesse ----------

  Future<List<ProcessInfoItem>> loadProcesses({bool sortByMem = false}) async {
    final sortField = sortByMem ? '-%mem' : '-%cpu';
    final result = await _runCaptured(
      'ps -eo pid,ppid,user,%cpu,%mem,etime,comm --sort=$sortField --no-headers 2>/dev/null | head -n 120',
    );
    final text = utf8.decode(result.stdout);
    final processes = <ProcessInfoItem>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final fields = trimmed.split(RegExp(r'\s+'));
      if (fields.length < 7) continue;
      processes.add(
        ProcessInfoItem(
          pid: int.tryParse(fields[0]) ?? 0,
          ppid: int.tryParse(fields[1]) ?? 0,
          user: fields[2],
          cpuPercent: double.tryParse(fields[3]) ?? 0,
          memPercent: double.tryParse(fields[4]) ?? 0,
          elapsed: fields[5],
          command: fields.sublist(6).join(' '),
        ),
      );
    }
    return processes;
  }

  Future<void> killProcess(int pid, String signal) async {
    if (pid <= 0) throw PiCommandException('Ungültige PID.');
    if (!['TERM', 'KILL', 'INT'].contains(signal)) {
      throw PiCommandException('Ungültiges Signal.');
    }
    final result = await _runCaptured('kill -$signal $pid');
    if (result.exitCode == 0) return;
    final sudo = await _runPrivileged('kill -$signal $pid');
    if (sudo.exitCode != 0) {
      throw PiCommandException(
        utf8.decode(sudo.stderr).trim().isNotEmpty
            ? utf8.decode(sudo.stderr).trim()
            : 'Prozess konnte nicht beendet werden (fehlende Rechte?).',
      );
    }
  }

  // ---------- GPIO (pinctrl / raspi-gpio) ----------

  Future<void> refreshGpio() async {
    if (!isConnected) return;
    try {
      final result = await _runCaptured('pinctrl 2>/dev/null');
      final out = utf8.decode(result.stdout);
      if (result.exitCode == 0 && out.contains(':')) {
        var updated = 0;
        for (final line in out.split('\n')) {
          final match = RegExp(r'^\s*(\d+):\s+(ip|op)(?:\s+(\S+))?')
              .firstMatch(line);
          if (match == null) continue;
          final bcm = int.parse(match.group(1)!);
          final pin = pins.where((p) => p.bcm == bcm).firstOrNull;
          if (pin == null) continue;
          if (match.group(2) == 'ip') {
            pin.state = PinState.input;
          } else {
            pin.state = match.group(3) == 'dl' ? PinState.low : PinState.high;
          }
          updated++;
        }
        if (updated > 0) {
          if (!_disposed) notifyListeners();
          return;
        }
      }
      // Fallback: raspi-gpio
      final fallback = await _runCaptured('raspi-gpio get 2>/dev/null');
      final lines = utf8.decode(fallback.stdout).split('\n');
      for (final line in lines) {
        final match = RegExp(r'GPIOnum (\d+)').firstMatch(line);
        if (match == null) continue;
        final bcm = int.parse(match.group(1)!);
        final pin = pins.where((p) => p.bcm == bcm).firstOrNull;
        if (pin == null) continue;
        if (line.contains('INPUT')) {
          pin.state = PinState.input;
        } else if (line.contains('level=1')) {
          pin.state = PinState.high;
        } else if (line.contains('level=0')) {
          pin.state = PinState.low;
        }
      }
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<void> setPin(GpioPin pin, PinState state) async {
    final bcm = pin.bcm;
    if (bcm == null) throw PiCommandException('Kein GPIO-Pin.');
    final command = switch (state) {
      PinState.input => 'pinctrl set $bcm ip',
      PinState.high => 'pinctrl set $bcm op dh',
      PinState.low => 'pinctrl set $bcm op dl',
      PinState.unknown => throw PiCommandException('Ungültiger Zustand.'),
    };
    final result = await _runCaptured('$command 2>/dev/null');
    if (result.exitCode != 0) {
      throw PiCommandException(
        'Pin konnte nicht gesetzt werden. pinctrl nicht verfügbar oder keine Rechte: '
        '${utf8.decode(result.stderr).trim()}',
      );
    }
    pin.state = state;
    notifyListeners();
    unawaited(refreshGpio());
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    try {
      _client?.close();
    } catch (_) {}
    super.dispose();
  }
}

/// Entfernt ANSI-Steuerzeichen aus Terminal-/Log-Ausgaben.
String stripAnsi(String input) {
  return input
      .replaceAll(RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]'), '')
      .replaceAll(RegExp(r'\x1B\][^\x07]*(\x07|\x1B\\)'), '')
      .replaceAll('\x1B(B', '')
      .replaceAll('\r\n', '\n');
}
