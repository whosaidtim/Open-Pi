import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../secure_credentials.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.session,
    required this.themeMode,
    required this.seedColor,
    required this.onThemeModeChanged,
    required this.onSeedChanged,
  });

  final PiSession session;
  final ThemeMode themeMode;
  final Color seedColor;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<Color> onSeedChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late CameraSource _cameraSource;
  late final TextEditingController _cameraDevice;

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    final profile = session.activeProfile;
    _cameraSource = profile?.cameraSource ?? CameraSource.none;
    _cameraDevice = TextEditingController(
      text: profile?.cameraDevice ?? '/dev/video0',
    );
  }

  @override
  void dispose() {
    _cameraDevice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final currentProfile = session.activeProfile;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  _sectionTitle(context, 'Darstellung'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Design',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Material You passt sich an dein System an oder '
                            'bleibt fest auf Hell/Dunkel.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 14),
                          SegmentedButton<ThemeMode>(
                            segments: const [
                              ButtonSegment(
                                value: ThemeMode.system,
                                icon: Icon(Icons.brightness_auto_outlined),
                                label: Text('System'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.light,
                                icon: Icon(Icons.light_mode_outlined),
                                label: Text('Hell'),
                              ),
                              ButtonSegment(
                                value: ThemeMode.dark,
                                icon: Icon(Icons.dark_mode_outlined),
                                label: Text('Dunkel'),
                              ),
                            ],
                            selected: {widget.themeMode},
                            onSelectionChanged: (s) =>
                                widget.onThemeModeChanged(s.first),
                          ),
                          const SizedBox(height: 22),
                          const Text(
                            'Akzentfarbe (Material You Seed)',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Alle tonalen Farben der Oberfläche werden aus '
                            'diesem Startwert abgeleitet.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              for (final seed in seedColorChoices)
                                InkWell(
                                  borderRadius: BorderRadius.circular(99),
                                  onTap: () => widget.onSeedChanged(seed),
                                  child: Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: seed,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: widget.seedColor == seed
                                            ? scheme.onSurface
                                            : Colors.transparent,
                                        width: 3,
                                      ),
                                    ),
                                    child: widget.seedColor == seed
                                        ? const Icon(
                                            Icons.check,
                                            color: Colors.white,
                                          )
                                        : null,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _sectionTitle(context, 'Verbindung'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: currentProfile == null
                          ? Text(
                              'Aktuell ist kein Pi verbunden. Verbinde dich '
                              'über den Startbildschirm (Netzwerkscan oder '
                              'manuelle SSH-Eingabe).',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: scheme.primaryContainer,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Icon(
                                      Icons.developer_board_outlined,
                                      color: scheme.onPrimaryContainer,
                                    ),
                                  ),
                                  title: Text(
                                    currentProfile.displayName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(currentProfile.subtitle),
                                ),
                                const SizedBox(height: 14),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text(
                                          'Verbindung trennen?',
                                        ),
                                        content: Text(
                                          'Die SSH-Verbindung zu ${currentProfile.displayName} '
                                          'wird beendet. Ein laufender Kamera-Stream '
                                          'auf dem Pi wird gestoppt.',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.of(context)
                                                    .pop(false),
                                            child: const Text('Abbrechen'),
                                          ),
                                          FilledButton(
                                            onPressed: () =>
                                                Navigator.of(context).pop(true),
                                            child: const Text('Trennen'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok == true && context.mounted) {
                                      Navigator.of(context).pop();
                                      await session.disconnect();
                                    }
                                  },
                                  icon: const Icon(Icons.link_off),
                                  label: const Text('Verbindung trennen'),
                                ),
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(
                                      context,
                                    );
                                    await SecureCredentialStore().delete(
                                      currentProfile.id,
                                    );
                                    messenger.showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Gespeicherte Zugangsdaten für dieses Gerät wurden gelöscht.',
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.key_off_outlined),
                                  label: const Text(
                                    'Gespeicherte Zugangsdaten löschen',
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  if (currentProfile != null) ...[
                    const SizedBox(height: 20),
                    _sectionTitle(context, 'Kamera'),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Kameraquelle',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'CSI-Kameramodul: „rpicam-vid“ auf dem Pi. '
                              'USB-Webcam: „ffmpeg“ über V4L2. Der Stream '
                              'läuft nur auf dem Pi und erreicht die App '
                              'über einen SSH-Tunnel.',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                            const SizedBox(height: 14),
                            SegmentedButton<CameraSource>(
                              segments: [
                                for (final s in CameraSource.values)
                                  ButtonSegment(
                                    value: s,
                                    icon: Icon(switch (s) {
                                      CameraSource.none => Icons.block_outlined,
                                      CameraSource.csi =>
                                        Icons.photo_camera_outlined,
                                      CameraSource.usb =>
                                        Icons.videocam_outlined,
                                    }),
                                    label: Text(switch (s) {
                                      CameraSource.none => 'Keine',
                                      CameraSource.csi => 'CSI',
                                      CameraSource.usb => 'USB',
                                    }),
                                  ),
                              ],
                              selected: {_cameraSource},
                              onSelectionChanged: (s) =>
                                  setState(() => _cameraSource = s.first),
                            ),
                            if (_cameraSource == CameraSource.usb) ...[
                              const SizedBox(height: 14),
                              TextField(
                                controller: _cameraDevice,
                                decoration: const InputDecoration(
                                  labelText: 'USB-Gerät',
                                  hintText: '/dev/video0',
                                  prefixIcon: Icon(Icons.videocam_outlined),
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: () async {
                                if (_cameraSource !=
                                    currentProfile.cameraSource) {
                                  await session.stopCameraStream();
                                }
                                session.updateActiveProfile(
                                  cameraSource: _cameraSource,
                                  cameraDevice: _cameraDevice.text.trim(),
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Kamera-Einstellung gespeichert.',
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('Kamera-Einstellung speichern'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _sectionTitle(context, 'Über Open Pi'),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        'Open Pi verbindet sich ausschließlich per SSH mit '
                        'deinem Raspberry Pi und liest dort echte Systemdaten '
                        '(Telemetrie, systemd, Docker, Cron, Prozesse, GPIO, '
                        'Dateien per SFTP). Passwörter und private Schlüssel '
                        'werden nicht gespeichert; nur Verbindungsprofile '
                        'und vertraute Host-Key-Fingerprint werden lokal '
                        'auf diesem Gerät abgelegt. Zugangsdaten werden nur gespeichert, wenn du die Checkbox im Login-Screen aktivierst – verschlüsselt im Gerätespeicher. Benachrichtigungen bei '
                        'Grenzwertüberschreitung werden lokal auf dem Gerät '
                        'erzeugt, solange die App verbunden ist.',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleMedium
            ?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }
}
