import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import 'formatting.dart';

/// Zeigt den Drosselungs-Status des Pi:
/// aktuelle Werte aus `vcgencmd get_throttled` plus das letzte passende
/// Ereignis aus dem Systemjournal seit Systemstart.
class ThrottleCard extends StatelessWidget {
  const ThrottleCard({super.key, required this.session});

  final PiSession session;

  SystemEvent? get _latestThrottleEvent {
    for (final event in session.systemEvents.reversed) {
      if (event.category == 'Drosselung') return event;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = session.throttleStatus;
    final latest = _latestThrottleEvent;

    final (icon, iconColor, title, subtitle) = !status.available
        ? (
            Icons.help_outline,
            scheme.onSurfaceVariant,
            'Drosselung nicht ermittelbar',
            'vcgencmd liefert auf diesem Pi keine Werte.',
          )
        : status.activeNow
        ? (
            Icons.speed_outlined,
            scheme.error,
            'Leistung wird gedrosselt',
            status.currentReasons.join(' · '),
          )
        : status.occurredSinceBoot
        ? (
            Icons.history,
            const Color(0xFFEF6C00),
            'Seit Systemstart bereits gedrosselt',
            status.historicalReasons.join(' · '),
          )
        : (
            Icons.check_circle_outline,
            const Color(0xFF2E7D32),
            'Keine Drosselung erkannt',
            'Weder aktuell noch seit Systemstart meldet der Pi eine Drosselung.',
          );

    final clockLabel = [
      if (status.armClockGhz != null)
        'Takt ${status.armClockGhz!.toStringAsFixed(2)} GHz'
            '${status.maxClockGhz != null ? ' / max. ${status.maxClockGhz!.toStringAsFixed(2)} GHz' : ''}',
      if (status.voltageCore != null)
        'Kernspannung ${status.voltageCore!.toStringAsFixed(2)} V',
      if (status.available) 'vcgencmd 0x${status.flags.toRadixString(16)}',
    ].join(' · ');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: iconColor),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Systemprotokolle erneut laden',
                  icon: const Icon(Icons.refresh),
                  onPressed: () async {
                    await session.loadSystemEvents();
                    await session.pollNow();
                  },
                ),
              ],
            ),
            if (clockLabel.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                clockLabel,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text(
              latest == null
                  ? 'Keine Drosselungs-Ereignisse im Systemprotokoll (journalctl) seit Systemstart gefunden.'
                  : 'Letztes Ereignis: ${latest.reason}'
                        '${latest.time != null ? ' · ${formatDateTime(latest.time)}' : ''}',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            if (latest != null) ...[
              const SizedBox(height: 6),
              SelectableText(
                latest.message,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontFamily: 'monospace',
                  fontSize: 11,
                ),
                maxLines: 3,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
