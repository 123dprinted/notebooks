import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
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

  /// The same stroke, moved by [by].
  Stroke shifted(Offset by) => Stroke(
    color: color,
    width: width,
    points: [
      for (var i = 0; i < points.length; i++)
        switch (i % 3) {
          0 => points[i] + by.dx,
          1 => points[i] + by.dy,
          _ => points[i],
        },
    ],
  );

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

  /// Erases the parts of this stroke within [reach] of the segment from
  /// [a] to [b] (an eraser moving from a to b), like a real eraser.
  /// Returns the pieces that are left (possibly none), or null if the
  /// eraser didn't touch the stroke.
  List<Stroke>? eraseNear(Offset a, Offset b, double reach) {
    if (length == 0) return null;
    final sweep = Rect.fromPoints(a, b).inflate(reach);
    if (!bounds.overlaps(sweep)) return null;

    // Add points along long segments, so the cut lands close to the
    // eraser's edge however far apart the recorded points are.
    final step = (reach / 4).clamp(0.5, 4.0);
    final dense = <double>[points[0], points[1], points[2]];
    for (var i = 1; i < length; i++) {
      final from = pointAt(i - 1), to = pointAt(i);
      final pFrom = points[i * 3 - 1], pTo = points[i * 3 + 2];
      final n = ((to - from).distance / step).ceil();
      for (var k = 1; k <= n; k++) {
        final t = k / n;
        final q = Offset.lerp(from, to, t)!;
        dense
          ..add(q.dx)
          ..add(q.dy)
          ..add(pFrom + (pTo - pFrom) * t);
      }
    }

    final count = dense.length ~/ 3;
    final keep = List<bool>.generate(
      count,
      (i) =>
          _distanceToSegment(Offset(dense[i * 3], dense[i * 3 + 1]), a, b) >
          reach,
    );
    if (keep.every((k) => k)) return null;

    // Each run of points outside the eraser becomes its own stroke. A run
    // of a single point is a leftover speck, so it goes too.
    final pieces = <Stroke>[];
    var start = -1;
    for (var i = 0; i <= count; i++) {
      final kept = i < count && keep[i];
      if (kept && start < 0) start = i;
      if (!kept && start >= 0) {
        if (i - start >= 2) {
          pieces.add(
            Stroke(
              color: color,
              width: width,
              points: dense.sublist(start * 3, i * 3),
            ),
          );
        }
        start = -1;
      }
    }
    return pieces;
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
  NotebookPage({
    required this.id,
    List<Stroke>? strokes,
    List<AiTurn>? chat,
    List<String>? chatDocs,
    this.chatDocMode = DocMode.none,
  }) : strokes = strokes ?? <Stroke>[],
       chat = chat ?? <AiTurn>[],
       chatDocs = chatDocs ?? <String>[];

  final String id;
  final List<Stroke> strokes;

  /// The page's conversation with the AI (Ask AI), oldest first. Saved and
  /// synced with the page.
  final List<AiTurn> chat;

  /// The notebook's documents ([DocRef.id]) that this page's conversation
  /// sends along, so the AI can read them (e.g. a review to grade against).
  final List<String> chatDocs;

  /// What the conversation sends of the notebook's documents.
  DocMode chatDocMode;

  Map<String, dynamic> toJson() => {
    'id': id,
    'strokes': [for (final s in strokes) s.toJson()],
    if (chat.isNotEmpty) 'ai': [for (final t in chat) t.toJson()],
    if (chatDocs.isNotEmpty) 'aiDocs': chatDocs,
    if (chatDocMode != DocMode.none) 'aiDocMode': chatDocMode.name,
  };

  factory NotebookPage.fromJson(Map<String, dynamic> json) => NotebookPage(
    id: json['id'] as String,
    strokes: [
      for (final s in json['strokes'] as List)
        Stroke.fromJson((s as Map).cast<String, dynamic>()),
    ],
    chat: [
      for (final t in json['ai'] as List? ?? const [])
        AiTurn.fromJson((t as Map).cast<String, dynamic>()),
    ],
    chatDocs: [for (final d in json['aiDocs'] as List? ?? const []) '$d'],
    chatDocMode:
        DocMode.values.asNameMap()[json['aiDocMode']] ??
        // Pages saved before there was a choice.
        (json['aiDocPage'] == true
            ? DocMode.page
            : (json['aiDocs'] as List?)?.isNotEmpty ?? false
            ? DocMode.whole
            : DocMode.none),
  );
}

/// What an Ask AI conversation sends of the notebook's documents.
enum DocMode {
  /// Nothing.
  none,

  /// The whole PDFs ticked in [NotebookPage.chatDocs] (Claude only).
  whole,

  /// The page open in the document viewer, as a picture.
  page,
}

/// A document (PDF) attached to a notebook, such as a review downloaded from
/// Canvas. The notebook keeps these details; the file itself is stored and
/// synced separately (record `d/<id>`), as it can be megabytes.
class DocRef {
  const DocRef({
    required this.id,
    required this.name,
    required this.pages,
    required this.size,
  });

  final String id;

  /// The file's name, e.g. "Exam 2 review.pdf".
  final String name;
  final int pages;

  /// In bytes.
  final int size;

  DocRef renamed(String name) =>
      DocRef(id: id, name: name, pages: pages, size: size);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'pages': pages,
    'size': size,
  };

  factory DocRef.fromJson(Map<String, dynamic> json) => DocRef(
    id: json['id'] as String,
    name: json['name'] as String? ?? 'Document',
    pages: (json['pages'] as num?)?.toInt() ?? 0,
    size: (json['size'] as num?)?.toInt() ?? 0,
  );
}

/// A picture of a selected part of a page, as PNG.
class AiImage {
  const AiImage({required this.png, required this.width, required this.height});

  final Uint8List png;
  final int width;
  final int height;
}

/// How a local model made an answer. Anything it didn't report is null.
class AiStats {
  const AiStats({
    required this.ms,
    this.promptTokens,
    this.cachedTokens,
    this.promptMs,
    this.outputTokens,
    this.outputMs,
    this.thinkingPercent,
    this.model,
    this.contextTokens,
  });

  /// From sending the question to having the whole answer, in milliseconds;
  /// includes loading the model when it wasn't running.
  final int ms;

  /// What it read (conversation, pictures, instructions), how many of those
  /// tokens it still knew from the last question, and the time for the rest.
  final int? promptTokens;
  final int? cachedTokens;
  final int? promptMs;

  /// What it wrote, thinking included, and how long that took.
  final int? outputTokens;
  final int? outputMs;

  /// About how much of what it wrote was thinking.
  final int? thinkingPercent;

  /// The exact model, such as "gemma-4-26B:Q4_K_XL".
  final String? model;

  /// The model's context size: how many tokens it can hold at once.
  final int? contextTokens;

  /// How much of the context the conversation takes up after this answer:
  /// everything it read (the whole conversation, pictures and instructions)
  /// plus the answer itself. Its thinking is left out: it isn't sent back
  /// with the next question, so counting it made the dial drop when a
  /// question needed less thinking than the last. (How much was thinking is
  /// estimated from its length.)
  int? get usedTokens {
    if (promptTokens == null && outputTokens == null) return null;
    final answer = (outputTokens ?? 0) * (100 - (thinkingPercent ?? 0)) / 100;
    return (promptTokens ?? 0) + answer.round();
  }

  /// [usedTokens] as a share of [contextTokens], from 0 to 1 (or more).
  double? get contextShare =>
      usedTokens == null || contextTokens == null || contextTokens! <= 0
      ? null
      : usedTokens! / contextTokens!;

  double? get outputPerSecond => _rate(outputTokens, outputMs);
  double? get promptPerSecond =>
      _rate((promptTokens ?? 0) - (cachedTokens ?? 0), promptMs);

  /// Time spent neither reading nor writing: mostly loading the model.
  int? get waitMs => promptMs == null || outputMs == null
      ? null
      : math.max(0, ms - promptMs! - outputMs!);

  static double? _rate(int? tokens, int? ms) =>
      tokens == null || ms == null || tokens <= 0 || ms <= 0
      ? null
      : tokens * 1000 / ms;

  Map<String, dynamic> toJson() => {
    'ms': ms,
    'in': ?promptTokens,
    'cached': ?cachedTokens,
    'inMs': ?promptMs,
    'out': ?outputTokens,
    'outMs': ?outputMs,
    'think': ?thinkingPercent,
    'model': ?model,
    'ctx': ?contextTokens,
  };

  /// Null if [json] isn't stats.
  static AiStats? fromJson(Object? json) {
    if (json is! Map || json['ms'] is! num) return null;
    int? number(String key) {
      final value = json[key];
      return value is num ? value.round() : null;
    }

    final model = json['model'];
    return AiStats(
      ms: number('ms')!,
      promptTokens: number('in'),
      cachedTokens: number('cached'),
      promptMs: number('inMs'),
      outputTokens: number('out'),
      outputMs: number('outMs'),
      thinkingPercent: number('think'),
      model: model is String ? model : null,
      contextTokens: number('ctx'),
    );
  }
}

/// A page of an attached document, sent as a picture with a question.
class AiDocPage {
  const AiDocPage({
    required this.docId,
    required this.page,
    required this.label,
    required this.image,
  });

  final String docId;

  /// From 0.
  final int page;

  /// What the AI is told it is, e.g. "Exam 2 Review, page 3".
  final String label;
  final AiImage image;

  bool sameAs(String docId, int page) =>
      this.docId == docId && this.page == page;
}

/// One message in an Ask AI conversation. The student's messages can carry
/// a picture of the selection they asked about, and a page of a document.
class AiTurn {
  const AiTurn.user(this.text, {this.image, this.docPage})
    : fromUser = true,
      by = null,
      stats = null;
  const AiTurn.assistant(this.text, {this.by, this.stats})
    : fromUser = false,
      image = null,
      docPage = null;

  final bool fromUser;
  final String text;
  final AiImage? image;
  final AiDocPage? docPage;

  /// Which AI answered, e.g. "Claude" (null in older answers).
  final String? by;

  /// Only for answers from a local model.
  final AiStats? stats;

  Map<String, dynamic> toJson() => {
    'u': fromUser,
    't': text,
    'by': ?by,
    'st': ?stats?.toJson(),
    if (image case final img?) ...{
      'img': base64Encode(img.png),
      'w': img.width,
      'h': img.height,
    },
    if (docPage case final doc?)
      'doc': {
        'id': doc.docId,
        'p': doc.page,
        'label': doc.label,
        'img': base64Encode(doc.image.png),
        'w': doc.image.width,
        'h': doc.image.height,
      },
  };

  factory AiTurn.fromJson(Map<String, dynamic> json) {
    final text = json['t'] as String? ?? '';
    if (json['u'] != true) {
      return AiTurn.assistant(
        text,
        by: json['by'] as String?,
        stats: AiStats.fromJson(json['st']),
      );
    }
    AiImage? picture(Map json) {
      final img = json['img'];
      return img is String
          ? AiImage(
              png: base64Decode(img),
              width: (json['w'] as num?)?.toInt() ?? 1,
              height: (json['h'] as num?)?.toInt() ?? 1,
            )
          : null;
    }

    final doc = json['doc'];
    final docImage = doc is Map ? picture(doc) : null;
    return AiTurn.user(
      text,
      image: picture(json),
      docPage: doc is Map && docImage != null
          ? AiDocPage(
              docId: '${doc['id']}',
              page: (doc['p'] as num?)?.toInt() ?? 0,
              label: '${doc['label'] ?? 'Document'}',
              image: docImage,
            )
          : null,
    );
  }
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
    List<DocRef>? docs,
  }) : docs = docs ?? <DocRef>[];

  final String id;
  String name;
  int color;
  PaperStyle paper;
  final List<String> pageIds;
  final int createdAt;
  int updatedAt;

  /// Attached documents, in the order they were added.
  final List<DocRef> docs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'paper': paper.name,
    'pageIds': pageIds,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    if (docs.isNotEmpty) 'docs': [for (final d in docs) d.toJson()],
  };

  factory Notebook.fromJson(Map<String, dynamic> json) => Notebook(
    id: json['id'] as String,
    name: json['name'] as String,
    color: (json['color'] as num).toInt(),
    paper: PaperStyle.fromName(json['paper'] as String?),
    pageIds: [for (final id in json['pageIds'] as List) id as String],
    createdAt: (json['createdAt'] as num).toInt(),
    updatedAt: (json['updatedAt'] as num).toInt(),
    docs: [
      for (final d in json['docs'] as List? ?? const [])
        DocRef.fromJson((d as Map).cast<String, dynamic>()),
    ],
  );
}
