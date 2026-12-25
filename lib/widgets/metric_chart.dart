import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Interaktives Linien-Diagramm (Fläche, Linie, Raster, Achsen) ohne
/// Zusatzpakete.
///
/// Bedienung:
/// - Mausrad oder Pinch zoomt um den Zeiger; +/−-Buttons oben rechts
///   zoomen um die Mitte, der Zurücksetzen-Button zeigt wieder alles.
/// - Ziehen mit der Maus (gezoomt) bzw. zwei Finger verschiebt den
///   Ausschnitt; die kleine Scrollbar unten lässt sich ebenfalls ziehen.
/// - Hover, Tippen oder mit dem Finger über das Diagramm streichen zeigt
///   eine Hilfslinie mit exaktem Wert und Zeitpunkt.
class MetricChart extends StatefulWidget {
  const MetricChart({
    super.key,
    required this.values,
    required this.color,
    this.height = 180,
    this.dark = false,
    this.times,
    this.valueFormatter,
    this.timeFormatter,
  });

  final List<double> values;
  final Color color;
  final double height;
  final bool dark;

  /// Zeitstempel parallel zu [values] – für Tooltip und X-Beschriftung.
  final List<DateTime>? times;

  /// Formatiert den Wert im Tooltip (z. B. „49 °C“).
  final String Function(double value)? valueFormatter;

  /// Formatiert eine Zeit (Standard: HH:mm:ss).
  final String Function(DateTime time)? timeFormatter;

  @override
  State<MetricChart> createState() => _MetricChartState();
}

class _MetricChartState extends State<MetricChart> {
  static const double _leftPad = 44.0;
  static const double _rightPad = 12.0;

  double _zoom = 1.0;
  double _windowStart = 0.0;
  int? _focusIndex;
  PointerDeviceKind _lastKind = PointerDeviceKind.touch;
  bool _draggingScrollbar = false;

  // Startwerte einer laufenden Zoom-/Pan-Geste.
  double _startZoom = 1.0;
  double _startWindowStart = 0.0;
  double _startFocalFrac = 0.5;

  int get _n => widget.values.length;

  double get _maxZoom => _n <= 4 ? 1.0 : _n / 4.0;

  double get _visibleCount {
    if (_n <= 2) return math.max(1, _n).toDouble();
    return math.max(2.0, _n / _zoom);
  }

  void _normalize() {
    _zoom = _zoom.clamp(1.0, math.max(1.0, _maxZoom)).toDouble();
    final maxStart = math.max(0.0, _n - _visibleCount);
    _windowStart = _windowStart.clamp(0.0, maxStart).toDouble();
    if (_n == 0) {
      _focusIndex = null;
    } else if (_focusIndex != null &&
        (_focusIndex! < 0 || _focusIndex! >= _n)) {
      _focusIndex = null;
    }
  }

  @override
  void didUpdateWidget(covariant MetricChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldN = oldWidget.values.length;
    final newN = widget.values.length;
    if (newN == oldN) return;
    final oldVis = oldN <= 2
        ? oldN.toDouble()
        : math.max(2.0, oldN / math.max(1.0, _zoom));
    final wasAtEnd = oldN > 0 && _windowStart + oldVis >= oldN - 0.5;
    _normalize();
    // Wer am rechten Rand war (Live-Ansicht), bleibt dort – auch gezoomt.
    if (wasAtEnd && _zoom > 1.001 && newN > 0) {
      _windowStart = math.max(0.0, newN - _visibleCount);
    }
    if (_focusIndex != null && _focusIndex! >= newN) _focusIndex = null;
  }

  double _plotWidth(double width) =>
      math.max(1.0, width - _leftPad - _rightPad);

  int? _indexAt(double dx, double width) {
    if (_n == 0) return null;
    final plotW = _plotWidth(width);
    final frac = ((dx - _leftPad) / plotW).clamp(0.0, 1.0);
    final vis = _visibleCount;
    final lo = _windowStart.ceil().clamp(0, _n - 1);
    final hi = (_windowStart + vis).floor().clamp(0, _n - 1);
    final raw = (_windowStart + frac * vis).round();
    return raw.clamp(lo, hi).clamp(0, _n - 1);
  }

  void _setFocusAt(double dx, double width) {
    final idx = _indexAt(dx, width);
    if (idx == null) return;
    setState(() => _focusIndex = idx);
  }

  void _zoomAt(double focalFrac, double targetZoom) {
    if (_n < 3) return;
    final newZoom = targetZoom.clamp(1.0, _maxZoom).toDouble();
    final newVis = math.max(2.0, _n / newZoom);
    final anchor = _windowStart + focalFrac * _visibleCount;
    var newStart = anchor - focalFrac * newVis;
    newStart = newStart.clamp(0.0, math.max(0.0, _n - newVis)).toDouble();
    setState(() {
      _zoom = newZoom;
      _windowStart = newStart;
      _focusIndex = null;
    });
  }

  void _panByPixels(double dx, double width) {
    if (_zoom <= 1.001) return;
    final plotW = _plotWidth(width);
    final delta = dx / plotW * _visibleCount;
    setState(() {
      _windowStart = (_windowStart - delta)
          .clamp(0.0, math.max(0.0, _n - _visibleCount))
          .toDouble();
    });
  }

  void _resetZoom() {
    setState(() {
      _zoom = 1.0;
      _windowStart = 0.0;
      _focusIndex = null;
    });
  }

  bool _isOnScrollbar(Offset local, double width, double height) {
    if (_zoom <= 1.001) return false;
    return local.dy >= height - 16 &&
        local.dx >= _leftPad - 10 &&
        local.dx <= width - _rightPad + 10;
  }

  void _dragScrollbar(double dx, double width) {
    if (_zoom <= 1.001) return;
    final plotW = _plotWidth(width);
    final frac = ((dx - _leftPad) / plotW).clamp(0.0, 1.0);
    final newStart = frac * _n - _visibleCount / 2;
    setState(() {
      _windowStart = newStart
          .clamp(0.0, math.max(0.0, _n - _visibleCount))
          .toDouble();
      _focusIndex = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    _normalize();
    final scheme = Theme.of(context).colorScheme;
    final dark = widget.dark;
    final buttonBg = dark
        ? Colors.white.withValues(alpha: 0.14)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.92);
    final buttonFg = dark ? Colors.white : scheme.onSurfaceVariant;
    final canZoom = _n >= 3 && _maxZoom > 1.001;
    final zoomed = _zoom > 1.001;

    Widget zoomButton(IconData icon, String tooltip, VoidCallback? onPressed) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        style: IconButton.styleFrom(
          backgroundColor: buttonBg,
          foregroundColor: buttonFg,
          disabledForegroundColor: buttonFg.withValues(alpha: 0.35),
          minimumSize: const Size(28, 28),
          maximumSize: const Size(28, 28),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Listener(
            onPointerDown: (event) {
              _lastKind = event.kind;
              _draggingScrollbar = _isOnScrollbar(
                event.localPosition,
                width,
                widget.height,
              );
              if (_draggingScrollbar) {
                _dragScrollbar(event.localPosition.dx, width);
              }
            },
            onPointerMove: (event) {
              if (_draggingScrollbar) {
                _dragScrollbar(event.localPosition.dx, width);
              }
            },
            onPointerUp: (_) => _draggingScrollbar = false,
            onPointerCancel: (_) => _draggingScrollbar = false,
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent || !canZoom) return;
              final local = event.localPosition;
              // Vertikales Rad zoomt um den Mauszeiger, horizontales
              // Scrollen (Trackpad) verschiebt den Ausschnitt.
              if (event.scrollDelta.dy.abs() >= event.scrollDelta.dx.abs()) {
                final focal = ((local.dx - _leftPad) / _plotWidth(width)).clamp(
                  0.0,
                  1.0,
                );
                final factor = math.exp(-event.scrollDelta.dy * 0.0018);
                _zoomAt(focal, _zoom * factor);
              } else {
                _panByPixels(-event.scrollDelta.dx, width);
              }
            },
            child: MouseRegion(
              onHover: (event) {
                if (_n == 0) return;
                final idx = _indexAt(event.localPosition.dx, width);
                if (idx != _focusIndex) setState(() => _focusIndex = idx);
              },
              onExit: (_) {
                if (_focusIndex != null &&
                    _lastKind == PointerDeviceKind.mouse) {
                  setState(() => _focusIndex = null);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  if (_draggingScrollbar) return;
                  _setFocusAt(d.localPosition.dx, width);
                },
                onScaleStart: (d) {
                  _startZoom = _zoom;
                  _startWindowStart = _windowStart;
                  final plotW = _plotWidth(width);
                  _startFocalFrac = ((d.localFocalPoint.dx - _leftPad) / plotW)
                      .clamp(0.0, 1.0);
                },
                onScaleUpdate: (d) {
                  if (_n < 2 || _draggingScrollbar) return;
                  if (d.pointerCount >= 2) {
                    // Pinch-Zoom mit gleichzeitigem Verschieben.
                    if (_n < 3) return;
                    final maxZ = math.max(1.0, _maxZoom);
                    final newZoom = (_startZoom * d.scale)
                        .clamp(1.0, maxZ)
                        .toDouble();
                    final newVis = math.max(2.0, _n / newZoom);
                    final startVis = _startZoom <= 0
                        ? _n.toDouble()
                        : math.max(
                            2.0,
                            math.min(_n.toDouble(), _n / _startZoom),
                          );
                    final anchor =
                        _startWindowStart + _startFocalFrac * startVis;
                    final plotW = _plotWidth(width);
                    final focalNow = ((d.localFocalPoint.dx - _leftPad) / plotW)
                        .clamp(0.0, 1.0);
                    var newStart = anchor - focalNow * newVis;
                    newStart = newStart
                        .clamp(0.0, math.max(0.0, _n - newVis))
                        .toDouble();
                    setState(() {
                      _zoom = newZoom;
                      _windowStart = newStart;
                      _focusIndex = null;
                    });
                  } else if (_lastKind == PointerDeviceKind.mouse) {
                    // Maus: Ziehen verschiebt den gezoomten Ausschnitt.
                    if (_zoom > 1.001) {
                      _panByPixels(d.focalPointDelta.dx, width);
                    }
                  } else {
                    // Finger: über das Diagramm streichen liest Werte ab.
                    _setFocusAt(d.localFocalPoint.dx, width);
                  }
                },
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _ChartPainter(
                          values: widget.values,
                          times: widget.times,
                          color: widget.color,
                          dark: dark,
                          zoom: _zoom,
                          windowStart: _windowStart,
                          visibleCount: _visibleCount,
                          focusIndex: _focusIndex,
                          valueFormatter:
                              widget.valueFormatter ?? _defaultValueFormat,
                          timeFormatter:
                              widget.timeFormatter ?? _defaultTimeFormat,
                          tooltipBg: dark
                              ? Colors.black.withValues(alpha: 0.86)
                              : scheme.inverseSurface,
                          tooltipFg: dark
                              ? Colors.white
                              : scheme.onInverseSurface,
                        ),
                      ),
                    ),
                    if (canZoom)
                      Positioned(
                        top: 0,
                        right: 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            zoomButton(
                              Icons.remove,
                              'Verkleinern',
                              zoomed ? () => _zoomAt(0.5, _zoom / 1.6) : null,
                            ),
                            const SizedBox(width: 4),
                            zoomButton(
                              Icons.add,
                              'Vergrößern',
                              _zoom < _maxZoom - 0.001
                                  ? () => _zoomAt(0.5, _zoom * 1.6)
                                  : null,
                            ),
                            if (zoomed) ...[
                              const SizedBox(width: 4),
                              zoomButton(
                                Icons.restart_alt,
                                'Zoom zurücksetzen',
                                _resetZoom,
                              ),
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
      ),
    );
  }
}

String _defaultValueFormat(double v) {
  if (v.abs() >= 100) return v.toStringAsFixed(0);
  if (v.abs() >= 10) return v.toStringAsFixed(1);
  return v.toStringAsFixed(2);
}

String _defaultTimeFormat(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.values,
    required this.times,
    required this.color,
    required this.dark,
    required this.zoom,
    required this.windowStart,
    required this.visibleCount,
    required this.focusIndex,
    required this.valueFormatter,
    required this.timeFormatter,
    required this.tooltipBg,
    required this.tooltipFg,
  });

  final List<double> values;
  final List<DateTime>? times;
  final Color color;
  final bool dark;
  final double zoom;
  final double windowStart;
  final double visibleCount;
  final int? focusIndex;
  final String Function(double) valueFormatter;
  final String Function(DateTime) timeFormatter;
  final Color tooltipBg;
  final Color tooltipFg;

  static const double _left = 44.0;
  static const double _right = 12.0;
  static const double _top = 12.0;
  static const double _bottom = 34.0;

  @override
  void paint(Canvas canvas, Size size) {
    final n = values.length;
    if (n == 0) return;
    final chartW = math.max(1.0, size.width - _left - _right);
    final chartH = math.max(1.0, size.height - _top - _bottom);
    final plotBottom = _top + chartH;

    final ink = dark ? Colors.white : Colors.black;
    final gridColor = ink.withValues(alpha: 0.14);
    final labelColor = ink.withValues(alpha: 0.55);

    if (n == 1) {
      final center = Offset(_left + chartW / 2, _top + chartH / 2);
      canvas.drawCircle(center, 6, Paint()..color = color);
      canvas.drawCircle(
        center,
        2.5,
        Paint()..color = dark ? Colors.black : Colors.white,
      );
      final valueTp = TextPainter(
        text: TextSpan(
          text: valueFormatter(values.first),
          style: TextStyle(color: labelColor, fontSize: 11),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      valueTp.paint(
        canvas,
        Offset(center.dx - valueTp.width / 2, center.dy - 28),
      );
      return;
    }

    // Sichtbares Indexfenster (plus je einen Nachbarn für die Linie).
    final vis = math.max(1.0, visibleCount);
    final startIdxF = windowStart.clamp(0.0, math.max(0.0, n - 1.0)).toDouble();
    final endIdxF = (windowStart + vis)
        .clamp(0.0, (n - 1).toDouble())
        .toDouble();
    final firstDraw = startIdxF.floor().clamp(0, n - 1);
    final lastDraw = endIdxF.ceil().clamp(0, n - 1);

    // Y-Bereich aus dem sichtbaren Ausschnitt.
    var minV = double.infinity;
    var maxV = double.negativeInfinity;
    for (var i = firstDraw; i <= lastDraw; i++) {
      final v = values[i];
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    if (!minV.isFinite || !maxV.isFinite) return;
    if ((maxV - minV).abs() < 0.0001) {
      final spread = math.max(1.0, maxV.abs() * 0.05);
      minV -= spread;
      maxV += spread;
    }
    final padY = (maxV - minV) * 0.18;
    minV -= padY;
    maxV += padY;

    double xOf(double index) => _left + ((index - startIdxF) / vis) * chartW;
    double yOf(double v) => _top + chartH * (1 - (v - minV) / (maxV - minV));

    // Raster + Y-Beschriftung (min / Mitte / max).
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var g = 0; g <= 2; g++) {
      final gy = _top + chartH * g / 2;
      canvas.drawLine(Offset(_left, gy), Offset(_left + chartW, gy), gridPaint);
      final value = maxV - (maxV - minV) * g / 2;
      final tp = TextPainter(
        text: TextSpan(
          text: _fmtAxis(value),
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(2, gy - tp.height / 2));
    }

    // Fläche + Linie auf den Plotbereich zuschneiden.
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(_left, _top - 4, chartW, chartH + 8));

    final area = Path()
      ..moveTo(xOf(firstDraw.toDouble()), yOf(values[firstDraw]));
    for (var i = firstDraw + 1; i <= lastDraw; i++) {
      area.lineTo(xOf(i.toDouble()), yOf(values[i]));
    }
    area
      ..lineTo(xOf(lastDraw.toDouble()), plotBottom)
      ..lineTo(xOf(firstDraw.toDouble()), plotBottom)
      ..close();
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        color.withValues(alpha: dark ? 0.30 : 0.28),
        color.withValues(alpha: 0.02),
      ],
    );
    canvas.drawPath(
      area,
      Paint()
        ..shader = gradient.createShader(Offset.zero & size)
        ..style = PaintingStyle.fill,
    );

    final line = Path()
      ..moveTo(xOf(firstDraw.toDouble()), yOf(values[firstDraw]));
    for (var i = firstDraw + 1; i <= lastDraw; i++) {
      line.lineTo(xOf(i.toDouble()), yOf(values[i]));
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();

    // X-Beschriftung: Start, Mitte und Ende des sichtbaren Ausschnitts.
    final t = times;
    if (t != null && t.length == n) {
      final firstI = startIdxF.ceil().clamp(0, n - 1);
      final lastI = (startIdxF + vis).floor().clamp(0, n - 1);
      final midI = ((firstI + lastI) / 2).round().clamp(0, n - 1);
      _paintTimeLabel(
        canvas,
        timeFormatter(t[firstI]),
        Offset(_left, plotBottom + 6),
        labelColor,
        alignRight: false,
        alignCenter: false,
      );
      if (chartW >= 230) {
        _paintTimeLabel(
          canvas,
          timeFormatter(t[midI]),
          Offset(_left + chartW / 2, plotBottom + 6),
          labelColor,
          alignCenter: true,
        );
      }
      _paintTimeLabel(
        canvas,
        timeFormatter(t[lastI]),
        Offset(_left + chartW, plotBottom + 6),
        labelColor,
        alignRight: true,
      );
    }

    // Scrollbar, sobald gezoomt ist: zeigt den Ausschnitt und ist ziehbar.
    if (zoom > 1.001) {
      final track = RRect.fromRectAndRadius(
        Rect.fromLTWH(_left, size.height - 8, chartW, 4),
        const Radius.circular(99),
      );
      canvas.drawRRect(track, Paint()..color = ink.withValues(alpha: 0.12));
      final startFrac = (startIdxF / n).clamp(0.0, 1.0);
      final endFrac = ((startIdxF + vis) / n).clamp(0.0, 1.0);
      final thumbW = math.max(22.0, (endFrac - startFrac) * chartW);
      final thumbX =
          _left +
          (startFrac * chartW).clamp(0.0, math.max(0.0, chartW - thumbW));
      final thumb = RRect.fromRectAndRadius(
        Rect.fromLTWH(thumbX, size.height - 9, thumbW, 6),
        const Radius.circular(99),
      );
      canvas.drawRRect(
        thumb,
        Paint()..color = color.withValues(alpha: dark ? 0.9 : 0.75),
      );
    }

    // Fokus (Hover/Tippen): Hilfslinie, Punkt und Tooltip mit Wert + Zeit.
    final focus = focusIndex;
    if (focus != null && focus >= 0 && focus < n) {
      final fx = xOf(focus.toDouble());
      if (fx >= _left - 1 && fx <= _left + chartW + 1) {
        final fy = yOf(values[focus]);
        final guidePaint = Paint()
          ..color = ink.withValues(alpha: 0.35)
          ..strokeWidth = 1;
        canvas.drawLine(Offset(fx, _top), Offset(fx, plotBottom), guidePaint);
        canvas.drawCircle(Offset(fx, fy), 5.5, Paint()..color = color);
        canvas.drawCircle(
          Offset(fx, fy),
          2.5,
          Paint()..color = dark ? Colors.black : Colors.white,
        );
        _drawTooltip(
          canvas,
          size,
          chartW,
          fx,
          fy,
          valueFormatter(values[focus]),
          t != null && focus < t.length ? timeFormatter(t[focus]) : '',
        );
        return;
      }
    }

    // Ohne Fokus: Markierung am rechten Rand des Ausschnitts (aktuellster
    // sichtbarer Wert).
    final lx = xOf(lastDraw.toDouble());
    final ly = yOf(values[lastDraw]);
    if (lx >= _left - 1 && lx <= _left + chartW + 1) {
      canvas.drawCircle(Offset(lx, ly), 5.0, Paint()..color = color);
      canvas.drawCircle(
        Offset(lx, ly),
        2.3,
        Paint()..color = dark ? Colors.black : Colors.white,
      );
    }
  }

  void _paintTimeLabel(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color, {
    bool alignRight = false,
    bool alignCenter = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 10, color: color),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    var dx = anchor.dx;
    if (alignRight) {
      dx -= tp.width;
    } else if (alignCenter) {
      dx -= tp.width / 2;
    }
    tp.paint(canvas, Offset(dx, anchor.dy));
  }

  void _drawTooltip(
    Canvas canvas,
    Size size,
    double chartW,
    double px,
    double py,
    String value,
    String time,
  ) {
    final valueTp = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: tooltipFg,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();
    TextPainter? timeTp;
    if (time.isNotEmpty) {
      timeTp = TextPainter(
        text: TextSpan(
          text: time,
          style: TextStyle(
            color: tooltipFg.withValues(alpha: 0.75),
            fontSize: 10,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
    }
    const padX = 9.0;
    const padY = 6.0;
    const gap = 2.0;
    final contentW = math.max(valueTp.width, timeTp?.width ?? 0);
    final boxW = contentW + padX * 2;
    final boxH =
        valueTp.height + (timeTp != null ? gap + timeTp.height : 0) + padY * 2;
    final maxLeft = math.max(_left, _left + chartW - boxW);
    final left = (px - boxW / 2).clamp(_left, maxLeft).toDouble();
    var top = py - boxH - 12;
    if (top < _top) top = py + 12;
    final limitBottom = _top + math.max(0.0, size.height - _top - _bottom);
    if (top + boxH > limitBottom) top = math.max(_top, limitBottom - boxH);

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, boxW, boxH),
      const Radius.circular(8),
    );
    canvas.drawRRect(rect, Paint()..color = tooltipBg);
    canvas.drawRRect(
      rect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = tooltipFg.withValues(alpha: 0.14),
    );
    valueTp.paint(canvas, Offset(left + padX, top + padY));
    if (timeTp != null) {
      timeTp.paint(
        canvas,
        Offset(left + padX, top + padY + valueTp.height + gap),
      );
    }
  }

  String _fmtAxis(double v) {
    if (v.abs() >= 100) return v.round().toString();
    if (v.abs() >= 10) return v.toStringAsFixed(0);
    if (v.abs() >= 1) return v.toStringAsFixed(1);
    return v.toStringAsFixed(2);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.values != values ||
      old.times != times ||
      old.color != color ||
      old.dark != dark ||
      old.zoom != zoom ||
      old.windowStart != windowStart ||
      old.visibleCount != visibleCount ||
      old.focusIndex != focusIndex ||
      old.tooltipBg != tooltipBg ||
      old.tooltipFg != tooltipFg;
}
