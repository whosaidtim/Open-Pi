import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';

class ServicesScreen extends StatefulWidget {
  const ServicesScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<ServicesScreen> createState() => _ServicesScreenState();
}

class _ServicesScreenState extends State<ServicesScreen> {
  bool _containersTab = false;
  bool _busyServices = false;
  bool _busyContainers = false;
  final Set<String> _pending = {};

  PiSession get session => widget.session;

  Future<void> _toggleService(ServiceItem item, bool active) async {
    setState(() => _pending.add(item.id));
    try {
      await session.setServiceActive(item, active);
      if (mounted) {
        showSuccess(
          context,
          '${item.name} wurde ${active ? 'gestartet' : 'gestoppt'}.',
        );
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _pending.remove(item.id));
    }
  }

  Future<void> _restartService(ServiceItem item) async {
    setState(() => _pending.add(item.id));
    try {
      await session.restartService(item);
      if (mounted) showSuccess(context, '${item.name} neu gestartet.');
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _pending.remove(item.id));
    }
  }

  void _showLogs(ServiceItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _LogsPage(
          title: item.name,
          unit: item.id,
          loader: () => session.serviceLogs(item.id),
        ),
      ),
    );
  }

  Future<void> _toggleContainer(DockerContainer c, bool start) async {
    setState(() => _pending.add(c.name));
    try {
      await session.containerAction(c.name, start ? 'start' : 'stop');
      if (mounted) {
        showSuccess(
          context,
          'Container ${c.name} wurde ${start ? 'gestartet' : 'gestoppt'}.',
        );
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _pending.remove(c.name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                            value: false,
                            icon: Icon(Icons.view_list_outlined),
                            label: Text('Dienste'),
                          ),
                          ButtonSegment(
                            value: true,
                            icon: Icon(Icons.directions_boat_outlined),
                            label: Text('Container'),
                          ),
                        ],
                        selected: {_containersTab},
                        onSelectionChanged: (s) =>
                            setState(() => _containersTab = s.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Aktualisieren',
                      icon: Icon(
                        _containersTab
                            ? (_busyContainers
                                  ? Icons.hourglass_empty
                                  : Icons.refresh)
                            : (_busyServices
                                  ? Icons.hourglass_empty
                                  : Icons.refresh),
                      ),
                      onPressed: () async {
                        if (_containersTab) {
                          setState(() => _busyContainers = true);
                          await session.refreshContainers();
                          if (mounted) {
                            setState(() => _busyContainers = false);
                          }
                        } else {
                          setState(() => _busyServices = true);
                          await session.refreshServices();
                          if (mounted) {
                            setState(() => _busyServices = false);
                          }
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (!_containersTab) _servicesList(context, scheme),
                if (_containersTab) _containersList(context, scheme),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _servicesList(BuildContext context, ColorScheme scheme) {
    if (!session.servicesLoaded) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (session.services.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'Keine bekannten systemd-Dienste gefunden. '
            'Auf dem Pi werden u. a. SSH, Docker, Samba und Avahi erkannt.',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final item in session.services)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: item.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(item.icon, color: item.accent),
                ),
                title: Text(
                  item.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(item.description),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(
                        item.active
                            ? Icons.check_circle
                            : Icons.cancel_outlined,
                        size: 16,
                        color: item.active
                            ? const Color(0xFF2E7D32)
                            : scheme.error,
                      ),
                      label: Text(item.statusLabel),
                    ),
                    const SizedBox(width: 4),
                    Switch(
                      value: item.active,
                      onChanged: _pending.contains(item.id)
                          ? null
                          : (v) => _toggleService(item, v),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Weitere Aktionen',
                      onSelected: (value) {
                        if (value == 'restart') _restartService(item);
                        if (value == 'logs') _showLogs(item);
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'restart',
                          child: ListTile(
                            leading: Icon(Icons.restart_alt),
                            title: Text('Neu starten'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'logs',
                          child: ListTile(
                            leading: Icon(Icons.article_outlined),
                            title: Text('Protokolle (journalctl)'),
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _containersList(BuildContext context, ColorScheme scheme) {
    if (!session.containersLoaded) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (session.dockerAvailable == false) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_outlined, color: scheme.error),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Docker ist auf diesem Pi nicht erreichbar. '
                  'Prüfe, ob der Dienst läuft und der Benutzer der Gruppe '
                  '„docker“ angehört (sonst wird sudo verwendet).',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (session.containers.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'Keine Docker-Container gefunden (docker ps -a).',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (final c in session.containers)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                leading: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E88E5).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.directions_boat_outlined,
                    color: Color(0xFF1E88E5),
                  ),
                ),
                title: Text(
                  c.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  [c.image, if (c.ports.isNotEmpty) c.ports].join('\n'),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(c.running ? 'Running' : 'Gestoppt'),
                      avatar: Icon(
                        c.running
                            ? Icons.play_circle
                            : Icons.stop_circle_outlined,
                        size: 16,
                        color: c.running
                            ? const Color(0xFF2E7D32)
                            : scheme.error,
                      ),
                    ),
                    Switch(
                      value: c.running,
                      onChanged: _pending.contains(c.name)
                          ? null
                          : (v) => _toggleContainer(c, v),
                    ),
                  ],
                ),
                onTap: () => showDockerDetail(context, session, c.name),
              ),
            ),
          ),
      ],
    );
  }
}

/// Allgemeine Log-Ansicht (z. B. journalctl eines Dienstes).
class _LogsPage extends StatefulWidget {
  const _LogsPage({
    required this.title,
    required this.unit,
    required this.loader,
  });

  final String title;
  final String unit;
  final Future<String> Function() loader;

  @override
  State<_LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<_LogsPage> {
  late Future<String> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.loader();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.title} · Logs'),
        actions: [
          IconButton(
            tooltip: 'Erneut laden',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _future = widget.loader()),
          ),
        ],
      ),
      body: FutureBuilder<String>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Logs konnten nicht geladen werden:\n${snap.error}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return Container(
            margin: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.inverseSurface,
              borderRadius: BorderRadius.circular(20),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                stripAnsi(snap.data ?? ''),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: Colors.white70,
                  height: 1.45,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Docker-Container-Detail (Aktionen / Recent Logs, Browser-Tunnel, Löschen)
// ---------------------------------------------------------------------------

void showDockerDetail(BuildContext context, PiSession session, String name) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DockerDetailSheet(session: session, containerName: name),
  );
}

class DockerDetailSheet extends StatefulWidget {
  const DockerDetailSheet({
    super.key,
    required this.session,
    required this.containerName,
  });

  final PiSession session;
  final String containerName;

  @override
  State<DockerDetailSheet> createState() => _DockerDetailSheetState();
}

class _DockerDetailSheetState extends State<DockerDetailSheet> {
  int _tab = 0; // 0 = Aktionen, 1 = Recent Logs
  late Future<DockerContainerDetail> _detailFuture;
  Future<String>? _logsFuture;
  bool _busy = false;

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _detailFuture = session.inspectContainer(widget.containerName);
  }

  void _reloadDetail() {
    setState(() {
      _detailFuture = session.inspectContainer(widget.containerName);
      _logsFuture = null;
    });
  }

  Future<void> _action(String action) async {
    setState(() => _busy = true);
    try {
      await session.containerAction(widget.containerName, action);
      if (mounted) {
        showSuccess(
          context,
          'Container ${widget.containerName}: $action ausgeführt.',
        );
        _reloadDetail();
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _delete(bool andImage, DockerContainerDetail detail) async {
    final ok = await _confirm(
      andImage ? 'Container und Image löschen' : 'Container löschen',
      andImage
          ? '„${detail.name}“ und das Image „${detail.image}“ werden endgültig '
                'entfernt. Das Image wird gelöscht, falls es nicht anderweitig verwendet wird.'
          : '„${detail.name}“ wird endgültig entfernt (erzwungen, auch wenn er läuft).',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await session.deleteContainer(
        detail.name,
        image: detail.image,
        andImage: andImage,
      );
      if (mounted) Navigator.of(context).pop();
      messenger.showSnackBar(
        SnackBar(content: Text('Container ${detail.name} gelöscht.')),
      );
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openBrowser(DockerContainerDetail detail) async {
    setState(() => _busy = true);
    try {
      final uri = await session.openContainerInBrowser(detail);
      if (mounted) {
        showSuccess(context, 'Browser geöffnet: $uri');
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.92,
      minChildSize: 0.5,
      maxChildSize: 0.96,
      builder: (context, scrollController) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.containerName,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Schließen',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Aktionen')),
                  ButtonSegment(value: 1, label: Text('Aktuelle Logs')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) {
                  setState(() {
                    _tab = s.first;
                    if (_tab == 1 && _logsFuture == null) {
                      _logsFuture = session.containerLogs(widget.containerName);
                    }
                  });
                },
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FutureBuilder<DockerContainerDetail>(
                future: _detailFuture,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting &&
                      !snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Details konnten nicht geladen werden:\n${snap.error}',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: _reloadDetail,
                              child: const Text('Erneut versuchen'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  final detail = snap.data!;
                  return _tab == 0
                      ? _actionsTab(detail, scrollController, scheme)
                      : _logsTab(scrollController, scheme);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _actionsTab(
    DockerContainerDetail detail,
    ScrollController controller,
    ColorScheme scheme,
  ) {
    final hasTcp = detail.ports.any((p) => p.protocol == 'tcp');
    final published = detail.ports.any((p) => p.published);
    final host = session.activeProfile?.host ?? '';
    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(14),
            leading: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                Icons.inventory_2_outlined,
                color: scheme.onSurfaceVariant,
              ),
            ),
            title: Text(
              detail.name,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(detail.image),
            trailing: Chip(
              avatar: Icon(
                detail.running ? Icons.play_circle : Icons.stop_circle_outlined,
                size: 16,
                color: detail.running ? const Color(0xFF2E7D32) : scheme.error,
              ),
              label: Text(detail.running ? 'Running' : 'Gestoppt'),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Container',
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              _row('Ports', detail.exposedPortsLabel),
              const Divider(height: 1, indent: 16, endIndent: 16),
              _row('Container-IP', detail.ipAddress ?? '—'),
              if (detail.startedAt != null &&
                  detail.startedAt!.isNotEmpty &&
                  detail.startedAt != '0001-01-01T00:00:00Z') ...[
                const Divider(height: 1, indent: 16, endIndent: 16),
                _row(
                  'Gestartet',
                  formatDateTime(DateTime.tryParse(detail.startedAt ?? '')),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy || !hasTcp ? null : () => _openBrowser(detail),
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Icon(Icons.public),
          label: const Text('Im Browser öffnen'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        const SizedBox(height: 10),
        Text(
          published
              ? 'Der Port ist veröffentlicht und wird direkt über die '
                    'Pi-Adresse ($host) geöffnet.'
              : hasTcp
              ? 'Die Ports (${detail.exposedPortsLabel}) sind exponiert, aber nicht '
                    'auf dem Host veröffentlicht. „Im Browser öffnen“ nutzt einen '
                    'SSH-Tunnel zur Container-IP${detail.ipAddress != null ? ' (${detail.ipAddress})' : ''}. '
                    'Um den Container direkt zu erreichen, veröffentliche die Ports '
                    '(-p HOST:CONTAINER) – dann ist er über $host erreichbar.'
              : 'Dieser Container exponiert keinen TCP-Port. '
                    'Es kann kein Browser-Ziel abgeleitet werden.',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.restart_alt,
                  color: Color(0xFFEF6C00),
                ),
                title: const Text(
                  'Container neu starten',
                  style: TextStyle(color: Color(0xFFEF6C00)),
                ),
                enabled: !_busy,
                onTap: () => _action('restart'),
              ),
              const Divider(height: 1, indent: 56, endIndent: 16),
              ListTile(
                leading: Icon(
                  detail.running
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline,
                  color: detail.running
                      ? scheme.error
                      : const Color(0xFF2E7D32),
                ),
                title: Text(
                  detail.running ? 'Container stoppen' : 'Container starten',
                  style: TextStyle(
                    color: detail.running
                        ? scheme.error
                        : const Color(0xFF2E7D32),
                  ),
                ),
                enabled: !_busy,
                onTap: () => _action(detail.running ? 'stop' : 'start'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Löschen',
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.delete_outline, color: scheme.error),
                title: Text(
                  'Container löschen',
                  style: TextStyle(color: scheme.error),
                ),
                enabled: !_busy,
                onTap: () => _delete(false, detail),
              ),
              const Divider(height: 1, indent: 56, endIndent: 16),
              ListTile(
                leading: Icon(
                  Icons.delete_forever_outlined,
                  color: scheme.error,
                ),
                title: Text(
                  'Container und Image löschen',
                  style: TextStyle(color: scheme.error),
                ),
                enabled: !_busy,
                onTap: () => _delete(true, detail),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _logsTab(ScrollController controller, ColorScheme scheme) {
    return FutureBuilder<String>(
      future: _logsFuture ??= session.containerLogs(widget.containerName),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Logs konnten nicht geladen werden:\n${snap.error}',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => setState(
                      () => _logsFuture = session.containerLogs(
                        widget.containerName,
                      ),
                    ),
                    child: const Text('Erneut versuchen'),
                  ),
                ],
              ),
            ),
          );
        }
        final text = stripAnsi(snap.data ?? '');
        return Container(
          margin: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          decoration: BoxDecoration(
            color: scheme.inverseSurface,
            borderRadius: BorderRadius.circular(18),
          ),
          child: SingleChildScrollView(
            controller: controller,
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              text.isEmpty ? 'Keine Logs vorhanden.' : text,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: Colors.white70,
                height: 1.45,
              ),
            ),
          ),
        );
      },
    );
  }
}
