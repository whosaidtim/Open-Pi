import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../network_scan.dart';
import '../pi_session.dart';
import '../secure_credentials.dart';
import '../widgets/formatting.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    required this.session,
    this.initialProfile,
    this.onOpenSettings,
  });

  final PiSession session;
  final PiProfile? initialProfile;
  final VoidCallback? onOpenSettings;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _username;
  final _password = TextEditingController();
  final _pem = TextEditingController();
  final _passphrase = TextEditingController();
  final _passwordFocus = FocusNode();

  AuthType _auth = AuthType.password;
  bool _obscure = true;
  bool _rememberCredentials = false;
  String? _loadedSecretProfileId;
  final SecureCredentialStore _credentials = SecureCredentialStore();
  final Map<String, Future<bool>> _secretExistsCache = {};
  bool _connecting = false;
  bool _scanning = false;
  String? _scanStatus;
  double? _scanProgress;
  bool _cancelScan = false;
  List<DiscoveredHost> _found = [];

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _host = TextEditingController(text: p?.host ?? '');
    _port = TextEditingController(text: '${p?.port ?? 22}');
    _username = TextEditingController(text: p?.username ?? 'pi');
    // Bewusst kein automatischer Fokus: Die Tastatur soll beim Öffnen
    // des Login-Screens nicht von allein aufgehen.
    if (p != null) {
      unawaited(_loadStoredSecret(p));
    }
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _username.dispose();
    _password.dispose();
    _pem.dispose();
    _passphrase.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<({bool trust, bool remember})> _promptHostKey(
    String type,
    String fingerprint,
  ) async {
    var remember = true;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          icon: const Icon(Icons.fingerprint),
          title: const Text('Host-Key prüfen'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Der SSH-Server ${_host.text.trim()} präsentiert einen '
                  'Host-Key dieses Typs:',
                ),
                const SizedBox(height: 8),
                Chip(label: Text(type)),
                const SizedBox(height: 12),
                const Text(
                  'SHA256-Fingerprint:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                SelectableText(
                  fingerprint,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
                const SizedBox(height: 16),
                CheckboxListTile(
                  value: remember,
                  onChanged: (v) => setDialogState(() => remember = v ?? true),
                  title: const Text('Dieser Identität vertrauen und speichern'),
                  subtitle: const Text(
                    'Wird beim nächsten Verbinden automatisch geprüft.',
                  ),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Vertrauen'),
            ),
          ],
        ),
      ),
    );
    return (trust: result ?? false, remember: remember);
  }

  Future<bool> _secretExists(String profileId) {
    return _secretExistsCache.putIfAbsent(
      profileId,
      () => _credentials.exists(profileId),
    );
  }

  Future<void> _loadStoredSecret(PiProfile profile) async {
    final secret = await _credentials.load(profile.id);
    if (!mounted || secret == null) return;
    setState(() {
      _loadedSecretProfileId = profile.id;
      _rememberCredentials = true;
      if (secret.type == AuthType.password) {
        _auth = AuthType.password;
        _password.text = secret.password ?? '';
      } else {
        _auth = AuthType.privateKey;
        _pem.text = secret.privateKeyPem ?? '';
        _passphrase.text = secret.keyPassphrase ?? '';
      }
    });
  }

  Future<void> _doConnect(
    PiProfile profile,
    PiSecret secret, {
    required bool remember,
  }) async {
    FocusScope.of(context).unfocus();
    setState(() => _connecting = true);
    try {
      await session.connect(
        profile: profile,
        secret: secret,
        onUnknownHostKey: _promptHostKey,
      );
      // Zugangsdaten nur nach erfolgreicher Verbindung speichern –
      // oder vorhandene löschen, wenn der Nutzer nicht gespeichert haben möchte.
      if (remember) {
        await _credentials.save(profile.id, secret);
      } else {
        await _credentials.delete(profile.id);
      }
      _secretExistsCache.remove(profile.id);
      if (!mounted) return;
      // Beim Gerätewechsel (Route über der Hauptansicht) zurück zur App.
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        showError(context, session.lastError ?? e.toString());
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _connect() async {
    if (!_formKey.currentState!.validate()) return;
    final host = _host.text.trim();
    final port = int.parse(_port.text.trim());
    final username = _username.text.trim();
    final profile = PiProfile(
      id: '$username@$host:$port',
      host: host,
      port: port,
      username: username,
    );
    final secret = _auth == AuthType.password
        ? PiSecret.password(_password.text)
        : PiSecret.privateKey(
            _pem.text,
            keyPassphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
          );
    await _doConnect(profile, secret, remember: _rememberCredentials);
  }

  Future<void> _connectWithStored(PiProfile profile) async {
    final secret = await _credentials.load(profile.id);
    if (secret == null) {
      _applyProfile(profile);
      return;
    }
    setState(() {
      _host.text = profile.host;
      _port.text = '${profile.port}';
      _username.text = profile.username;
    });
    await _doConnect(profile, secret, remember: true);
  }

  Future<void> _startScan() async {
    setState(() {
      _scanning = true;
      _cancelScan = false;
      _found = [];
      _scanStatus = 'Suche läuft…';
      _scanProgress = null;
    });
    try {
      final seedHosts = <String>[
        for (final profile in session.profiles) profile.host,
        if (_host.text.trim().isNotEmpty) _host.text.trim(),
      ];
      final results = await scanNetwork(
        port: int.tryParse(_port.text.trim()) ?? 22,
        seedHosts: seedHosts,
        isCancelled: () => _cancelScan,
        onFound: (host) {
          if (!mounted) return;
          setState(() {
            if (!_found.contains(host)) _found.add(host);
          });
        },
        onProgress: (status, scanned, total) {
          if (!mounted) return;
          setState(() {
            _scanStatus = total > 0 ? '$status ($scanned/$total)' : status;
            _scanProgress = total > 0 ? scanned / total : null;
          });
        },
      );
      if (mounted) {
        setState(() => _found = results);
        if (results.isEmpty && !_cancelScan) {
          showSuccess(
            context,
            'Keine SSH-Server gefunden. Manuelle Eingabe versuchen oder Scan wiederholen.',
          );
        }
      }
    } catch (e) {
      if (mounted) showError(context, 'Netzwerkscan fehlgeschlagen: $e');
    } finally {
      if (mounted) {
        setState(() {
          _scanning = false;
          _scanStatus = null;
          _scanProgress = null;
        });
      }
    }
  }

  void _applyDiscovered(DiscoveredHost host) {
    setState(() {
      _host.value = TextEditingValue(
        text: host.host,
        selection: TextSelection.fromPosition(
          TextPosition(offset: host.host.length),
        ),
      );
      _port.value = TextEditingValue(
        text: '${host.port}',
        selection: TextSelection.fromPosition(
          TextPosition(offset: '${host.port}'.length),
        ),
      );
      _username.value = TextEditingValue(
        text: _username.text.isEmpty ? 'pi' : _username.text,
        selection: TextSelection.fromPosition(
          TextPosition(offset: _username.text.length),
        ),
      );
    });
    _passwordFocus.requestFocus();
    final username = _username.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? host.port;
    unawaited(
      _loadStoredSecret(
        PiProfile(
          id: '$username@${host.host}:$port',
          host: host.host,
          port: port,
          username: username,
        ),
      ),
    );
    showSuccess(context, 'Host übernommen: ${host.host}. Jetzt anmelden.');
  }

  void _applyProfile(PiProfile profile) {
    setState(() {
      _host.text = profile.host;
      _port.text = '${profile.port}';
      _username.text = profile.username;
      _auth = AuthType.password;
      _loadedSecretProfileId = null;
    });
    unawaited(_loadStoredSecret(profile));
    _passwordFocus.requestFocus();
  }

  /// Trefferzeile (zwei Zeilen, mittig zum Icon): „IP:Port“ als Titel,
  /// darunter die aus dem Scan bekannten Geräteinformationen
  /// (gespeichertes Pi-Modell, Hostname, SSH-Software).
  ///
  /// Ohne SSH-Anmeldung sind nur Banner, Hostname und offener Port
  /// erkennbar – das Pi-Modell (z. B. „Raspberry Pi 4 Model B“) liefert
  /// der Pi erst nach dem Login über /proc/device-tree/model; es wird
  /// dann im Profil gespeichert und hier angezeigt.
  Widget _foundTile(
    BuildContext context,
    DiscoveredHost host,
    ColorScheme scheme,
  ) {
    final matches = session.profiles
        .where((p) => p.host == host.host && p.port == host.port)
        .toList();
    final profile = matches.isEmpty ? null : matches.first;
    String? nonEmpty(String? value) {
      final trimmed = value?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    }

    final model = nonEmpty(profile?.model);
    final hostname = nonEmpty(host.hostname) ?? nonEmpty(profile?.name);
    final software = nonEmpty(host.softwareLabel);

    // Nur zwei Zeilen: „IP:Port“ und eine Infozeile – die Fundquelle
    // (Netzwerk-Scan/mDNS) ist für die Anzeige nicht interessant.
    final info =
        model ??
        (hostname != null && software != null
            ? '$hostname · $software'
            : hostname ?? software ?? 'SSH-Server');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(Icons.router_outlined, color: scheme.onPrimaryContainer),
      ),
      title: Text(
        host.endpoint,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        info,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _applyDiscovered(host),
    );
  }

  /// Kleines Info-Icon, das Erklärtexte in einem Dialog öffnet – hält den
  /// Screen selbst frei von langen Hinweistexten.
  Widget _infoButton(
    BuildContext context, {
    required String title,
    required String body,
    String tooltip = 'Info',
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      color: scheme.onSurfaceVariant,
      icon: const Icon(Icons.info_outline),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.info_outline),
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Verstanden'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        titleSpacing: 0,
        leadingWidth: 56,
        // App-Icon klein inline neben dem Schriftzug „Open Pi“.
        leading: Center(
          child: Padding(
            padding: const EdgeInsets.only(left: 14),
            child: Image.asset(
              'assets/logo.png',
              width: 28,
              height: 28,
              filterQuality: FilterQuality.medium,
              semanticLabel: 'Open Pi Logo',
            ),
          ),
        ),
        title: const Text('Open Pi'),
        actions: [
          if (widget.onOpenSettings != null)
            IconButton(
              tooltip: 'Einstellungen',
              icon: const Icon(Icons.settings_outlined),
              onPressed: widget.onOpenSettings,
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final connecting =
              _connecting || session.status == PiConnectionStatus.connecting;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  const SizedBox(height: 4),
                  Text(
                    'Mit deinem Raspberry Pi verbinden',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Direkt per SSH – ohne Zusatzsoftware auf dem Pi.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),

                  // -------- Netzwerkscan --------
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.radar_outlined, color: scheme.primary),
                              const SizedBox(width: 12),
                              Text(
                                'Netzwerk',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              _infoButton(
                                context,
                                tooltip: 'Wie funktioniert die Suche?',
                                title: 'Netzwerksuche',
                                body:
                                    'Open Pi sucht im lokalen Netz per mDNS '
                                    '(Bonjour/Avahi), über bekannte '
                                    '„.local“-Namen und per SSH-Port-Scan '
                                    'der eigenen Subnetze. Gespeicherte '
                                    'Geräte werden zuerst geprüft.\n\n'
                                    'Tippe einen Treffer an, um ihn zu '
                                    'übernehmen. Ohne Anmeldung sind nur '
                                    'SSH-Banner, Hostname und offener Port '
                                    'erkennbar – das Pi-Modell erscheint '
                                    'nach dem ersten Login.',
                              ),
                              const Spacer(),
                              if (_scanning)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _cancelScan = true),
                                  child: const Text('Abbrechen'),
                                )
                              else
                                FilledButton.icon(
                                  onPressed: _startScan,
                                  icon: const Icon(Icons.search),
                                  label: const Text('Suchen'),
                                ),
                            ],
                          ),
                          if (_scanning) ...[
                            const SizedBox(height: 16),
                            LinearProgressIndicator(value: _scanProgress),
                            const SizedBox(height: 8),
                            Text(
                              _scanStatus ?? 'Suche läuft… offene SSH-Ports werden sofort angezeigt.',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ],
                          if (_found.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            const Divider(height: 1),
                            for (final host in _found)
                              _foundTile(context, host, scheme),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // -------- Manuelle Verbindung --------
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.cable_outlined,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  'Manuell verbinden',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                ),
                                _infoButton(
                                  context,
                                  tooltip: 'Hinweise zu SSH und Zugangsdaten',
                                  title: 'Manuell verbinden',
                                  body:
                                      'Auf Raspberry Pi OS ist SSH über '
                                      '„sudo systemctl enable --now ssh“ '
                                      'oder raspi-config erreichbar.\n\n'
                                      'Zugangsdaten werden nur gespeichert, '
                                      'wenn die Checkbox aktiviert ist – und '
                                      'erst nach erfolgreicher Verbindung. '
                                      'Sie liegen verschlüsselt im '
                                      'Gerätespeicher (Android-Keystore bzw. '
                                      'Windows-DPAPI).',
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _host,
                              decoration: const InputDecoration(
                                labelText: 'Host / IP-Adresse',
                                hintText: '192.168.1.42 oder raspberrypi.local',
                                prefixIcon: Icon(Icons.dns_outlined),
                              ),
                              keyboardType: TextInputType.url,
                              textInputAction: TextInputAction.next,
                              validator: (v) {
                                final value = v?.trim() ?? '';
                                if (value.isEmpty) {
                                  return 'Bitte Host oder IP eingeben.';
                                }
                                if (value.contains(' ')) {
                                  return 'Ungültiger Host.';
                                }
                                return null;
                              },
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _username,
                                    decoration: const InputDecoration(
                                      labelText: 'Benutzername',
                                      prefixIcon: Icon(Icons.person_outline),
                                    ),
                                    textInputAction: TextInputAction.next,
                                    validator: (v) =>
                                        (v == null || v.trim().isEmpty)
                                        ? 'Benutzername fehlt.'
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    controller: _port,
                                    decoration: const InputDecoration(
                                      labelText: 'Port',
                                      prefixIcon: Icon(Icons.settings_ethernet),
                                    ),
                                    keyboardType: TextInputType.number,
                                    validator: (v) {
                                      final p = int.tryParse(v ?? '');
                                      if (p == null || p < 1 || p > 65535) {
                                        return 'Port ungültig.';
                                      }
                                      return null;
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            SegmentedButton<AuthType>(
                              segments: const [
                                ButtonSegment(
                                  value: AuthType.password,
                                  icon: Icon(Icons.password_outlined),
                                  label: Text('Passwort'),
                                ),
                                ButtonSegment(
                                  value: AuthType.privateKey,
                                  icon: Icon(Icons.key_outlined),
                                  label: Text('Privater Schlüssel'),
                                ),
                              ],
                              selected: {_auth},
                              onSelectionChanged: (s) =>
                                  setState(() => _auth = s.first),
                            ),
                            const SizedBox(height: 16),
                            if (_auth == AuthType.password)
                              TextFormField(
                                controller: _password,
                                focusNode: _passwordFocus,
                                obscureText: _obscure,
                                decoration: InputDecoration(
                                  labelText: 'Passwort',
                                  hintText: 'SSH-Passwort des Pi-Benutzers',
                                  prefixIcon: const Icon(Icons.lock_outline),
                                  suffixIcon: IconButton(
                                    tooltip: _obscure
                                        ? 'Passwort anzeigen'
                                        : 'Passwort verbergen',
                                    icon: Icon(
                                      _obscure
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                    onPressed: () =>
                                        setState(() => _obscure = !_obscure),
                                  ),
                                ),
                                onFieldSubmitted: (_) => _connect(),
                                validator: (v) => (v == null || v.isEmpty)
                                    ? 'Passwort eingeben.'
                                    : null,
                              )
                            else ...[
                              TextFormField(
                                controller: _pem,
                                decoration: const InputDecoration(
                                  labelText: 'Privater Schlüssel (PEM)',
                                  hintText:
                                      '-----BEGIN OPENSSH PRIVATE KEY----- …',
                                  prefixIcon: Icon(Icons.key_outlined),
                                  alignLabelWithHint: true,
                                ),
                                minLines: 5,
                                maxLines: 8,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                ),
                                validator: (v) =>
                                    (v == null || v.trim().isEmpty)
                                    ? 'Privaten Schlüssel einfügen.'
                                    : null,
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                controller: _passphrase,
                                obscureText: true,
                                decoration: const InputDecoration(
                                  labelText: 'Passphrase (optional)',
                                  prefixIcon: Icon(Icons.lock_outline),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            CheckboxListTile(
                              value: _rememberCredentials,
                              onChanged: connecting
                                  ? null
                                  : (v) => setState(
                                      () => _rememberCredentials = v ?? false,
                                    ),
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Zugangsdaten speichern',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              subtitle: const Text(
                                'Verschlüsselt auf diesem Gerät',
                              ),
                              secondary: _infoButton(
                                context,
                                tooltip: 'Was wird gespeichert?',
                                title: 'Zugangsdaten speichern',
                                body:
                                    'Passwort bzw. privater Schlüssel werden '
                                    'ausschließlich auf diesem Gerät und nur '
                                    'nach erfolgreicher Verbindung '
                                    'verschlüsselt abgelegt (Android-Keystore '
                                    'bzw. Windows-DPAPI).\n\n'
                                    'Ohne Häkchen werden vorhandene '
                                    'gespeicherte Daten gelöscht. Löschen '
                                    'kannst du sie auch jederzeit in den '
                                    'Einstellungen.',
                              ),
                            ),
                            if (_loadedSecretProfileId != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.check_circle_outline,
                                      size: 17,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Gespeicherte Zugangsdaten für dieses Gerät wurden geladen.',
                                        style: TextStyle(
                                          color: scheme.onSurfaceVariant,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: connecting ? null : _connect,
                              icon: connecting
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                      ),
                                    )
                                  : const Icon(Icons.login_outlined),
                              label: Text(
                                connecting ? 'Verbinde…' : 'Verbinden',
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(52),
                              ),
                            ),
                            if (session.lastError != null) ...[
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: scheme.errorContainer,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.error_outline,
                                      color: scheme.onErrorContainer,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        session.lastError!,
                                        style: TextStyle(
                                          color: scheme.onErrorContainer,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),

                  // -------- Gespeicherte Geräte --------
                  if (session.profiles.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(
                      'Gespeicherte Geräte',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Card(
                      child: Column(
                        children: [
                          for (var i = 0; i < session.profiles.length; i++) ...[
                            if (i > 0)
                              const Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                              ),
                            ListTile(
                              leading: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: scheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.developer_board_outlined,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ),
                              title: Text(
                                session.profiles[i].displayName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(session.profiles[i].subtitle),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FutureBuilder<bool>(
                                    future: _secretExists(
                                      session.profiles[i].id,
                                    ),
                                    builder: (context, snap) {
                                      if (snap.data != true) {
                                        return const SizedBox.shrink();
                                      }
                                      return IconButton(
                                        tooltip: 'Direkt mit gespeicherten Zugangsdaten verbinden',
                                        icon: const Icon(Icons.login_outlined),
                                        onPressed: connecting
                                            ? null
                                            : () => _connectWithStored(
                                                session.profiles[i],
                                              ),
                                      );
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Gerät entfernen',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      _secretExistsCache.remove(
                                        session.profiles[i].id,
                                      );
                                      await _credentials.delete(
                                        session.profiles[i].id,
                                      );
                                      session.deleteProfile(
                                        session.profiles[i].id,
                                      );
                                    },
                                  ),
                                ],
                              ),
                              onTap: () => _applyProfile(session.profiles[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
