import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  String _filter = 'Alle'; // Alle | Ungelesen | Gelesen

  PiSession get session => widget.session;

  String _format(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.day)}.${two(t.month)}.${t.year} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final filtered = session.alerts.where((a) {
          return switch (_filter) {
            'Ungelesen' => !a.read,
            'Gelesen' => a.read,
            _ => true,
          };
        }).toList();

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'Alle', label: Text('Alle')),
                          ButtonSegment(
                            value: 'Ungelesen',
                            label: Text('Ungelesen'),
                          ),
                          ButtonSegment(
                            value: 'Gelesen',
                            label: Text('Gelesen'),
                          ),
                        ],
                        selected: {_filter},
                        onSelectionChanged: (s) =>
                            setState(() => _filter = s.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Alle als gelesen markieren',
                      icon: const Icon(Icons.done_all),
                      onPressed: session.unreadAlerts == 0
                          ? null
                          : session.markAllAlertsRead,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Alarme entstehen, wenn CPU-Last, Speicher oder Temperatur '
                  'einen Grenzwert überschreiten. Zusätzlich kann eine '
                  'lokale Benachrichtigung erscheinen.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        children: [
                          Icon(
                            Icons.notifications_none_outlined,
                            size: 44,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _filter == 'Alle'
                                ? 'Noch keine Alarme in dieser Sitzung.'
                                : 'Keine Einträge unter „$_filter“.',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  for (final alert in filtered)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        color: alert.read
                            ? scheme.surfaceContainerLow
                            : (alert.severity == AlertSeverity.critical
                                  ? scheme.errorContainer.withValues(
                                      alpha: 0.55,
                                    )
                                  : scheme.surfaceContainerHigh),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => session.markAlertRead(alert.id),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            leading: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    alert.icon,
                                    color:
                                        alert.severity == AlertSeverity.critical
                                        ? scheme.error
                                        : scheme.primary,
                                  ),
                                ),
                                if (!alert.read)
                                  Positioned(
                                    top: -2,
                                    right: -2,
                                    child: Container(
                                      width: 11,
                                      height: 11,
                                      decoration: BoxDecoration(
                                        color: scheme.error,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: scheme.surface,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            title: Text(
                              alert.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(alert.body),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_format(alert.time)} · ${alert.detail}',
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            trailing: alert.read
                                ? Icon(
                                    Icons.mark_email_read_outlined,
                                    color: scheme.onSurfaceVariant,
                                  )
                                : Icon(
                                    Icons.mark_email_unread_outlined,
                                    color: scheme.primary,
                                  ),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}
