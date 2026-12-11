import 'dart:convert';

import 'package:class_notes/editing.dart';
import 'package:class_notes/models.dart';
import 'package:class_notes/storage.dart';
import 'package:flutter_test/flutter_test.dart';

Stroke line(double x1, double y1, double x2, double y2) =>
    Stroke(color: 0xFF000000, width: 3)
      ..add(x1, y1, 0.5)
      ..add(x2, y2, 0.5);

void main() {
  test('stroke survives a JSON round trip', () {
    final s = line(10.04, 20, 30, 40.06);
    final back = Stroke.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect(back.length, 2);
    expect(back.points, [10.0, 20.0, 0.5, 30.0, 40.1, 0.5]);
  });

  test('hit test finds the stroke near its line only', () {
    final s = line(0, 0, 100, 0);
    expect(s.hitTest(const Offset(50, 5), 4), isTrue);
    expect(s.hitTest(const Offset(50, 40), 4), isFalse);
  });

  test('eraser removes touched strokes and undo restores order', () {
    final a = line(0, 0, 100, 0);
    final b = line(0, 100, 100, 100);
    final c = line(0, 200, 100, 200);
    final page = NotebookPage(id: 'p', strokes: [a, b, c]);

    // Sweep down across all three strokes along x = 50.
    final removed =
        eraseAlong(page, const Offset(50, -10), const Offset(50, 150), 10);
    expect(page.strokes, [c]);

    final action = EditAction.erase('p', removed);
    action.revert(page);
    expect(page.strokes, [a, b, c]);
    action.apply(page);
    expect(page.strokes, [c]);
  });

  test('clear page is undoable', () {
    final a = line(0, 0, 1, 1), b = line(2, 2, 3, 3), c = line(4, 4, 5, 5);
    final page = NotebookPage(id: 'p', strokes: [a, b, c]);
    final action = EditAction.erase('p', clearPage(page));
    expect(page.strokes, isEmpty);
    action.revert(page);
    expect(page.strokes, [a, b, c]);
  });

  test('history undo/redo', () {
    final page = NotebookPage(id: 'p');
    final h = History();
    final s = line(0, 0, 1, 1);
    page.strokes.add(s);
    h.push(EditAction.add('p', s));
    h.undo()!.revert(page);
    expect(page.strokes, isEmpty);
    expect(h.canRedo, isTrue);
    h.redo()!.apply(page);
    expect(page.strokes, [s]);
  });

  test('backup parsing rejects other files', () {
    expect(() => NoteStore.parseBackup('{"hello": 1}'),
        throwsFormatException);
    expect(() => NoteStore.parseBackup('not json'), throwsFormatException);
    final nb = Notebook(
      id: 'n', name: 'Bio', color: 1, paper: PaperStyle.grid,
      pageIds: ['p'], createdAt: 0, updatedAt: 0,
    );
    final text = jsonEncode({
      'app': 'class_notes',
      'version': 1,
      'notebooks': [
        {...nb.toJson(), 'pages': [NotebookPage(id: 'p', strokes: [line(0, 0, 1, 1)]).toJson()]},
      ],
    });
    final items = NoteStore.parseBackup(text);
    expect(items.single.$1.name, 'Bio');
    expect(items.single.$1.paper, PaperStyle.grid);
    expect(items.single.$2.single.strokes.length, 1);
  });
}
