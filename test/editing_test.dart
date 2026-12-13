import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:notebooks/editing.dart';
import 'package:notebooks/models.dart';
import 'package:notebooks/storage.dart';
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

  test('attached documents survive a JSON round trip', () {
    final nb = Notebook(
      id: 'n',
      name: 'CprE',
      color: 1,
      paper: PaperStyle.grid,
      pageIds: ['p'],
      createdAt: 1,
      updatedAt: 2,
      docs: [const DocRef(id: 'd1', name: 'Review.pdf', pages: 4, size: 900)],
    );
    final back = Notebook.fromJson(jsonDecode(jsonEncode(nb.toJson())));
    expect(back.docs.single.toJson(), nb.docs.single.toJson());
    final page =
        NotebookPage(id: 'p', chatDocs: ['d1'], chatDocMode: DocMode.page)
          ..chat.add(
            AiTurn.user(
              'Grade',
              docPage: AiDocPage(
                docId: 'd1',
                page: 2,
                label: 'Review, page 3',
                image: AiImage(
                  png: Uint8List.fromList([1, 2]),
                  width: 3,
                  height: 4,
                ),
              ),
            ),
          );
    final pageBack = NotebookPage.fromJson(
      jsonDecode(jsonEncode(page.toJson())),
    );
    expect(pageBack.chatDocs, ['d1']);
    expect(pageBack.chatDocMode, DocMode.page);
    // Before there was a choice: ticked PDFs meant sending them whole.
    expect(
      NotebookPage.fromJson({
        'id': 'p',
        'strokes': [],
        'aiDocs': ['d1'],
      }).chatDocMode,
      DocMode.whole,
    );
    expect(
      NotebookPage.fromJson({'id': 'p', 'strokes': []}).chatDocMode,
      DocMode.none,
    );
    final doc = pageBack.chat.single.docPage!;
    expect((doc.docId, doc.page, doc.label), ('d1', 2, 'Review, page 3'));
    expect(doc.image.png, [1, 2]);
    expect(doc.image.width, 3);
    // Older notebooks and pages have none.
    final old = nb.toJson()..remove('docs');
    expect(Notebook.fromJson(old).docs, isEmpty);
    expect(NotebookPage.fromJson({'id': 'p', 'strokes': []}).chatDocs, isEmpty);
  });

  test('hit test finds the stroke near its line only', () {
    final s = line(0, 0, 100, 0);
    expect(s.hitTest(const Offset(50, 5), 4), isTrue);
    expect(s.hitTest(const Offset(50, 40), 4), isFalse);
  });

  test('a loop catches strokes mostly inside it, however sloppy', () {
    final inside = line(20, 50, 80, 50);
    final mostlyOut = Stroke(color: 0xFF000000, width: 3)
      ..add(90, 60, 0.5)
      ..add(150, 60, 0.5)
      ..add(200, 60, 0.5);
    final dot = Stroke(color: 0xFF000000, width: 3)..add(10, 10, 0.5);
    final page = NotebookPage(id: 'p', strokes: [inside, mostlyOut, dot]);
    const square = [
      Offset(0, 0),
      Offset(100, 0),
      Offset(100, 100),
      Offset(0, 100),
    ];
    expect(strokesInLoop(page, square), {inside, dot});
    expect(strokesInLoop(page, square.reversed.toList()), {inside, dot});
    // Going round past the start still counts as inside.
    expect(strokesInLoop(page, [...square, ...square]), {inside, dot});
    expect(strokesInLoop(page, square.sublist(0, 2)), isEmpty);
  });

  test('eraser cuts only what it touches, like a real eraser', () {
    final a = line(0, 0, 100, 0);
    final b = line(0, 100, 100, 100);
    final c = line(0, 200, 100, 200);
    final page = NotebookPage(id: 'p', strokes: [a, b, c]);
    final before = List.of(page.strokes);

    // Sweep down along x = 50, across a and b but not c.
    final changed = eraseAlong(
      page,
      const Offset(50, -10),
      const Offset(50, 150),
      10,
    );
    expect(changed, isTrue);
    // a and b are each cut in two; c is untouched (the same object).
    expect(page.strokes, hasLength(5));
    expect(page.strokes.last, same(c));
    // reach = 10 + 3 * 0.75 = 12.25, so the gap is about x 37.75..62.25.
    for (final piece in page.strokes.take(4)) {
      final xs = [for (var i = 0; i < piece.length; i++) piece.pointAt(i).dx];
      final nearest = xs.map((x) => (x - 50).abs()).reduce(math.min);
      expect(nearest, greaterThan(12.25));
      expect(nearest, lessThan(12.25 + 4));
      expect(piece.color, a.color);
      expect(piece.width, a.width);
    }
    final leftEnds = page.strokes.take(4).map((s) => s.bounds.left).toList();
    expect(leftEnds.where((x) => x == 0), hasLength(2));

    // One swipe is one undo step.
    final action = EditAction.replace('p', before, page.strokes);
    action.revert(page);
    expect(page.strokes, [a, b, c]);
    action.apply(page);
    expect(page.strokes, hasLength(5));
  });

  test('eraser removes a small mark entirely and ignores far strokes', () {
    final dot = Stroke(color: 0xFF000000, width: 3)..add(50, 50, 0.5);
    final short = line(48, 60, 52, 60);
    final far = line(500, 500, 600, 600);
    final page = NotebookPage(id: 'p', strokes: [dot, short, far]);
    expect(
      eraseAlong(page, const Offset(50, 50), const Offset(50, 60), 10),
      isTrue,
    );
    expect(page.strokes, [far]);
    expect(
      eraseAlong(page, const Offset(0, 0), const Offset(10, 10), 10),
      isFalse,
    );
    expect(page.strokes, [far]);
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
    expect(() => NoteStore.parseBackup('{"hello": 1}'), throwsFormatException);
    expect(() => NoteStore.parseBackup('not json'), throwsFormatException);
    final nb = Notebook(
      id: 'n',
      name: 'Bio',
      color: 1,
      paper: PaperStyle.grid,
      pageIds: ['p'],
      createdAt: 0,
      updatedAt: 0,
    );
    final text = jsonEncode({
      'app': 'notebooks',
      'version': 1,
      'notebooks': [
        {
          ...nb.toJson(),
          'pages': [
            NotebookPage(id: 'p', strokes: [line(0, 0, 1, 1)]).toJson(),
          ],
        },
      ],
    });
    final items = NoteStore.parseBackup(text);
    expect(items.single.$1.name, 'Bio');
    expect(items.single.$1.paper, PaperStyle.grid);
    expect(items.single.$2.single.strokes.length, 1);
    // Backups made before the app was renamed still import.
    final old = text.replaceFirst('"app":"notebooks"', '"app":"class_notes"');
    expect(old, isNot(text));
    expect(NoteStore.parseBackup(old).single.$1.name, 'Bio');
  });
}
