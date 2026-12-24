import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Schlankes Linien-Diagramm (Area + Linie + Grid + Achsenbeschriftung),
/// ohne Zusatzpakete. Werteliste chronologisch, letzter Punkt rechts.
class MetricChart extends StatelessWidget {
  const MetricChart({
    super.key,
    required this.values,
    required this.color,
    this.height = 180,
    this.dark = false,
  });

  final List<double> values;
  final Color color;
  final double height;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _ChartPainter(values, color, dark)),
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(this.values, this.color, this.dark);

  final List<double> values;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    if (values.length == 1) {
      final center = Offset(size.width / 2, size.height / 2);
      canvas.drawCircle(center, 6, Paint()..color = color);
      canvas.drawCircle(
        center,
        2.5,
        Paint()..color = dark ? Colors.black : Colors.white,
      );
      return;
    }
    final gridColor = (dark ? Colors.white : Colors.black).withValues(
      alpha: 0.14,
    );
    final labelColor = (dark ? Colors.white : Colors.black).withValues(
      alpha: 0.55,
    );

    var minV = values.reduce((a, b) => a < b ? a : b);
    var maxV = values.reduce((a, b) => a > b ? a : b);
    if ((maxV - minV).abs() < 0.001) {
      minV -= 1;
      maxV += 1;
    }
    final pad = (maxV - minV) * 0.18;
    minV -= pad;
    maxV += pad;

    const left = 38.0;
    final top = 8.0;
    final chartW = size.width - left - 10;
    final chartH = size.height - top * 2;

    double x(int i) => left + chartW * i / (values.length - 1);
    double y(double v) => top + chartH * (1 - (v - minV) / (maxV - minV));

    // Grid-Linien + Beschriftung (min / mitte / max)
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var g = 0; g <= 2; g++) {
      final gy = top + chartH * g / 2;
      canvas.drawLine(Offset(left, gy), Offset(left + chartW, gy), gridPaint);
      final value = maxV - (maxV - minV) * g / 2;
      final tp = TextPainter(
        text: TextSpan(
          text: _fmt(value),
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(2, gy - tp.height / 2));
    }

    // Fläche
    final area = Path()..moveTo(x(0), y(values.first));
    for (var i = 1; i < values.length; i++) {
      area.lineTo(x(i), y(values[i]));
    }
    final bottom = top + chartH;
    area
      ..lineTo(x(values.length - 1), bottom)
      ..lineTo(x(0), bottom)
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

    // Linie
    final line = Path()..moveTo(x(0), y(values.first));
    for (var i = 1; i < values.length; i++) {
      line.lineTo(x(i), y(values[i]));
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

    // Letzter Punkt
    final last = Offset(x(values.length - 1), y(values.last));
    canvas.drawCircle(last, 5.5, Paint()..color = color);
    canvas.drawCircle(
      last,
      2.5,
      Paint()..color = dark ? Colors.black : Colors.white,
    );
  }

  String _fmt(double v) {
    if (v.abs() >= 100) return v.round().toString();
    if (v.abs() >= 10) return v.round().toString();
    return v.toStringAsFixed(1);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.values != values || old.color != color || old.dark != dark;
}
