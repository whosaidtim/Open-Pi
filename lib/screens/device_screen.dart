import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/camera_preview.dart';
import '../widgets/formatting.dart';
import '../widgets/sysstat_hint.dart';
import '../widgets/throttle_card.dart';
import 'activity_log_screen.dart';
import 'metric_detail_screen.dart';

class DeviceScreen extends StatelessWidget {
  const DeviceScreen({
    super.key,
    required this.session,
    required this.onOpenGpio,
    required this.onSwitchProfile,
  });

  final PiSession session;
  final VoidCallback onOpenGpio;
  final ValueChanged<PiProfile?> onSwitchProfile;

  bool get _isLocalHost {
    final host = session.activeProfile?.host ?? '';
    if (host.contains('.local') || !host.contains('.')) return true;
    final parts = host.split('.');
    if (parts.length == 4) {
      final first = int.tryParse(parts[0]) ?? -1;
      final second = int.tryParse(parts[1]) ?? -1;
      return first == 10 ||
          (first == 192 && second == 168) ||
          (first == 172 && second >= 16 && second <= 31) ||
          first == 127;
    }
    return false;
  }

  String get _healthLabel {
    final t = session.telemetry;
    if (t == null) return 'Verbinde…';
    for (final m in MetricType.values) {
      final v = t.valueFor(m);
      if (v != null && v >= m.criticalThreshold) return 'Kritisch';
    }
    for (final m in MetricType.values) {
      final v = t.valueFor(m);
      if (v != null && v >= m.warningThreshold) return 'Eingeschränkt';
    }
    return 'Gesund';
  }

  Color _healthColor(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (_healthLabel) {
      'Kritisch' => scheme.error,
      'Eingeschränkt' => const Color(0xFFEF6C00),
      _ => const Color(0xFF2E7D32),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final profile = session.activeProfile;
        final t = session.telemetry;
        if (profile == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                _deviceHeader(context, profile, t),
                const SizedBox(height: 16),
                SysstatHintCard(session: session),
                if (profile.cameraSource != CameraSource.none) ...[
                  CameraPreview(session: session),
                  const SizedBox(height: 16),
                ],
                Row(
                  children: [
                    Text(
                      'Live-Telemetrie',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: t == null
                            ? Colors.grey
                            : const Color(0xFF2E7D32),
                        shape: BoxShape.circle,
                      ),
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
                const SizedBox(height: 4),
                Text(
                  t == null
                      ? 'Warte auf erste Messwerte vom Pi …'
                      : 'Aktualisiert ${formatTime(session.lastSampleAt)} Uhr · per SSH vom Pi'
                            '${session.hasHistoricalData ? ' · mit Verlauf von vor der Verbindung' : ''}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                if (t == null)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  )
                else
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 980
                          ? 3
                          : constraints.maxWidth >= 560
                          ? 3
                          : 2;
                      final aspect = columns == 3 ? 1.32 : 1.08;
                      return GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: columns,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: aspect,
                        children: [
                          for (final metric in MetricType.values)
                            _TelemetryCard(
                              metric: metric,
                              telemetry: t,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => MetricDetailScreen(
                                    session: session,
                                    metric: metric,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                const SizedBox(height: 16),
                ThrottleCard(session: session),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.grid_view_outlined,
                        color: Theme.of(context)
                            .colorScheme
                            .onSecondaryContainer,
                      ),
                    ),
                    title: const Text(
                      'GPIO-Steuerung',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Pins schalten und Geräte aus der Ferne überwachen',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: onOpenGpio,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Alle Werte stammen live per SSH von diesem Pi '
                            '(${profile.host}). Es werden keine Daten an '
                            'Dritte gesendet.',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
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

  Widget _deviceHeader(BuildContext context, PiProfile profile, Telemetry? t) {
    final scheme = Theme.of(context).colorScheme;
    final healthColor = _healthColor(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              profile.displayName,
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          PopupMenuButton<PiProfile?>(
                            tooltip: 'Gerät wechseln',
                            icon: const Icon(
                              Icons.arrow_drop_down_circle_outlined,
                            ),
                            onSelected: onSwitchProfile,
                            itemBuilder: (context) => [
                              for (final p in session.profiles)
                                PopupMenuItem<PiProfile?>(
                                  value: p,
                                  child: Row(
                                    children: [
                                      Icon(
                                        p.id == profile.id
                                            ? Icons.check_circle
                                            : Icons.developer_board_outlined,
                                        color: p.id == profile.id
                                            ? scheme.primary
                                            : null,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(p.displayName),
                                            Text(
                                              p.subtitle,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              const PopupMenuDivider(),
                              const PopupMenuItem<PiProfile?>(
                                value: null,
                                child: Row(
                                  children: [
                                    Icon(Icons.add),
                                    SizedBox(width: 10),
                                    Text('Neues Gerät hinzufügen …'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Text(
                        profile.model ?? 'Raspberry Pi',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    Chip(
                      avatar: Icon(
                        Icons.check_circle_outline,
                        size: 18,
                        color: healthColor,
                      ),
                      label: Text(_healthLabel),
                    ),
                    Chip(
                      avatar: Icon(
                        _isLocalHost ? Icons.wifi : Icons.public,
                        size: 18,
                        color: const Color(0xFF2E7D32),
                      ),
                      label: Text(_isLocalHost ? 'Lokal' : 'Remote'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _stat(context, 'Laufzeit', formatUptime(t?.uptime)),
                ),
                Expanded(
                  child: _stat(
                    context,
                    'Verbunden mit',
                    '${profile.username}@${profile.host}:${profile.port}',
                  ),
                ),
                Expanded(
                  child: _stat(
                    context,
                    'Dienste',
                    session.servicesLoaded
                        ? '${session.services.where((s) => s.active).length}/${session.services.length} aktiv'
                        : '—',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

class _TelemetryCard extends StatelessWidget {
  const _TelemetryCard({
    required this.metric,
    required this.telemetry,
    required this.onTap,
  });

  final MetricType metric;
  final Telemetry telemetry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = metric.accent;
    final value = telemetry.valueFor(metric);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(metric.icon, size: 19, color: accent),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      metric.title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    telemetry.formattedValue(metric),
                    style: Theme.of(context).textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    metric.unit,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  if (metric == MetricType.network) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.arrow_downward,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                telemetry.sublabelFor(metric),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: value == null ? 0 : telemetry.fractionFor(metric),
                minHeight: 7,
                color: value == null ? scheme.surfaceContainerHighest : accent,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
