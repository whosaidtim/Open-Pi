import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pi_session.dart';

class _TermSession {
  _TermSession(this.id);
  final int id;
  SSHSession? ssh;
  StreamSubscription<Uint8List>? sub;
  String output = '';
  bool ready = false;
  String? error;
}

class TerminalScreen extends StatefulWidget {
  const TerminalScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final List<_TermSession> _sessions = [];
  int _active = 0;
  int _nextId = 1;

  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();

  List<String> _history = [];
  List<String> _favorites = [];
  int _historyCursor = -1;

  bool _ctrlArmed = false;
  int _cols = 100;
  int _rows = 30;

  PiSession get session => widget.session;
  _TermSession get _current => _sessions[_active];

  @override
  void initState() {
    super.initState();
    _loadStoredCommands();
    final first = _TermSession(_nextId++);
    _sessions.add(first);
    _open(first);
  }

  @override
  void dispose() {
    for (final s in _sessions) {
      s.sub?.cancel();
      try {
        s.ssh?.stdin.close();
      } catch (_) {}
    }
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadStoredCommands() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _history = prefs.getStringList('terminal_history') ?? [];
        _favorites = prefs.getStringList('terminal_favorites') ?? [];
      });
    } catch (_) {}
  }

  Future<void> _saveCommands() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('terminal_history', _history);
      await prefs.setStringList('terminal_favorites', _favorites);
    } catch (_) {}
  }

  Future<void> _open(_TermSession term) async {
    setState(() {
      term.error = null;
      term.ready = false;
    });
    try {
      final ssh = await session.openShell(width: _cols, height: _rows);
      term.ssh = ssh;
      term.sub = ssh.stdout.listen(
        (data) => _append(term, utf8.decode(data, allowMalformed: true)),
        onError: (Object e) => _fail(term, '$e'),
        onDone: () {
          if (mounted && term.ready) {
            setState(() {
              term.ready = false;
              term.error = 'Shell-Verbindung beendet.';
            });
          }
        },
      );
      if (mounted) setState(() => term.ready = true);
      _inputFocus.requestFocus();
    } catch (e) {
      _fail(term, e.toString());
    }
  }

  void _fail(_TermSession term, String message) {
    if (!mounted) return;
    setState(() {
      term.ready = false;
      term.error = message;
    });
  }

  void _append(_TermSession term, String raw) {
    var text = stripAnsi(raw).replaceAll('\r\n', '\n');
    // Einzelne \r (Fortschrittsanzeigen): nur das Segment nach dem letzten
    // \r in der aktuellen Zeile behalten.
    if (text.contains('\r')) {
      final lastNewline = term.output.lastIndexOf('\n');
      final afterCr = text.substring(text.lastIndexOf('\r') + 1);
      term.output =
          (lastNewline >= 0 ? term.output.substring(0, lastNewline + 1) : '') +
          afterCr;
    } else {
      term.output += text;
    }
    if (term.output.length > 120000) {
      term.output = term.output.substring(term.output.length - 120000);
    }
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _writeBytes(List<int> bytes) {
    final ssh = _current.ssh;
    if (ssh == null || !_current.ready) return;
    ssh.write(Uint8List.fromList(bytes));
  }

  void _sendInput() {
    final text = _input.text;
    if (text.isEmpty) {
      _writeBytes([13]);
      return;
    }
    _writeBytes(utf8.encode('$text\r'));
    _recordHistory(text);
    _input.clear();
    _historyCursor = -1;
  }

  void _recordHistory(String command) {
    if (_history.isEmpty || _history.last != command) {
      _history.add(command);
      if (_history.length > 200) {
        _history.removeRange(0, _history.length - 200);
      }
    }
    _saveCommands();
  }

  void _toggleFavorite() {
    final command = _input.text.trim();
    if (command.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Zuerst einen Befehl eingeben, dann mit dem Stern speichern.',
          ),
        ),
      );
      return;
    }
    setState(() {
      if (_favorites.contains(command)) {
        _favorites.remove(command);
      } else {
        _favorites.add(command);
      }
    });
    _saveCommands();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _favorites.contains(command)
              ? 'Als Favorit gespeichert.'
              : 'Favorit entfernt.',
        ),
      ),
    );
  }

  void _insertCommand(String command) {
    _input.value = TextEditingValue(
      text: command,
      selection: TextSelection.fromPosition(
        TextPosition(offset: command.length),
      ),
    );
    _inputFocus.requestFocus();
  }

  void _showCommandList({
    required String title,
    required List<String> commands,
    required void Function(String) onDelete,
    required VoidCallback onClear,
    String emptyHint = 'Keine Einträge.',
  }) {
    var query = '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final filtered = commands
                .where((c) => c.toLowerCase().contains(query.toLowerCase()))
                .toList()
                .reversed
                .toList();
            return SizedBox(
              height: MediaQuery.of(context).size.height * 0.78,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (commands.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              onClear();
                              setSheetState(() {});
                            },
                            child: const Text('Leeren'),
                          ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: 'Befehle durchsuchen …',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) => setSheetState(() => query = v),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(child: Text(emptyHint))
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (context, i) {
                              final command = filtered[i];
                              return ListTile(
                                leading: const Icon(Icons.terminal_outlined),
                                title: Text(
                                  command,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  tooltip: 'Eintrag löschen',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () {
                                    onDelete(command);
                                    setSheetState(() {});
                                  },
                                ),
                                onTap: () {
                                  Navigator.of(context).pop();
                                  _insertCommand(command);
                                },
                                onLongPress: () {
                                  Navigator.of(context).pop();
                                  _insertCommand(command);
                                  _sendInput();
                                },
                              );
                            },
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                    child: Text(
                      'Tippen übernimmt den Befehl in die Eingabe. Lange drücken führt ihn direkt aus.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _closeSession(_TermSession term) async {
    await term.sub?.cancel();
    try {
      await term.ssh?.stdin.close();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      final index = _sessions.indexOf(term);
      _sessions.remove(term);
      if (_sessions.isEmpty) {
        final fresh = _TermSession(_nextId++);
        _sessions.add(fresh);
        _active = 0;
        _open(fresh);
      } else if (_active >= _sessions.length) {
        _active = _sessions.length - 1;
      } else if (index < _active) {
        _active--;
      }
    });
  }

  void _measureAndResize(BoxConstraints constraints) {
    final cols = (constraints.maxWidth / 7.2).floor().clamp(40, 400);
    final rows = (constraints.maxHeight / 17).floor().clamp(10, 200);
    if (cols != _cols || rows != _rows) {
      _cols = cols;
      _rows = rows;
      for (final s in _sessions) {
        try {
          s.ssh?.resizeTerminal(cols, rows);
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final term = _current;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < _sessions.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('Terminal ${i + 1}'),
                                selected: i == _active,
                                onSelected: (_) => setState(() => _active = i),
                              ),
                            ),
                          IconButton.filledTonal(
                            tooltip: 'Neues Terminal',
                            icon: const Icon(Icons.add),
                            onPressed: () {
                              final fresh = _TermSession(_nextId++);
                              setState(() {
                                _sessions.add(fresh);
                                _active = _sessions.length - 1;
                              });
                              _open(fresh);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Terminal schließen',
                    icon: const Icon(Icons.close),
                    onPressed: () => _closeSession(term),
                  ),
                  IconButton(
                    tooltip: 'Erneut verbinden',
                    icon: const Icon(Icons.refresh),
                    onPressed: () => _open(term),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _measureAndResize(constraints),
                    );
                    return Container(
                      decoration: BoxDecoration(
                        color: Colors.black,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: _inputFocus.requestFocus,
                              child: SingleChildScrollView(
                                controller: _scroll,
                                padding: const EdgeInsets.all(16),
                                child: term.error != null && term.output.isEmpty
                                    ? Text(
                                        term.error!,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 13,
                                          color: Color(0xFFFF8A80),
                                          height: 1.45,
                                        ),
                                      )
                                    : SelectableText(
                                        term.output.isEmpty
                                            ? 'Verbinde per SSH …'
                                            : term.output,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 13,
                                          color: Color(0xFFECEFF1),
                                          height: 1.45,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                          if (term.error != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      term.error!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFFF8A80),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _open(term),
                                    child: const Text('Wiederholen'),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _input,
                focusNode: _inputFocus,
                style: const TextStyle(fontFamily: 'monospace'),
                decoration: InputDecoration(
                  hintText:
                      'Befehl an ${session.activeProfile?.username ?? 'pi'}@${session.activeProfile?.host ?? 'Pi'} senden … (↑/↓ für Verlauf)',
                  prefixIcon: const Icon(Icons.terminal_outlined),
                  suffixIcon: IconButton(
                    tooltip: 'Ausführen',
                    icon: const Icon(Icons.play_arrow),
                    onPressed: _sendInput,
                  ),
                ),
                onSubmitted: (_) => _sendInput(),
                onChanged: (value) {
                  if (_ctrlArmed && value.isNotEmpty) {
                    final code = value.codeUnitAt(0) & 0x1F;
                    _writeBytes([code]);
                    _input.clear();
                    setState(() => _ctrlArmed = false);
                  }
                },
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _extraKey('esc', onPressed: () => _writeBytes([0x1B])),
                  _extraKey(
                    'tab',
                    onPressed: () {
                      final text = _input.text;
                      final selection = _input.selection;
                      final edited = text.replaceRange(
                        selection.start < 0 ? text.length : selection.start,
                        selection.end < 0 ? text.length : selection.end,
                        '\t',
                      );
                      _input.value = TextEditingValue(
                        text: edited,
                        selection: TextSelection.collapsed(
                          offset:
                              (selection.start < 0
                                  ? text.length
                                  : selection.start) +
                              1,
                        ),
                      );
                      _inputFocus.requestFocus();
                    },
                  ),
                  _extraKey(
                    'ctrl',
                    filled: _ctrlArmed,
                    onPressed: () {
                      setState(() => _ctrlArmed = !_ctrlArmed);
                      _inputFocus.requestFocus();
                    },
                  ),
                  _extraKey('ctrl+c', onPressed: () => _writeBytes([0x03])),
                  _extraKey(
                    '↑',
                    onPressed: () {
                      if (_input.text.isEmpty) {
                        _writeBytes([0x1B, 0x5B, 0x41]);
                      } else if (_history.isNotEmpty) {
                        final next = _historyCursor < 0
                            ? _history.length - 1
                            : (_historyCursor - 1).clamp(
                                0,
                                _history.length - 1,
                              );
                        setState(() => _historyCursor = next);
                        _insertCommand(_history[next]);
                      }
                    },
                  ),
                  _extraKey(
                    '↓',
                    onPressed: () {
                      if (_input.text.isEmpty) {
                        _writeBytes([0x1B, 0x5B, 0x42]);
                      } else if (_historyCursor >= 0) {
                        final next = _historyCursor + 1;
                        if (next >= _history.length) {
                          setState(() => _historyCursor = -1);
                          _input.clear();
                        } else {
                          setState(() => _historyCursor = next);
                          _insertCommand(_history[next]);
                        }
                      }
                    },
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Befehlsverlauf',
                    icon: const Icon(Icons.history),
                    onPressed: () => _showCommandList(
                      title: 'Befehlsverlauf',
                      commands: _history,
                      emptyHint: 'Noch keine Befehle. Ausgeführte Kommandos erscheinen hier.',
                      onDelete: (c) {
                        setState(() => _history.remove(c));
                        _saveCommands();
                      },
                      onClear: () {
                        setState(() => _history = []);
                        _saveCommands();
                      },
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Favoriten',
                    icon: Icon(
                      _favorites.contains(_input.text.trim())
                          ? Icons.star
                          : Icons.star_border,
                      color: scheme.primary,
                    ),
                    onPressed: () => _showCommandList(
                      title: 'Favoriten',
                      commands: _favorites,
                      emptyHint: 'Keine Favoriten. Befehl eingeben und Stern antippen.',
                      onDelete: (c) {
                        setState(() => _favorites.remove(c));
                        _saveCommands();
                      },
                      onClear: () {
                        setState(() => _favorites = []);
                        _saveCommands();
                      },
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Aktuellen Befehl als Favorit speichern',
                    icon: const Icon(Icons.star_outline),
                    onPressed: _toggleFavorite,
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Tastatur fokussieren',
                    icon: const Icon(Icons.keyboard_outlined),
                    onPressed: _inputFocus.requestFocus,
                  ),
                  if (_ctrlArmed)
                    Chip(
                      avatar: const Icon(Icons.keyboard_control_key, size: 16),
                      label: const Text('Ctrl aktiv'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _extraKey(
    String label, {
    required VoidCallback onPressed,
    bool filled = false,
  }) {
    return filled
        ? FilledButton.tonal(
            onPressed: onPressed,
            child: Text(label, style: const TextStyle(fontFamily: 'monospace')),
          )
        : OutlinedButton(
            onPressed: onPressed,
            child: Text(label, style: const TextStyle(fontFamily: 'monospace')),
          );
  }
}
