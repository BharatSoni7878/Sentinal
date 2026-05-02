import 'dart:math';

import 'package:flutter/material.dart';

import 'detector.dart';

class BoundingBoxPainter extends CustomPainter {
  BoundingBoxPainter({
    required this.recognitions,
    required this.textScaleFactor,
  });

  final List<Recognition> recognitions;
  final double textScaleFactor;

  @override
  void paint(Canvas canvas, Size size) {
    _paintGuideLines(canvas, size);

    for (final recognition in recognitions) {
      final color = _colorForClass(recognition.classId);
      final rect = Rect.fromLTRB(
        recognition.rect.left * size.width,
        recognition.rect.top * size.height,
        recognition.rect.right * size.width,
        recognition.rect.bottom * size.height,
      );

      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6;
      canvas.drawRect(rect, glowPaint);

      final boxPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.miter;
      canvas.drawRect(rect, boxPaint);

      _paintCornerBrackets(canvas, rect, color);

      final idPrefix = recognition.trackId != null ? '#${recognition.trackId} ' : '';
      final distance = recognition.distanceHint != null ? ' ${recognition.distanceHint}' : '';
      final label =
          '$idPrefix${recognition.label} ${recognition.confidence.toStringAsFixed(2)}$distance';
      final textSpan = TextSpan(
        text: label,
        style: TextStyle(
          color: Colors.white,
          fontSize: max(12, 14 * textScaleFactor),
          fontWeight: FontWeight.bold,
          backgroundColor: color.withValues(alpha: 0.85),
        ),
      );

      final textPainter = TextPainter(
        text: textSpan,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.8);

      final dx = rect.left
          .clamp(0.0, max(0.0, size.width - textPainter.width))
          .toDouble();
      final dy = (rect.top - textPainter.height - 2)
          .clamp(0.0, max(0.0, size.height - textPainter.height))
          .toDouble();
      textPainter.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant BoundingBoxPainter oldDelegate) {
    return oldDelegate.recognitions != recognitions || oldDelegate.textScaleFactor != textScaleFactor;
  }

  void _paintGuideLines(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final xThird = size.width / 3;
    final xTwoThirds = size.width * 2 / 3;
    canvas.drawLine(Offset(xThird, 0), Offset(xThird, size.height), paint);
    canvas.drawLine(Offset(xTwoThirds, 0), Offset(xTwoThirds, size.height), paint);
    final midY = size.height / 2;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), paint);
  }

  void _paintCornerBrackets(Canvas canvas, Rect rect, Color color) {
    final arm = min(rect.shortestSide * 0.18, 44.0).clamp(10.0, 44.0);
    final stroke = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.square;

    final l = rect.left;
    final r = rect.right;
    final t = rect.top;
    final b = rect.bottom;

    canvas.drawLine(Offset(l, t + arm), Offset(l, t), stroke);
    canvas.drawLine(Offset(l, t), Offset(l + arm, t), stroke);

    canvas.drawLine(Offset(r - arm, t), Offset(r, t), stroke);
    canvas.drawLine(Offset(r, t), Offset(r, t + arm), stroke);

    canvas.drawLine(Offset(l, b - arm), Offset(l, b), stroke);
    canvas.drawLine(Offset(l, b), Offset(l + arm, b), stroke);

    canvas.drawLine(Offset(r - arm, b), Offset(r, b), stroke);
    canvas.drawLine(Offset(r, b), Offset(r, b - arm), stroke);
  }

  Color _colorForClass(int classId) {
    final colors = <Color>[
      Colors.redAccent,
      Colors.greenAccent,
      Colors.blueAccent,
      Colors.orangeAccent,
      Colors.purpleAccent,
      Colors.cyanAccent,
      Colors.tealAccent,
      Colors.yellowAccent,
    ];
    return colors[classId % colors.length];
  }
}
