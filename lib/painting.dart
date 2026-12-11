import 'dart:ui';

import 'models.dart';

/// How much pressure changes line width: light touch is thinner,
/// pressing harder is thicker. 0.5 (mouse/finger) gives the base width.
double pressureFactor(double pressure) => 0.55 + 0.9 * pressure;

void paintPaper(Canvas canvas, PaperStyle style) {
  switch (style) {
    case PaperStyle.ruled:
      final line = Paint()
        ..color = const Color(0xFFB9D3EE)
        ..strokeWidth = 1.4;
      for (var y = 130.0; y < kPageHeight - 30; y += 33) {
        canvas.drawLine(Offset(0, y), Offset(kPageWidth, y), line);
      }
      final margin = Paint()
        ..color = const Color(0xFFEFA6A6)
        ..strokeWidth = 1.6;
      canvas.drawLine(
        const Offset(130, 0),
        const Offset(130, kPageHeight),
        margin,
      );
    case PaperStyle.grid:
      final line = Paint()
        ..color = const Color(0xFFDCE3EB)
        ..strokeWidth = 1.1;
      for (var x = 25.0; x < kPageWidth; x += 25) {
        canvas.drawLine(Offset(x, 0), Offset(x, kPageHeight), line);
      }
      for (var y = 22.0; y < kPageHeight; y += 25) {
        canvas.drawLine(Offset(0, y), Offset(kPageWidth, y), line);
      }
    case PaperStyle.dots:
      final dot = Paint()..color = const Color(0xFFB4BCC6);
      for (var y = 22.0; y < kPageHeight; y += 30) {
        for (var x = 20.0; x < kPageWidth; x += 30) {
          canvas.drawCircle(Offset(x, y), 1.8, dot);
        }
      }
    case PaperStyle.blank:
      break;
  }
}

final Paint _strokePaint = Paint()
  ..style = PaintingStyle.stroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..isAntiAlias = true;

/// Draws a stroke as smooth curves through its points, varying the width
/// with pressure. Runs of points with about the same width share one path.
void paintStroke(Canvas canvas, Stroke stroke) {
  final p = stroke.points;
  final n = stroke.length;
  if (n == 0) return;
  final color = Color(stroke.color);

  double widthAt(int i) {
    final w = stroke.width * pressureFactor(p[i * 3 + 2]);
    return (w * 4).round() / 4;
  }

  if (n == 1) {
    canvas.drawCircle(
      Offset(p[0], p[1]),
      widthAt(0) / 2,
      Paint()..color = color,
    );
    return;
  }

  final paint = _strokePaint..color = color;
  var path = Path()..moveTo(p[0], p[1]);
  var startX = p[0], startY = p[1];
  var currentWidth = widthAt(0);

  for (var i = 1; i < n - 1; i++) {
    final x = p[i * 3], y = p[i * 3 + 1];
    final midX = (x + p[i * 3 + 3]) / 2, midY = (y + p[i * 3 + 4]) / 2;
    final w = widthAt(i);
    if (w != currentWidth) {
      paint.strokeWidth = currentWidth;
      canvas.drawPath(path, paint);
      path = Path()..moveTo(startX, startY);
      currentWidth = w;
    }
    path.quadraticBezierTo(x, y, midX, midY);
    startX = midX;
    startY = midY;
  }
  path.lineTo(p[(n - 1) * 3], p[(n - 1) * 3 + 1]);
  paint.strokeWidth = currentWidth;
  canvas.drawPath(path, paint);
}
