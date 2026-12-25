import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';
import '../widgets/metric_chart.dart';
import '../widgets/sysstat_hint.dart';

/// Aktivitätsprotokoll: Verlauf der in dieser Sitzung (und an früheren
/// Tagen über die lokal gespeicherte Historie) gemessenen Werte.
/// Zwei Tage lassen sich überlagert vergleichen.
class ActivityLogScreen extends StatefulWidget {
  const ActivityLogScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<ActivityLogScreen> createState() => _ActivityLogScreenState();
}

class _ActivityLogScreenState extends State<ActivityLogScreen> {
  bool _compare = false;
  Map<String, Map<MetricType, List<MetricSample>>> _stored = {};
  String? _dayA;
  String? _dayB;
  bool _loading = true;

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stored = await session.loadAllHistoryByDay();
    if (!mounted) return;
    final days = stored.keys.toList()..sort();
    setState(() {
      _stored = stored;
      _loading = false;
      _dayA = days.isNotEmpty ? days.last : null;
      _dayB = days.length > 1 ? days[days.length - 2] : null;
    });
  }

  List<MetricSample> _seriesFor(String? day, MetricType metric) {
    if (day == null) return const [];
    return _stored[day]?[metric] ?? const [];
  }

  String _dayLabel(String day) {
    final parts = day.split('-');
    if (parts.length != 3) return day;
    return '${parts[2]}.${parts[1]}.${parts[0]}';
  }

  double _avg(List<double> values) =>
      values.isEmpty ? 0 : values.reduce((a, b) => a + b) / values.length;
  double _max(List<double> values) =>
      values.isEmpty ? 0 : values.reduce((a, b) => a > b ? a : b);
  String _fmt(MetricType m, double v) =>
      m == MetricType.temperature || m.isPercent
      ? '${v.round()}${m.unit}'
      : '${v.toStringAsFixed(1)}${m.unit}';

  Future<void> _exportCsv() async {
    final buffer = StringBuffer(
      'timestamp,cpu_load,temp_c,memory_percent,disk_percent,network_mbps,power_w\n',
    );
    final times = <DateTime>{};
    for (final metric in MetricType.values) {
      for (final s in session.allSamplesFor(metric)) {
        times.add(s.time);
      }
    }
    final sorted = times.toList()..sort();
    double? valueAt(MetricType m, DateTime t) {
      MetricSample? best;
      for (final s in session.allSamplesFor(m)) {
        if (s.time == t) return s.value;
        if (s.time.isBefore(t)) best = s;
      }
      return best?.value;
    }

    for (final t in sorted) {
      final row = [
        t.toIso8601String(),
        valueAt(MetricType.cpuLoad, t)?.toStringAsFixed(1) ?? '',
        valueAt(MetricType.temperature, t)?.toStringAsFixed(1) ?? '',
        valueAt(MetricType.memory, t)?.toStringAsFixed(1) ?? '',
        valueAt(MetricType.disk, t)?.toStringAsFixed(1) ?? '',
        valueAt(MetricType.network, t)?.toStringAsFixed(1) ?? '',
        valueAt(MetricType.power, t)?.toStringAsFixed(1) ?? '',
      ];
      buffer.writeln(row.join(','));
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'CSV mit ${sorted.length} Messzeitpunkten in die Zwischenablage kopiert.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final days = _stored.keys.toList()..sort();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Aktivitätsprotokoll'),
        actions: [
          TextButton.icon(
            onPressed: _exportCsv,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Export'),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          if (_loading) {
            return const Center(child: CircularProgressIndicator());
          }
          return LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 1080;
              final cards = _compare
                  ? [
                      for (final metric in MetricType.values)
                        _compareCard(context, metric, scheme),
                    ]
                  : [
                      for (final metric in MetricType.values)
                        _sessionCard(context, metric),
                    ];
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            icon: Icon(Icons.today_outlined),
                            label: Text('Gesamter Verlauf'),
                          ),
                          ButtonSegment(
                            value: true,
                            icon: Icon(Icons.date_range_outlined),
                            label: Text('Tage vergleichen'),
                          ),
                        ],
                        selected: {_compare},
                        onSelectionChanged: (s) =>
                            setState(() => _compare = s.first),
                      ),
                      const SizedBox(height: 12),
                      SysstatHintCard(session: session),
                      if (_compare) ...[
                        if (days.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(18),
                              child: Text(
                                'Noch keine Tagesdaten. Die App speichert '
                                'Messwerte lokal pro Tag.',
                              ),
                            ),
                          )
                        else ...[
                          Row(
                            children: [
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  initialValue: _dayA,
                                  decoration: const InputDecoration(
                                    labelText: 'Tag A',
                                  ),
                                  items: [
                                    for (final d in days)
                                      DropdownMenuItem(
                                        value: d,
                                        child: Text(_dayLabel(d)),
                                      ),
                                  ],
                                  onChanged: (v) => setState(() => _dayA = v),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  initialValue: _dayB,
                                  decoration: const InputDecoration(
                                    labelText: 'Tag B (Vergleich)',
                                  ),
                                  items: [
                                    const DropdownMenuItem<String>(
                                      value: null,
                                      child: Text('— keiner —'),
                                    ),
                                    for (final d in days)
                                      DropdownMenuItem(
                                        value: d,
                                        child: Text(_dayLabel(d)),
                                      ),
                                  ],
                                  onChanged: (v) => setState(() => _dayB = v),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),
                      ..._cardLayout(cards, wide),
                      _systemEventsSection(context, scheme),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// Ordnet die Diagrammkarten an: auf schmalen Bildschirmen untereinander,
  /// auf breiten (Windows/Tablet) zweispaltig, damit der Platz genutzt wird.
  List<Widget> _cardLayout(List<Widget> cards, bool wide) {
    if (!wide) {
      return [
        for (final card in cards)
          Padding(padding: const EdgeInsets.only(bottom: 12), child: card),
      ];
    }
    final rows = <Widget>[];
    for (var i = 0; i < cards.length; i += 2) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards[i]),
              const SizedBox(width: 14),
              Expanded(
                child: i + 1 < cards.length
                    ? cards[i + 1]
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return rows;
  }

  Widget _systemEventsSection(BuildContext context, ColorScheme scheme) {
    final events = session.systemEvents.reversed.take(50).toList();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Systemprotokoll seit Start',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              IconButton.filledTonal(
                tooltip: 'Erneut aus journalctl laden',
                icon: const Icon(Icons.refresh),
                onPressed: () => session.loadSystemEvents(),
              ),
            ],
          ),
          Text(
            'Drosselung, Unterspannung, Temperatur und OOM aus dem '
            'Journal des Pi – auch von vor dieser Sitzung.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (events.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  'Keine passenden Einträge gefunden. Oben rechts lässt '
                  'sich der Abruf wiederholen.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < events.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 68, endIndent: 16),
                    ListTile(
                      leading: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: events[i].category == 'Drosselung'
                              ? const Color(0xFFEF6C00).withValues(alpha: 0.14)
                              : scheme.errorContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          events[i].category == 'Drosselung'
                              ? Icons.speed_outlined
                              : Icons.memory_outlined,
                          color: events[i].category == 'Drosselung'
                              ? const Color(0xFFEF6C00)
                              : scheme.error,
                        ),
                      ),
                      title: Text(
                        '${events[i].reason}'
                        '${events[i].time != null ? ' · ${formatDateTime(events[i].time)}' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          events[i].message,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _sessionCard(BuildContext context, MetricType metric) {
    final scheme = Theme.of(context).colorScheme;
    final samples = session.allSamplesFor(metric);
    final values = samples.map((s) => s.value).toList();
    final current = session.telemetry?.valueFor(metric);
    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(metric.icon, color: metric.accent, size: 20),
                const SizedBox(width: 8),
                Text(
                  metric.title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                if (current != null)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      _fmt(metric, current),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              values.isEmpty
                  ? 'Keine Messwerte gefunden.'
                  : 'Ø ${_fmt(metric, _avg(values))} · Max ${_fmt(metric, _max(values))} · ${values.length} Messungen',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            if (values.length >= 2)
              Container(
                decoration: BoxDecoration(
                  color: scheme.inverseSurface,
                  borderRadius: BorderRadius.circular(16),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                child: MetricChart(
                  values: values,
                  times: samples.map((s) => s.time).toList(),
                  color: metric.accent,
                  height: 170,
                  dark: true,
                  valueFormatter: (v) => _fmt(metric, v),
                  timeFormatter: (t) => formatTime(t),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'Noch zu wenige Daten.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _compareCard(
    BuildContext context,
    MetricType metric,
    ColorScheme scheme,
  ) {
    final a = _seriesFor(_dayA, metric).map((s) => s.value).toList();
    final b = _seriesFor(_dayB, metric).map((s) => s.value).toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(metric.icon, color: metric.accent, size: 20),
                const SizedBox(width: 8),
                Text(
                  metric.title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _statLine(
              scheme,
              _dayA == null ? 'Tag A' : _dayLabel(_dayA!),
              a,
              metric,
              metric.accent,
            ),
            const SizedBox(height: 6),
            _statLine(
              scheme,
              _dayB == null ? 'Kein Vergleich' : _dayLabel(_dayB!),
              b,
              metric,
              scheme.secondary,
            ),
            if (a.isNotEmpty || b.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Ø-Differenz: ${a.isEmpty || b.isEmpty ? '—' : '${_fmt(metric, _avg(a) - _avg(b))} (A − B)'}',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statLine(
    ColorScheme scheme,
    String label,
    List<double> values,
    MetricType metric,
    Color color,
  ) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            values.isEmpty
                ? '$label: keine Daten'
                : '$label: Ø ${_fmt(metric, _avg(values))} · Max ${_fmt(metric, _max(values))} · ${values.length} Messungen',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
