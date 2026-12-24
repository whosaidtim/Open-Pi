import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';

class ProcessesScreen extends StatefulWidget {
  const ProcessesScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<ProcessesScreen> createState() => _ProcessesScreenState();
}

class _ProcessesScreenState extends State<ProcessesScreen> {
  bool _sortByMem = false;
  bool _loading = true;
  String? _error;
  List<ProcessInfoItem> _processes = [];
  String _query = '';
  Timer? _autoTimer;
  bool _autoRefresh = false;

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_processes.isEmpty) setState(() => _loading = true);
    try {
      final processes = await session.loadProcesses(sortByMem: _sortByMem);
      if (mounted) {
        setState(() {
          _processes = processes;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  void _setAutoRefresh(bool value) {
    setState(() => _autoRefresh = value);
    _autoTimer?.cancel();
    if (value) {
      _autoTimer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    }
  }

  Future<void> _kill(ProcessInfoItem process) async {
    String signal = 'TERM';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Prozess ${process.pid} beenden?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${process.command} (${process.user})\n'
                'CPU ${process.cpuPercent.toStringAsFixed(1)}% · '
                'RAM ${process.memPercent.toStringAsFixed(1)}%',
              ),
              const SizedBox(height: 16),
              const Text(
                'Signal',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'TERM', label: Text('TERM')),
                  ButtonSegment(value: 'INT', label: Text('INT')),
                  ButtonSegment(value: 'KILL', label: Text('KILL')),
                ],
                selected: {signal},
                onSelectionChanged: (s) =>
                    setDialogState(() => signal = s.first),
              ),
              const SizedBox(height: 10),
              const Text(
                'TERM/INT beenden den Prozess sauber, KILL stoppt ihn sofort '
                '(Datenverlust möglich).',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Beenden'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await session.killProcess(process.pid, signal);
      if (mounted) {
        showSuccess(
          context,
          'Signal $signal an Prozess ${process.pid} gesendet.',
        );
        await _load();
      }
    } catch (e) {
      if (mounted) showError(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _processes
        .where(
          (p) =>
              _query.isEmpty ||
              p.command.toLowerCase().contains(_query.toLowerCase()) ||
              '${p.pid}'.contains(_query),
        )
        .toList();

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
                        icon: Icon(Icons.speed_outlined),
                        label: Text('Nach CPU'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.memory_outlined),
                        label: Text('Nach RAM'),
                      ),
                    ],
                    selected: {_sortByMem},
                    onSelectionChanged: (s) {
                      setState(() => _sortByMem = s.first);
                      _load();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Aktualisieren',
                  icon: const Icon(Icons.refresh),
                  onPressed: _load,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Switch(value: _autoRefresh, onChanged: _setAutoRefresh),
                const Text('Automatisch alle 5 Sekunden aktualisieren'),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Prozesse oder PID suchen …',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (_error != null)
              Card(
                color: scheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Prozesse konnten nicht geladen werden:\n$_error',
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _load,
                        child: const Text('Erneut versuchen'),
                      ),
                    ],
                  ),
                ),
              )
            else if (visible.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    _processes.isEmpty
                        ? 'Keine Prozesse gefunden.'
                        : 'Keine Treffer für „$_query“.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              )
            else
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < visible.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 68, endIndent: 16),
                      ListTile(
                        leading: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Center(
                            child: Text(
                              '${visible[i].pid}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                        title: Text(
                          visible[i].command,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${visible[i].user} · CPU ${visible[i].cpuPercent.toStringAsFixed(1)}% · '
                          'RAM ${visible[i].memPercent.toStringAsFixed(1)}% · läuft ${visible[i].elapsed}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Prozess beenden …',
                          icon: Icon(
                            Icons.stop_circle_outlined,
                            color: scheme.error,
                          ),
                          onPressed: () => _kill(visible[i]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
