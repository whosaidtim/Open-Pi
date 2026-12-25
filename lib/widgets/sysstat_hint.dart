import 'package:material_ui/material_ui.dart';

import '../pi_session.dart';

/// Dezenter Hinweis, wenn auf dem Pi `sysstat` für den 7-Tage-Verlauf
/// fehlt. Mit passenden Rechten lässt sich die Installation direkt
/// auslösen, sonst gibt es einen kurzen Hinweis-Dialog.
class SysstatHintCard extends StatelessWidget {
  const SysstatHintCard({super.key, required this.session});

  final PiSession session;

  Future<void> _install(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await session.installSysstat();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('sysstat installiert – Verlauf wird geladen.'),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _showManualHint(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.info_outline),
        title: const Text('sysstat installieren'),
        content: const Text(
          'Für den 7-Tage-Verlauf fehlt „sysstat“ auf dem Pi.\n\n'
          'Mit sudo-Rechten auf dem Pi:\n'
          'sudo apt install sysstat',
        ),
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
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        // Nur zeigen, wenn die Prüfung fertig ist und sysstat fehlt.
        if (session.sysstatInstalled != false) {
          return const SizedBox.shrink();
        }
        final scheme = Theme.of(context).colorScheme;
        final installing = session.sysstatInstalling;
        final canInstall = session.canInstallSysstat;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Card(
            color: scheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                children: [
                  Icon(Icons.history, color: scheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '7-Tage-Verlauf nicht verfügbar',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'sysstat fehlt auf dem Pi.',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (installing)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  else if (canInstall)
                    FilledButton.tonal(
                      onPressed: () => _install(context),
                      child: const Text('Installieren'),
                    )
                  else
                    IconButton(
                      tooltip: 'So geht es von Hand',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => _showManualHint(context),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
