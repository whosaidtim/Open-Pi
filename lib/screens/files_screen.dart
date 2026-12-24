import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import '../pi_session.dart';
import '../widgets/formatting.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.session});

  final PiSession session;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  String? _path;
  List<FsEntry> _entries = [];
  bool _busy = false;
  String? _error;
  bool _showSearch = false;
  String _query = '';

  PiSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final home = await session.resolvedHome();
      await _load(home);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  Future<void> _load(String path) async {
    setState(() {
      _busy = true;
      _error = null;
      _path = path;
    });
    try {
      final entries = await session.listDirectory(path);
      if (mounted) {
        setState(() {
          _entries = entries;
          _busy = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Ordner konnte nicht gelesen werden:\n$e';
          _entries = [];
        });
      }
    }
  }

  String get _currentPath => _path ?? '/';

  String? get _parentPath {
    final path = _currentPath;
    if (path == '/') return null;
    final idx = path.lastIndexOf('/');
    return idx <= 0 ? '/' : path.substring(0, idx);
  }

  List<(String label, String path)> get _segments {
    final path = _currentPath;
    final segments = <(String, String)>[('/', '/')];
    var cumulative = '';
    for (final part in path.split('/')) {
      if (part.isEmpty) continue;
      cumulative = '$cumulative/$part';
      segments.add((part, cumulative));
    }
    return segments;
  }

  Future<void> _create(bool folder) async {
    final name = await _textDialog(
      title: folder ? 'Neuer Ordner' : 'Neue Datei',
      label: 'Name',
      initial: folder ? 'Neuer Ordner' : 'notiz.txt',
      confirm: 'Erstellen',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      if (folder) {
        await session.createFolder(_currentPath, name.trim());
      } else {
        await session.createFile(_currentPath, name.trim());
      }
      await _load(_currentPath);
      if (mounted) showSuccess(context, '„${name.trim()}“ erstellt.');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, '$e');
      }
    }
  }

  Future<String?> _textDialog({
    required String title,
    required String label,
    required String initial,
    required String confirm,
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(confirm),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _upload() async {
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked.isEmpty || !mounted) return;
    final file = picked.first;
    setState(() => _busy = true);
    try {
      await session.uploadStream(
        PiSession.joinPath(_currentPath, file.name),
        file.readAsByteStream(),
      );
      await _load(_currentPath);
      if (mounted) showSuccess(context, '„${file.name}“ hochgeladen.');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, 'Upload fehlgeschlagen: $e');
      }
    }
  }

  Future<void> _download(FsEntry entry) async {
    final source = PiSession.joinPath(_currentPath, entry.name);
    setState(() => _busy = true);
    try {
      String savedLabel;
      if (FilePicker.supportsSaveFileFromStream) {
        final uri = await FilePicker.saveFileFromStream(
          fileName: entry.name,
          dialogTitle: 'Datei speichern',
          data: session.downloadStream(source),
        );
        if (uri == null) {
          if (mounted) setState(() => _busy = false);
          return; // Abbruch im Dialog
        }
        savedLabel = uri.toString();
      } else {
        final targetPath = await _defaultDownloadPath(entry.name);
        await session.downloadToFile(source, File(targetPath));
        savedLabel = targetPath;
      }
      if (mounted) {
        setState(() => _busy = false);
        showSuccess(context, 'Gespeichert unter: $savedLabel');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, 'Download fehlgeschlagen: $e');
      }
    }
  }

  Future<String> _defaultDownloadPath(String name) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/downloads');
    await dir.create(recursive: true);
    return '${dir.path}/$name';
  }

  Future<void> _openEntrySheet(FsEntry entry) async {
    final fullPath = PiSession.joinPath(_currentPath, entry.name);
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  entry.isFolder
                      ? Icons.folder_outlined
                      : Icons.description_outlined,
                  color: entry.isFolder
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        fullPath,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              entry.isFolder
                  ? 'Ordner · geändert ${formatDateTime(entry.modified)}'
                  : 'Datei · ${formatBytes(entry.sizeBytes)} · geändert ${formatDateTime(entry.modified)}',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            if (!entry.isFolder) ...[
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Bearbeiten / Vorschau'),
                onTap: () {
                  Navigator.of(context).pop();
                  Navigator.of(this.context).push(
                    MaterialPageRoute(
                      builder: (_) => TextEditorPage(
                        session: session,
                        path: fullPath,
                        name: entry.name,
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('Herunterladen'),
                onTap: () {
                  Navigator.of(context).pop();
                  _download(entry);
                },
              ),
            ],
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Kopieren (Zielpfad)'),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                Navigator.of(context).pop();
                final suffix = entry.isFolder ? '-Kopie' : ' (Kopie)';
                final dot = entry.name.lastIndexOf('.');
                final copyName = (!entry.isFolder && dot > 0)
                    ? '${entry.name.substring(0, dot)}$suffix${entry.name.substring(dot)}'
                    : '${entry.name}$suffix';
                final dest = await _textDialog(
                  title: 'Kopieren nach',
                  label: 'Zielpfad',
                  initial: PiSession.joinPath(_currentPath, copyName),
                  confirm: 'Kopieren',
                );
                if (dest == null || dest.trim().isEmpty || !mounted) return;
                setState(() => _busy = true);
                try {
                  await session.copyEntry(fullPath, dest.trim());
                  await _load(_currentPath);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Kopie erstellt.')),
                  );
                } catch (e) {
                  if (mounted) setState(() => _busy = false);
                  messenger.showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_move_outlined),
              title: const Text('Verschieben / Umbenennen'),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                Navigator.of(context).pop();
                final dest = await _textDialog(
                  title: 'Verschieben nach',
                  label: 'Neuer Pfad',
                  initial: fullPath,
                  confirm: 'Verschieben',
                );
                if (dest == null || dest.trim().isEmpty || !mounted) return;
                setState(() => _busy = true);
                try {
                  await session.renameEntry(fullPath, dest.trim());
                  await _load(_currentPath);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Verschoben.')),
                  );
                } catch (e) {
                  if (mounted) setState(() => _busy = false);
                  messenger.showSnackBar(SnackBar(content: Text('$e')));
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: scheme.error),
              title: Text('Löschen', style: TextStyle(color: scheme.error)),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                Navigator.of(context).pop();
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('„${entry.name}“ löschen?'),
                    content: Text(
                      entry.isFolder
                          ? 'Nur leere Ordner können gelöscht werden. Der Ordner und sein Inhalt werden geprüft.'
                          : 'Die Datei wird endgültig gelöscht.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('Abbrechen'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: scheme.error,
                        ),
                        onPressed: () => Navigator.of(context).pop(true),
                        child: const Text('Löschen'),
                      ),
                    ],
                  ),
                );
                if (ok != true || !mounted) return;
                setState(() => _busy = true);
                try {
                  await session.deleteEntry(entry, _currentPath);
                  await _load(_currentPath);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Gelöscht.')),
                  );
                } catch (e) {
                  if (mounted) setState(() => _busy = false);
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        e.toString().contains('Permission') ||
                                e.toString().contains('failure')
                            ? 'Löschen fehlgeschlagen. Bei Ordnern muss der Ordner leer sein; '
                                  'evtl. fehlen Rechte für diesen Pfad.'
                            : '$e',
                      ),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _entries
        .where(
          (e) =>
              _query.isEmpty ||
              e.name.toLowerCase().contains(_query.toLowerCase()),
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
                IconButton.filledTonal(
                  tooltip: _parentPath == null
                      ? 'Oberstes Verzeichnis'
                      : 'Ein Ordner zurück',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _parentPath == null || _busy
                      ? null
                      : () => _load(_parentPath!),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: 'Neu / Hochladen',
                  icon: const Icon(Icons.add),
                  onSelected: (v) {
                    if (v == 'folder') _create(true);
                    if (v == 'file') _create(false);
                    if (v == 'upload') _upload();
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'folder',
                      child: ListTile(
                        leading: Icon(Icons.create_new_folder_outlined),
                        title: Text('Neuer Ordner'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'file',
                      child: ListTile(
                        leading: Icon(Icons.note_add_outlined),
                        title: Text('Neue Datei'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'upload',
                      child: ListTile(
                        leading: Icon(Icons.upload_outlined),
                        title: Text('Datei hochladen'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                IconButton.filledTonal(
                  tooltip: _showSearch ? 'Suche schließen' : 'Suchen',
                  icon: Icon(_showSearch ? Icons.close : Icons.search),
                  onPressed: () {
                    setState(() {
                      _showSearch = !_showSearch;
                      if (!_showSearch) _query = '';
                    });
                  },
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Aktualisieren',
                  icon: const Icon(Icons.refresh),
                  onPressed: _busy ? null : () => _load(_currentPath),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_showSearch) ...[
              TextField(
                decoration: const InputDecoration(
                  hintText: 'In diesem Ordner suchen …',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < _segments.length; i++) ...[
                      if (i > 0)
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      TextButton(
                        onPressed: () => _load(_segments[i].$2),
                        style: TextButton.styleFrom(
                          foregroundColor: _segments[i].$2 == _currentPath
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                          textStyle: TextStyle(
                            fontWeight: _segments[i].$2 == _currentPath
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        child: Text(
                          _segments[i].$1,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Übertragung per SSH (SFTP/SCP) · ${visible.length} Einträge',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            if (_busy && _entries.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(36),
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
                        _error!,
                        style: TextStyle(color: scheme.onErrorContainer),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => _load(_currentPath),
                        child: const Text('Erneut versuchen'),
                      ),
                    ],
                  ),
                ),
              )
            else if (visible.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _query.isEmpty
                        ? 'Dieser Ordner ist leer.'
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
                        leading: Icon(
                          visible[i].isFolder
                              ? Icons.folder_outlined
                              : Icons.description_outlined,
                          color: visible[i].isFolder
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        title: Text(visible[i].name),
                        subtitle: Text(
                          visible[i].isFolder
                              ? '${formatDateTime(visible[i].modified)} · Ordner'
                              : '${formatDateTime(visible[i].modified)} · ${formatBytes(visible[i].sizeBytes)}'
                                    '${visible[i].isLink ? ' · Link' : ''}',
                        ),
                        trailing: Icon(
                          visible[i].isFolder
                              ? Icons.chevron_right
                              : Icons.more_horiz,
                          color: scheme.onSurfaceVariant,
                        ),
                        onTap: () {
                          if (visible[i].isFolder) {
                            _load(
                              PiSession.joinPath(_currentPath, visible[i].name),
                            );
                          } else {
                            _openEntrySheet(visible[i]);
                          }
                        },
                        onLongPress: () => _openEntrySheet(visible[i]),
                      ),
                    ],
                  ],
                ),
              ),
            if (_busy && _entries.isNotEmpty) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }
}

/// Einfacher Text-Editor über SFTP (Vorschau + Speichern).
class TextEditorPage extends StatefulWidget {
  const TextEditorPage({
    super.key,
    required this.session,
    required this.path,
    required this.name,
  });

  final PiSession session;
  final String path;
  final String name;

  @override
  State<TextEditorPage> createState() => _TextEditorPageState();
}

class _TextEditorPageState extends State<TextEditorPage> {
  final _controller = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _isText = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final content = await widget.session.readTextFile(
        widget.path,
        maxBytes: 2 * 1024 * 1024,
      );
      final looksBinary = content.contains('\u0000');
      if (!mounted) return;
      setState(() {
        _controller.text = content;
        _isText = !looksBinary;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
          _isText = false;
        });
      }
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.session.writeTextFile(widget.path, _controller.text);
      if (mounted) {
        setState(() => _saving = false);
        showSuccess(context, 'Gespeichert.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, 'Speichern fehlgeschlagen: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name),
        actions: [
          if (_isText && !_loading)
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Speichern'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Datei konnte nicht geöffnet werden:\n$_error',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : !_isText
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Diese Datei ist keine Textdatei (Binärinhalt erkannt). '
                  'Zum Übertragen „Herunterladen“ im Datei-Menü nutzen.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _controller,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.5,
                ),
                decoration: const InputDecoration(
                  hintText: 'Dateiinhalt …',
                  alignLabelWithHint: true,
                ),
              ),
            ),
    );
  }
}
