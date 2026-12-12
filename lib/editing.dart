import 'dart:math' as math;
import 'dart:ui';

import 'models.dart';

/// One undoable change to a page: a stroke drawn, strokes removed, or the
/// page's strokes replaced (an eraser swipe that cut strokes into pieces).
/// [removed] holds each removed stroke with the index it had when removed,
/// in removal order.
class EditAction {
  EditAction.add(this.pageId, Stroke stroke)
    : added = stroke,
      removed = const [],
      _before = null,
      _after = null;
  EditAction.erase(this.pageId, this.removed)
    : added = null,
      _before = null,
      _after = null;

  /// The page's strokes went from [before] to [after]. Both lists share
  /// the unchanged [Stroke] objects, so this costs little memory.
  EditAction.replace(this.pageId, List<Stroke> before, List<Stroke> after)
    : added = null,
      removed = const [],
      _before = List.unmodifiable(before),
      _after = List.unmodifiable(after);

  final String pageId;
  final Stroke? added;
  final List<(int, Stroke)> removed;
  final List<Stroke>? _before;
  final List<Stroke>? _after;

  void apply(NotebookPage page) {
    if (_after case final after?) {
      page.strokes
        ..clear()
        ..addAll(after);
      return;
    }
    final stroke = added;
    if (stroke != null) page.strokes.add(stroke);
    for (final (_, s) in removed) {
      page.strokes.remove(s);
    }
  }

  void revert(NotebookPage page) {
    if (_before case final before?) {
      page.strokes
        ..clear()
        ..addAll(before);
      return;
    }
    final stroke = added;
    if (stroke != null) page.strokes.remove(stroke);
    for (final (index, s) in removed.reversed) {
      page.strokes.insert(index.clamp(0, page.strokes.length), s);
    }
  }
}

class History {
  static const _limit = 300;
  final _undo = <EditAction>[];
  final _redo = <EditAction>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// Forgets everything, e.g. after a page was replaced by a synced copy,
  /// which the recorded stroke positions no longer match.
  void clear() {
    _undo.clear();
    _redo.clear();
  }

  void push(EditAction action) {
    _undo.add(action);
    if (_undo.length > _limit) _undo.removeAt(0);
    _redo.clear();
  }

  EditAction? undo() {
    if (_undo.isEmpty) return null;
    final a = _undo.removeLast();
    _redo.add(a);
    return a;
  }

  EditAction? redo() {
    if (_redo.isEmpty) return null;
    final a = _redo.removeLast();
    _undo.add(a);
    return a;
  }
}

/// Erases the ink under an eraser of [radius] moving from [from] to [to],
/// like a real eraser: touched strokes are cut, and the pieces outside
/// the eraser stay. Returns whether anything changed.
bool eraseAlong(NotebookPage page, Offset from, Offset to, double radius) {
  var changed = false;
  for (var i = page.strokes.length - 1; i >= 0; i--) {
    final stroke = page.strokes[i];
    // Ink is drawn up to 1.45 × width wide (full pressure, see
    // pressureFactor), so reach the edge of the ink, not just its middle.
    final pieces = stroke.eraseNear(from, to, radius + stroke.width * 0.75);
    if (pieces == null) continue;
    page.strokes.replaceRange(i, i + 1, pieces);
    changed = true;
  }
  return changed;
}

/// The strokes of [page] that a loop drawn with the lasso catches: those
/// with at least half of their points inside. The loop closes itself.
Set<Stroke> strokesInLoop(NotebookPage page, List<Offset> loop) {
  if (loop.length < 3) return {};
  var area = Rect.fromPoints(loop.first, loop.first);
  for (final p in loop) {
    area = area.expandToInclude(Rect.fromPoints(p, p));
  }
  return {
    for (final stroke in page.strokes)
      if (stroke.length > 0 && stroke.bounds.inflate(1).overlaps(area))
        if (_pointsInside(stroke, loop) * 2 >= stroke.length) stroke,
  };
}

int _pointsInside(Stroke stroke, List<Offset> loop) {
  var count = 0;
  for (var i = 0; i < stroke.length; i++) {
    if (_insideLoop(stroke.pointAt(i), loop)) count++;
  }
  return count;
}

/// By winding number, so where a sloppy loop overlaps itself still counts
/// as inside.
bool _insideLoop(Offset p, List<Offset> loop) {
  var winding = 0;
  for (var i = 0; i < loop.length; i++) {
    final a = loop[i], b = loop[(i + 1) % loop.length];
    if ((a.dy <= p.dy) == (b.dy <= p.dy)) continue;
    final side = (b.dx - a.dx) * (p.dy - a.dy) - (p.dx - a.dx) * (b.dy - a.dy);
    if (b.dy > a.dy && side > 0) winding++;
    if (b.dy < a.dy && side < 0) winding--;
  }
  return winding != 0;
}

/// The box around [strokes]' ink; null if there are none.
Rect? inkBounds(Iterable<Stroke> strokes) {
  Rect? box;
  for (final s in strokes) {
    final ink = s.bounds.inflate(s.width * 0.75);
    box = box?.expandToInclude(ink) ?? ink;
  }
  return box;
}

/// [by], cut short so that [box] isn't pushed over the page's edge.
Offset keepOnPage(Rect box, Offset by) => Offset(
  by.dx.clamp(math.min(0, -box.left), math.max(0, kPageWidth - box.right)),
  by.dy.clamp(math.min(0, -box.top), math.max(0, kPageHeight - box.bottom)),
);

/// Moves [strokes] on [page], keeping their place in the drawing order.
/// Returns the moved copies, which take the originals' place.
Set<Stroke> moveStrokes(NotebookPage page, Set<Stroke> strokes, Offset by) {
  final moved = <Stroke>{};
  for (var i = 0; i < page.strokes.length; i++) {
    if (!strokes.contains(page.strokes[i])) continue;
    moved.add(page.strokes[i] = page.strokes[i].shifted(by));
  }
  return moved;
}

/// Removes all strokes from [page] as one undoable erase.
List<(int, Stroke)> clearPage(NotebookPage page) {
  final removed = <(int, Stroke)>[
    for (var i = page.strokes.length - 1; i >= 0; i--) (i, page.strokes[i]),
  ];
  page.strokes.clear();
  return removed;
}
