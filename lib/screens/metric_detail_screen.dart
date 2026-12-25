import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';
import '../widgets/metric_chart.dart';
import '../widgets/throttle_card.dart';
import 'activity_log_screen.dart';

class MetricDetailScreen extends StatelessWidget {
  const MetricDetailScreen({
    super.key,
    required this.session,
    required this.metric,
  });

  final PiSession session;
  final MetricType metric;

  String get _explanation => switch (metric) {
    MetricType.cpuLoad =>
      'Die CPU-Last zeigt an, wie stark die Prozessoren des Pi ausgelastet sind. '
          'Dauerhaft hohe Werte deuten auf rechenintensive Prozesse oder Engpässe hin.',
    MetricType.temperature =>
      'Die SoC-Temperatur des Raspberry Pi. Ab etwa 80 °C beginnt der Pi, die '
          'Taktfrequenz zu drosseln (Throttling), um Schäden zu vermeiden.',
    MetricType.memory =>
      'Der belegte Anteil des Arbeitsspeichers. Linux nutzt freien RAM als Cache – '
          'entscheidend ist, ob Speicher knapp wird und ausgelagert werden muss (Swap).',
    MetricType.disk =>
      'Die Auslastung der Systempartition auf der SD-Karte/SSD. Bei über 90 % '
          'sollten alte Logs, Caches oder ungenutzte Daten entfernt werden.',
    MetricType.network =>
      'Der gerade gemessene Datenstrom (Download) über die Netzwerkschnittstelle '
          'des Pi, ermittelt aus den Kernel-Zählern zwischen zwei Messungen.',
    MetricType.power =>
      'Die Leistungsaufnahme wird nicht von jedem Pi-Modell gemeldet. '
          'Steht hier „Nicht verfügbar“, liefert der Pi keinen Sensorwert.',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(metric.title),
        actions: [
          IconButton(
            tooltip: 'Jetzt aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: () => session.pollNow(),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          final t = session.telemetry;
          final samples = session.allSamplesFor(metric);
          final values = samples.map((s) => s.value).toList();
          final value = t?.valueFor(metric);
          final status = t?.statusFor(metric) ?? 'Nicht verfügbar';
          final statusColor = status == 'Kritisch'
              ? scheme.error
              : status == 'Erhöht'
              ? const Color(0xFFEF6C00)
              : status == 'Im normalen Bereich'
              ? const Color(0xFF2E7D32)
              : scheme.onSurfaceVariant;

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: metric.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(metric.icon, color: metric.accent),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        metric.title,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Spacer(),
                      if (metric == MetricType.memory &&
                          t?.memoryUsedGb != null &&
                          t?.memoryTotalGb != null)
                        Chip(
                          label: Text(
                            '${t!.memoryUsedGb!.toStringAsFixed(1)} GB/${t.memoryTotalGb!.toStringAsFixed(1)} GB',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    value == null
                        ? '—'
                        : '${t!.formattedValue(metric)}${metric.isPercent ? '%' : ' ${metric.unit}'}',
                    style: Theme.of(context).textTheme.displaySmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    status,
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        'Aktualisiert: ${formatTime(session.lastSampleAt)}',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      const Spacer(),
                      IconButton.filledTonal(
                        tooltip: 'Aktivitätsprotokoll',
                        icon: const Icon(Icons.history),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ActivityLogScreen(session: session),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Verlauf (auch vor dieser Verbindung)',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const Spacer(),
                              if (values.isNotEmpty)
                                Chip(
                                  label: Text(
                                    '${metric == MetricType.temperature ? values.last.round() : values.last.toStringAsFixed(1)}${metric.isPercent
                                        ? '%'
                                        : metric == MetricType.temperature
                                        ? '°C'
                                        : ''}',
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (values.length < 2)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 36),
                              child: Text(
                                'Noch zu wenige Messwerte (${values.length}). '
                                'Der Verlauf füllt sich mit jeder Aktualisierung (alle 3 Sekunden).',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          else
                            MetricChart(
                              values: values,
                              color: metric.accent,
                              height: 210,
                            ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                samples.isEmpty
                                    ? ''
                                    : formatTime(samples.first.time),
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                samples.isEmpty
                                    ? ''
                                    : formatTime(samples.last.time),
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (metric == MetricType.memory) ...[
                    const SizedBox(height: 14),
                    _swapCard(context, t),
                  ],
                  if (metric == MetricType.cpuLoad) ...[
                    const SizedBox(height: 14),
                    ThrottleCard(session: session),
                  ],
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Schwellenwerte',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 10),
                          _thresholdRow(
                            context,
                            const Color(0xFFEF6C00),
                            'Warnung',
                            '${metric.warningThreshold.round()}${metric.unit} – ab hier erscheint ein Alarm (siehe Alarme).',
                          ),
                          const SizedBox(height: 8),
                          _thresholdRow(
                            context,
                            scheme.error,
                            'Kritisch',
                            '${metric.criticalThreshold.round()}${metric.unit} – ab hier gilt der Wert als kritisch.',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        _explanation,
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

  Widget _swapCard(BuildContext context, Telemetry? t) {
    final scheme = Theme.of(context).colorScheme;
    final used = t?.swapUsedMb;
    final total = t?.swapTotalMb;
    final hasSwap = used != null && total != null && total > 0;
    final pct = hasSwap ? (used / total * 100) : 0.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Text(
                  'Swap',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Text(
                  hasSwap
                      ? '${used.round()} MB / ${total.round()} MB (${pct.round()}%)'
                      : 'Keine Swap-Partition erkannt',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: hasSwap ? (used / total).clamp(0, 1).toDouble() : 0,
              minHeight: 7,
              color: metric.accent,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
            const SizedBox(height: 12),
            Text(
              hasSwap
                  ? 'Ein Neustart des Swap verschiebt ${used.round()} MB ausgelagerte '
                        'Daten zurück in den RAM, wodurch träge Apps wieder reaktionsfähig '
                        'werden können. Das wirkt sich auf laufende Dienste aus.'
                  : 'Auf diesem Pi ist kein Swap-Bereich konfiguriert (dmesg/`free`).',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: hasSwap
                  ? () async {
                      try {
                        final result = await session.run(
                          'sudo -n swapoff -a && sudo -n swapon -a',
                        );
                        if (result.exitCode == 0) {
                          if (context.mounted) {
                            showSuccess(context, 'Swap wurde neu gestartet.');
                          }
                          await session.pollNow();
                        } else if (context.mounted) {
                          showError(
                            context,
                            'Swap-Neustart fehlgeschlagen (sudo-Rechte nötig).',
                          );
                        }
                      } catch (e) {
                        if (context.mounted) showError(context, '$e');
                      }
                    }
                  : null,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Swap neu starten'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thresholdRow(
    BuildContext context,
    Color color,
    String label,
    String text,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 5),
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: Theme.of(context).textTheme.bodyMedium,
              children: [
                TextSpan(
                  text: '$label: ',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: text),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
