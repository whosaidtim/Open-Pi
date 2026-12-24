import 'package:material_ui/material_ui.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({
    super.key,
    required this.onOpenGpio,
    required this.onOpenCron,
    required this.onOpenProcesses,
    required this.onOpenActivity,
  });

  final VoidCallback onOpenGpio;
  final VoidCallback onOpenCron;
  final VoidCallback onOpenProcesses;
  final VoidCallback onOpenActivity;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget item({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Color? color,
    }) {
      final iconColor = color ?? scheme.primary;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 10,
            ),
            leading: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor),
            ),
            title: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(subtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: onTap,
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            Text(
              'Mehr Funktionen',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Alle Werkzeuge für den verbundenen Pi an einem Ort.',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            item(
              icon: Icons.grid_view_outlined,
              title: 'GPIO-Steuerung',
              subtitle: 'Pins schalten und Geräte aus der Ferne überwachen',
              onTap: onOpenGpio,
              color: scheme.error,
            ),
            item(
              icon: Icons.schedule_outlined,
              title: 'Geplante Aufgaben',
              subtitle: 'Cron-Jobs ansehen, bearbeiten und manuell auslösen',
              onTap: onOpenCron,
            ),
            item(
              icon: Icons.monitor_heart_outlined,
              title: 'Aktive Prozesse',
              subtitle: 'CPU- und RAM-Verbraucher erkennen, Prozesse beenden',
              onTap: onOpenProcesses,
            ),
            item(
              icon: Icons.history,
              title: 'Aktivitätsprotokoll',
              subtitle: 'CPU, Temperatur, Speicher und Netzwerk über Tage vergleichen',
              onTap: onOpenActivity,
            ),
          ],
        ),
      ),
    );
  }
}
