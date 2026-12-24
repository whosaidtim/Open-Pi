import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';

class CronScreen extends StatefulWidget {
  const CronScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<CronScreen> createState() => _CronScreenState();
}

class _CronScreenState extends State<CronScreen> {
  bool _system = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  List<CronJob> _jobs = [];
  List<String> _userLines = [];

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_system) {
        _jobs = await session.loadSystemCron();
      } else {
        final result = await session.loadUserCron();
        _jobs = result.jobs;
        _userLines = result.lines;
      }
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveUserLines(List<String> lines) async {
    setState(() => _busy = true);
    try {
      await session.saveUserCrontab(lines);
      final reloaded = await session.loadUserCron();
      _jobs = reloaded.jobs;
      _userLines = reloaded.lines;
      if (mounted) showSuccess(context, 'Crontab gespeichert.');
    } catch (e) {
      if (mounted) showError(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(CronJob job) async {
    if (_system) return;
    final lines = List<String>.from(_userLines);
    if (job.lineIndex < 0 || job.lineIndex >= lines.length) return;
    final original = lines[job.lineIndex];
    lines[job.lineIndex] = job.active
        ? '# ${original.trim()}'
        : original.trim().replaceFirst('#', '').trim();
    await _saveUserLines(lines);
  }

  Future<void> _delete(CronJob job) async {
    if (_system) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cron-Job löschen?'),
        content: Text('${job.schedule}\n${job.command}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final lines = List<String>.from(_userLines)..removeAt(job.lineIndex);
    await _saveUserLines(lines);
  }

  Future<void> _edit(CronJob? job) async {
    final scheduleController = TextEditingController(
      text: job?.schedule ?? '0 3 * * *',
    );
    final commandController = TextEditingController(text: job?.command ?? '');
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(job == null ? 'Neue Aufgabe' : 'Aufgabe bearbeiten'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: scheduleController,
                decoration: const InputDecoration(
                  labelText: 'Zeitplan (Cron-Ausdruck)',
                  hintText: 'Minute Stunde Tag Monat Wochentag',
                ),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: commandController,
                decoration: const InputDecoration(
                  labelText: 'Befehl',
                  hintText: '/usr/bin/script.sh oder Befehl …',
                ),
                style: const TextStyle(fontFamily: 'monospace'),
                minLines: 2,
                maxLines: 4,
              ),
              const SizedBox(height: 10),
              const Text(
                'Beispiele: „*/15 * * * *“ alle 15 Min., '
                '„0 3 * * *“ täglich um 03:00, '
                '„0 9 * * 1“ montags um 09:00.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () {
              final schedule = scheduleController.text.trim();
              final command = commandController.text.trim();
              if (schedule.isEmpty || command.isEmpty) return;
              Navigator.of(context).pop((schedule, command));
            },
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    scheduleController.dispose();
    commandController.dispose();
    if (result == null || _system) return;
    final lines = List<String>.from(_userLines);
    final newLine = '${result.$1} ${result.$2}';
    if (job == null) {
      lines.add(newLine);
    } else {
      lines[job.lineIndex] = newLine;
    }
    await _saveUserLines(lines);
  }

  Future<void> _runNow(CronJob job) async {
    setState(() => _busy = true);
    try {
      await session.runCronCommandNow(job.command);
      if (mounted) {
        showSuccess(context, 'Befehl wurde ausgeführt: ${job.command}');
      }
    } catch (e) {
      if (mounted) showError(context, 'Ausführung fehlgeschlagen: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.person_outline),
                  label: Text('Benutzer-Crontab'),
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.settings_outlined),
                  label: Text('System'),
                ),
              ],
              selected: {_system},
              onSelectionChanged: (s) {
                setState(() => _system = s.first);
                _load();
              },
            ),
            const SizedBox(height: 8),
            Text(
              _system
                  ? 'Systemaufgaben aus /etc/crontab und /etc/cron.d (schreibgeschützt). '
                        'Manuelles Auslösen ist möglich.'
                  : 'Deine Aufgaben aus „crontab -l“. Änderungen werden direkt auf dem Pi gespeichert.',
              style: TextStyle(color: scheme.onSurfaceVariant),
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
                        'Aufgaben konnten nicht geladen werden:\n$_error',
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
            else if (_jobs.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    _system ? 'Keine System-Cron-Jobs gefunden.' : 'Keine geplanten Aufgaben. Mit „+“ eine neue Aufgabe anlegen.',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              )
            else
              for (final job in _jobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      leading: Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          job.active ? Icons.schedule_outlined : Icons.schedule,
                          color: job.active
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      title: Text(
                        job.command,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          decoration: job.active
                              ? TextDecoration.none
                              : TextDecoration.lineThrough,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(job.humanSchedule),
                            Text(
                              job.schedule,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Jetzt ausführen',
                            icon: const Icon(Icons.play_arrow),
                            onPressed: _busy ? null : () => _runNow(job),
                          ),
                          if (!_system) ...[
                            Switch(
                              value: job.active,
                              onChanged: _busy ? null : (_) => _toggle(job),
                            ),
                            PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'edit') _edit(job);
                                if (v == 'delete') _delete(job);
                              },
                              itemBuilder: (context) => const [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: ListTile(
                                    leading: Icon(Icons.edit_outlined),
                                    title: Text('Bearbeiten'),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: ListTile(
                                    leading: Icon(Icons.delete_outline),
                                    title: Text('Löschen'),
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
