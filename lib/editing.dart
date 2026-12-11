import 'dart:ui';

import 'models.dart';

/// One undoable change to a page: a stroke drawn, or strokes erased.
/// [removed] holds each erased stroke with the index it had when removed,
/// in removal order.
class EditAction {
  EditAction.add(this.pageId, Stroke stroke)
    : added = stroke,
      removed = const [];
  EditAction.erase(this.pageId, this.removed) : added = null;

  final String pageId;
  final Stroke? added;
  final List<(int, Stroke)> removed;

  void apply(NotebookPage page) {
    final stroke = added;
    if (stroke != null) page.strokes.add(stroke);
    for (final (_, s) in removed) {
      page.strokes.remove(s);
    }
  }

  void revert(NotebookPage page) {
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

/// Removes every stroke the eraser touches while moving from [from] to [to],
/// returning what was removed (index at removal time, stroke).
List<(int, Stroke)> eraseAlong(
  NotebookPage page,
  Offset from,
  Offset to,
  double radius,
) {
  final removed = <(int, Stroke)>[];
  final distance = (to - from).distance;
  final steps = (distance / (radius / 2)).ceil().clamp(1, 200);
  for (var step = 0; step <= steps; step++) {
    final point = Offset.lerp(from, to, step / steps)!;
    for (var i = page.strokes.length - 1; i >= 0; i--) {
      final s = page.strokes[i];
      if (s.hitTest(point, radius)) {
        page.strokes.removeAt(i);
        removed.add((i, s));
      }
    }
  }
  return removed;
}

/// Removes all strokes from [page] as one undoable erase.
List<(int, Stroke)> clearPage(NotebookPage page) {
  final removed = <(int, Stroke)>[
    for (var i = page.strokes.length - 1; i >= 0; i--) (i, page.strokes[i]),
  ];
  page.strokes.clear();
  return removed;
}
