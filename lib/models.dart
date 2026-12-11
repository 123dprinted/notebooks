import 'dart:math' as math;
import 'dart:ui';

/// Pages use a fixed coordinate space so strokes look the same at any
/// screen size. The proportions match US Letter paper (8.5 x 11 in).
const double kPageWidth = 1000;
const double kPageHeight = 1294;

enum PaperStyle {
  ruled('College ruled'),
  grid('Grid'),
  dots('Dot grid'),
  blank('Blank');

  const PaperStyle(this.label);
  final String label;

  static PaperStyle fromName(String? name) => PaperStyle.values.firstWhere(
    (p) => p.name == name,
    orElse: () => PaperStyle.ruled,
  );
}

final _random = math.Random();

String newId() {
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final rand = _random.nextInt(0x7fffffff).toRadixString(36);
  return '$time$rand';
}

/// One pen stroke. Points are stored flat as x, y, pressure triples
/// (pressure is 0..1) in page coordinates.
class Stroke {
  Stroke({required this.color, required this.width, List<double>? points})
    : points = points ?? <double>[];

  final int color;
  final double width;
  final List<double> points;

  Rect? _bounds;

  int get length => points.length ~/ 3;

  Offset pointAt(int i) => Offset(points[i * 3], points[i * 3 + 1]);

  void add(double x, double y, double pressure) {
    points
      ..add(x)
      ..add(y)
      ..add(pressure);
    _bounds = null;
  }

  Rect get bounds {
    final cached = _bounds;
    if (cached != null) return cached;
    if (length == 0) return _bounds = Rect.zero;
    var minX = points[0], maxX = points[0];
    var minY = points[1], maxY = points[1];
    for (var i = 1; i < length; i++) {
      final x = points[i * 3], y = points[i * 3 + 1];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
    return _bounds = Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Whether a circle at [center] with [radius] touches this stroke.
  bool hitTest(Offset center, double radius) {
    if (length == 0) return false;
    final reach = radius + width;
    if (!bounds.inflate(reach).contains(center)) return false;
    if (length == 1) return (pointAt(0) - center).distance <= reach;
    for (var i = 1; i < length; i++) {
      if (_distanceToSegment(center, pointAt(i - 1), pointAt(i)) <= reach) {
        return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
    'c': color,
    'w': width,
    'p': [
      for (var i = 0; i < points.length; i++)
        i % 3 == 2
            ? (points[i] * 100).round() / 100
            : (points[i] * 10).round() / 10,
    ],
  };

  factory Stroke.fromJson(Map<String, dynamic> json) => Stroke(
    color: (json['c'] as num).toInt(),
    width: (json['w'] as num).toDouble(),
    points: [for (final v in json['p'] as List) (v as num).toDouble()],
  );
}

double _distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final lengthSquared = ab.distanceSquared;
  if (lengthSquared == 0) return (p - a).distance;
  final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lengthSquared)
      .clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

class NotebookPage {
  NotebookPage({required this.id, List<Stroke>? strokes})
    : strokes = strokes ?? <Stroke>[];

  final String id;
  final List<Stroke> strokes;

  Map<String, dynamic> toJson() => {
    'id': id,
    'strokes': [for (final s in strokes) s.toJson()],
  };

  factory NotebookPage.fromJson(Map<String, dynamic> json) => NotebookPage(
    id: json['id'] as String,
    strokes: [
      for (final s in json['strokes'] as List)
        Stroke.fromJson((s as Map).cast<String, dynamic>()),
    ],
  );
}

class Notebook {
  Notebook({
    required this.id,
    required this.name,
    required this.color,
    required this.paper,
    required this.pageIds,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  String name;
  int color;
  PaperStyle paper;
  final List<String> pageIds;
  final int createdAt;
  int updatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'paper': paper.name,
    'pageIds': pageIds,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory Notebook.fromJson(Map<String, dynamic> json) => Notebook(
    id: json['id'] as String,
    name: json['name'] as String,
    color: (json['color'] as num).toInt(),
    paper: PaperStyle.fromName(json['paper'] as String?),
    pageIds: [for (final id in json['pageIds'] as List) id as String],
    createdAt: (json['createdAt'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
  );
}
