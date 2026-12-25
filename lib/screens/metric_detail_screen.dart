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
      'Zeigt, wie stark die CPU des Pi gerade arbeitet. Dauerhaft hohe '
          'Werte deuten auf intensive Prozesse hin.',
    MetricType.temperature =>
      'Temperatur des Pi. Ab etwa 80 °C drosselt er den Takt, um Schäden '
          'zu vermeiden.',
    MetricType.memory =>
      'Belegter Arbeitsspeicher. Linux nutzt freien RAM als Cache – knapp '
          'wird es erst, wenn ausgelagert wird (Swap).',
    MetricType.disk =>
      'Belegung der Systempartition. Über 90 % solltest du aufräumen – '
          'alte Logs, Caches oder ungenutzte Daten löschen.',
    MetricType.network =>
      'Aktueller Download über das Netzwerk des Pi, berechnet aus den '
          'Kernel-Zählern zwischen zwei Messungen.',
    MetricType.power =>
      'Leistungsaufnahme. Nicht jedes Pi-Modell liefert diesen Wert – '
          'sonst steht hier „Nicht verfügbar“.',
  };

  String _formatValue(double v) => switch (metric) {
    MetricType.temperature => '${v.toStringAsFixed(1)} °C',
    MetricType.cpuLoad ||
    MetricType.memory ||
    MetricType.disk => '${v.round()} %',
    MetricType.network => '${v.toStringAsFixed(2)} Mbit/s',
    MetricType.power => '${v.toStringAsFixed(1)} W',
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
          final summary = _summary(context, t, value, status, statusColor);

          return LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1000;
              if (!wide) {
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 860),
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                      children: [
                        summary,
                        const SizedBox(height: 8),
                        _chartCard(context, samples, values, false),
                        if (metric == MetricType.memory) ...[
                          const SizedBox(height: 14),
                          _swapCard(context, t),
                        ],
                        if (metric == MetricType.cpuLoad) ...[
                          const SizedBox(height: 14),
                          ThrottleCard(session: session),
                        ],
                        const SizedBox(height: 14),
                        _thresholdsCard(context),
                        const SizedBox(height: 14),
                        _explanationCard(context),
                      ],
                    ),
                  ),
                );
              }

              // Breite Bildschirme (Windows/Tablet): links Kennzahlen und
              // Erklärungen, rechts das große Diagramm.
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1440),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 380,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(18),
                                  child: summary,
                                ),
                              ),
                              const SizedBox(height: 14),
                              _thresholdsCard(context),
                              const SizedBox(height: 14),
                              _explanationCard(context),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _chartCard(context, samples, values, true),
                              if (metric == MetricType.memory) ...[
                                const SizedBox(height: 14),
                                _swapCard(context, t),
                              ],
                              if (metric == MetricType.cpuLoad) ...[
                                const SizedBox(height: 14),
                                ThrottleCard(session: session),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Widget _summary(
    BuildContext context,
    Telemetry? t,
    double? value,
    String status,
    Color statusColor,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
            Expanded(
              child: Text(
                metric.title,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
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
          style: TextStyle(color: statusColor, fontWeight: FontWeight.w600),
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
      ],
    );
  }

  Widget _chartCard(
    BuildContext context,
    List<MetricSample> samples,
    List<double> values,
    bool wide,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Verlauf (auch vor dieser Verbindung)',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                if (values.isNotEmpty)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(_formatValue(values.last)),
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
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else ...[
              MetricChart(
                values: values,
                times: samples.map((s) => s.time).toList(),
                color: metric.accent,
                height: wide ? 420 : 230,
                valueFormatter: _formatValue,
              ),
              const SizedBox(height: 6),
              Text(
                'Rad oder Pinch zoomt · Zeigen oder Tippen zeigt Werte',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _thresholdsCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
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
              '${metric.warningThreshold.round()}${metric.unit} – ab hier erscheint ein Alarm.',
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
    );
  }

  Widget _explanationCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Text(
          _explanation,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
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
                  ? 'Ein Neustart verschiebt ${used.round()} MB ausgelagerte '
                        'Daten zurück in den RAM. Träge Apps reagieren danach '
                        'wieder schneller. Laufende Dienste sind kurz betroffen.'
                  : 'Auf diesem Pi ist kein Swap-Bereich eingerichtet.',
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
