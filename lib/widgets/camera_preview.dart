import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../pi_session.dart';

/// Echte Kamera-Vorschau: Der Stream läuft auf dem Pi (rpicam-vid bei CSI
/// bzw. ffmpeg bei USB) nur auf dessen Loopback-Adresse und wird über
/// einen SSH-Tunnel hierher übertragen. Geparst werden einzelne
/// JPEG-Frames aus dem MJPEG-Strom.
class CameraPreview extends StatefulWidget {
  const CameraPreview({super.key, required this.session});

  final PiSession session;

  @override
  State<CameraPreview> createState() => _CameraPreviewState();
}

class _CameraPreviewState extends State<CameraPreview> {
  Socket? _socket;
  StreamSubscription<dynamic>? _sub;
  final List<int> _buffer = [];
  Uint8List? _frame;
  bool _busy = false;
  bool _running = false;
  String? _error;

  PiSession get session => widget.session;

  @override
  void dispose() {
    _sub?.cancel();
    _socket?.destroy();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final localPort = await session.startCameraStream();
      _socket?.destroy();
      final socket = await Socket.connect(
        '127.0.0.1',
        localPort,
        timeout: const Duration(seconds: 8),
      );
      _socket = socket;
      _buffer.clear();
      _sub = socket.listen(
        _onData,
        onError: (Object e) {
          if (mounted) {
            setState(() {
              _error = 'Stream-Verbindung unterbrochen: $e';
              _running = false;
            });
          }
        },
        onDone: () {
          if (mounted) setState(() => _running = false);
        },
      );
      if (mounted) setState(() => _running = true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _sub?.cancel();
      _socket?.destroy();
      _socket = null;
      await session.stopCameraStream();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _running = false;
          _frame = null;
        });
      }
    }
  }

  void _onData(dynamic data) {
    if (data is! List<int>) return;
    _buffer.addAll(data);
    // Frames suchen: SOI (FF D8) … EOI (FF D9)
    while (true) {
      final soi = _findPair(_buffer, 0xFF, 0xD8);
      if (soi < 0) {
        if (_buffer.length > 64 * 1024) _buffer.clear();
        break;
      }
      if (soi > 0) _buffer.removeRange(0, soi);
      final eoi = _findPair(_buffer, 0xFF, 0xD9);
      if (eoi < 0) {
        if (_buffer.length > 4 * 1024 * 1024) _buffer.removeAt(0);
        break;
      }
      final frameLength = eoi + 2;
      final frame = Uint8List.fromList(_buffer.sublist(0, frameLength));
      _buffer.removeRange(0, frameLength);
      if (mounted) setState(() => _frame = frame);
    }
  }

  int _findPair(List<int> bytes, int first, int second) {
    for (var i = 0; i + 1 < bytes.length; i++) {
      if (bytes[i] == first && bytes[i + 1] == second) return i;
    }
    return -1;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final source = session.activeProfile?.cameraSource ?? CameraSource.none;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.videocam_outlined,
                    color: scheme.onErrorContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kameravorschau',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        source == CameraSource.none
                            ? 'Keine Kamera eingestellt'
                            : '${source.label}'
                                  '${source == CameraSource.usb ? ' · ${session.activeProfile!.cameraDevice}' : ''}',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (_frame != null)
                  Chip(
                    avatar: Icon(Icons.circle, size: 10, color: scheme.error),
                    label: const Text('LIVE'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Container(
                  color: Colors.black,
                  child: _frame != null
                      ? Image.memory(
                          _frame!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        )
                      : Center(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.videocam_off_outlined,
                                  size: 44,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  source == CameraSource.none
                                      ? 'In den Einstellungen unter '
                                            '„Kamera“ eine Quelle wählen '
                                            '(CSI-Modul oder USB-Webcam).'
                                      : 'Noch kein Bild. Stream starten – '
                                            'der Pi sendet dann über SSH hierher.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || source == CameraSource.none
                        ? null
                        : (_running ? _stop : _start),
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : Icon(
                            _running ? Icons.stop_outlined : Icons.play_arrow,
                          ),
                    label: Text(_running ? 'Stream stoppen' : 'Stream starten'),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filledTonal(
                  tooltip: 'Neu starten',
                  onPressed: _busy
                      ? null
                      : () async {
                          await _stop();
                          await _start();
                        },
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Der Stream läuft nur auf dem Pi (Loopback) und wird per '
              'SSH-Tunnel übertragen – er ist nicht im Netz offen.',
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
