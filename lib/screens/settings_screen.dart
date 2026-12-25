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

  void _showInfo(BuildContext context, String title, String body) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.info_outline),
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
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
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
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
                          const SizedBox(height: 18),
                          Text(
                            'Akzentfarbe',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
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
                              'Kein Pi verbunden.',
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
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text(
                                          'Verbindung trennen?',
                                        ),
                                        content: Text(
                                          'Verbindung zu ${currentProfile.displayName} '
                                          'trennen? Ein laufender Stream wird gestoppt.',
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
                                const SizedBox(height: 4),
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
                                          'Gespeicherte Zugangsdaten gelöscht.',
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.key_off_outlined),
                                  label: const Text('Zugangsdaten löschen'),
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
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Kameraquelle',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Kamera-Hinweis',
                                  visualDensity: VisualDensity.compact,
                                  iconSize: 20,
                                  color: scheme.onSurfaceVariant,
                                  icon: const Icon(Icons.info_outline),
                                  onPressed: () => _showInfo(
                                    context,
                                    'Kamera',
                                    'CSI: rpicam-vid auf dem Pi.\n'
                                        'USB: ffmpeg (V4L2).\n\n'
                                        'Der Stream läuft nur auf dem Pi '
                                        'und kommt per SSH-Tunnel.',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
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
                                      content: Text('Kamera gespeichert.'),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('Speichern'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _sectionTitle(context, 'Über'),
                  Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(18, 6, 10, 6),
                      leading: Image.asset(
                        'assets/logo.png',
                        width: 34,
                        height: 34,
                      ),
                      title: const Text(
                        'Open Pi 1.1',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: const Text('Direkt per SSH. Keine Cloud.'),
                      trailing: IconButton(
                        tooltip: 'Mehr zu Open Pi',
                        icon: const Icon(Icons.info_outline),
                        color: scheme.onSurfaceVariant,
                        onPressed: () => _showInfo(
                          context,
                          'Über Open Pi',
                          'Profile und bekannte Host-Keys bleiben auf '
                              'diesem Gerät.\n\n'
                              'Zugangsdaten werden nur auf Wunsch gespeichert '
                              '– verschlüsselt im Gerätespeicher.\n\n'
                              'Benachrichtigungen entstehen lokal, solange '
                              'die App verbunden ist.',
                        ),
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
