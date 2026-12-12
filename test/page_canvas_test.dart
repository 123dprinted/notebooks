import 'package:notebooks/editing.dart';
import 'package:notebooks/models.dart';
import 'package:notebooks/page_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late PageModel model;
  late List<EditAction> actions;
  late int doubleTaps;
  late Offset panned;
  late int panEnds;
  late int holds;

  late Set<Stroke>? lasso;

  Future<void> pump(
    WidgetTester tester, {
    bool panning = false,
    Tool tool = Tool.pen,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 500,
            height: 647,
            child: PageCanvas(
              model: model,
              paper: PaperStyle.blank,
              settings: ToolSettings(
                tool: tool,
                color: 0xFF000000,
                width: 3,
                fingerDraws: false,
                panning: panning,
              ),
              penDown: ValueNotifier(false),
              pinching: ValueNotifier(false),
              onAction: (_, a) => actions.add(a),
              onDoubleTap: () => doubleTaps++,
              lasso: lasso,
              onLasso: (s) => lasso = s,
              hold: PenHold(start: (_) => holds++, move: (_) {}, end: (_) {}),
              pan: PenPan(
                start: () {},
                update: (d) => panned += d,
                end: (_) => panEnds++,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, Offset at) async {
    final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    await tester.pump(const Duration(milliseconds: 60));
    await g.up();
  }

  setUp(() {
    model = PageModel(NotebookPage(id: 'p'));
    actions = [];
    doubleTaps = 0;
    panned = Offset.zero;
    panEnds = 0;
    holds = 0;
    lasso = null;
  });

  /// Touches down at [start] (ms) for [held] ms, going through [path] (a
  /// point every 40 ms) and resting at its end, then lifts.
  Future<void> touch(
    WidgetTester tester,
    int start,
    int held, [
    List<Offset> path = const [],
    Offset from = Offset.zero,
    int rest = 400,
  ]) async {
    final c = tester.getCenter(find.byType(PageCanvas)) + from;
    final g = await tester.createGesture(kind: PointerDeviceKind.stylus);
    await g.down(c, timeStamp: Duration(milliseconds: start));
    const step = 40;
    for (final (i, p) in path.indexed) {
      await tester.pump(Duration(milliseconds: step));
      await g.moveTo(
        c + p,
        timeStamp: Duration(milliseconds: start + step * (i + 1)),
      );
    }
    await tester.pump(Duration(milliseconds: held - step * path.length));
    await g.up(timeStamp: Duration(milliseconds: start + held));
    await tester.pump(Duration(milliseconds: rest));
  }

  group('lasso', () {
    // The canvas is 500 px wide, so page units are half a pixel. Touches
    // start at its center: (500, 600) in page units, as the test window is
    // only 600 px high.
    Stroke line(double x, double y) => Stroke(color: 0xFF000000, width: 3)
      ..add(x, y, 0.5)
      ..add(x + 40, y, 0.5);

    late Stroke inside, outside;

    setUp(() {
      inside = line(540, 680);
      outside = line(100, 100);
      model.page.strokes.addAll([inside, outside]);
    });

    const loop = [Offset(60, 0), Offset(60, 60), Offset(0, 60)];

    testWidgets('a loop picks the writing inside, a tap lets go', (
      tester,
    ) async {
      await pump(tester, tool: Tool.lasso);
      await touch(tester, 5000, 200, loop);
      expect(lasso, {inside});
      expect(model.page.strokes, [inside, outside]);
      expect(actions, isEmpty);

      await pump(tester, tool: Tool.lasso);
      final corner = tester.getTopLeft(find.byType(PageCanvas));
      await tap(tester, corner + const Offset(20, 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(lasso, isNull);
    });

    testWidgets('dragging moves it, as one undoable change', (tester) async {
      lasso = {inside};
      await pump(tester, tool: Tool.lasso);
      final at =
          tester.getTopLeft(find.byType(PageCanvas)) + const Offset(280, 340);
      final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
      // Resting on it first doesn't open the menu.
      await tester.pump(const Duration(milliseconds: 800));
      expect(holds, 0);
      await g.moveBy(const Offset(-30, 20));
      await tester.pump();
      await g.moveBy(const Offset(-70, 30));
      await tester.pump();
      // Nothing changes until the pen lifts.
      expect(model.page.strokes, [inside, outside]);
      await g.up();
      await tester.pump();

      final moved = model.page.strokes.first;
      expect(moved.points, [340, 780, 0.5, 380, 780, 0.5]);
      expect(model.page.strokes.last, outside);
      expect(lasso, {moved});
      actions.single.revert(model.page);
      expect(model.page.strokes, [inside, outside]);
      actions.single.apply(model.page);
      expect(model.page.strokes, [moved, outside]);
    });

    testWidgets('writing stops at the edge of the page', (tester) async {
      lasso = {inside};
      await pump(tester, tool: Tool.lasso);
      final at =
          tester.getTopLeft(find.byType(PageCanvas)) + const Offset(280, 340);
      final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
      await tester.pump(const Duration(milliseconds: 100));
      await g.moveBy(const Offset(2000, -2000));
      await g.up();
      await tester.pump(const Duration(milliseconds: 400));
      final box = inkBounds([model.page.strokes.first])!;
      expect(box.right, closeTo(kPageWidth, 0.01));
      expect(box.top, closeTo(0, 0.01));
    });

    testWidgets('an interrupted drag puts it back', (tester) async {
      lasso = {inside};
      await pump(tester, tool: Tool.lasso);
      final at =
          tester.getTopLeft(find.byType(PageCanvas)) + const Offset(280, 340);
      final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
      await g.moveBy(const Offset(50, 50));
      await g.cancel();
      await tester.pump(const Duration(milliseconds: 400));
      expect(model.page.strokes, [inside, outside]);
      expect(actions, isEmpty);
    });

    testWidgets('holding still off the writing opens the menu', (tester) async {
      lasso = {inside};
      await pump(tester, tool: Tool.lasso);
      final at =
          tester.getTopLeft(find.byType(PageCanvas)) + const Offset(20, 400);
      final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      expect(holds, 1);
      expect(lasso, {inside});
    });
  });

  testWidgets('a still pen opens the menu, trembling a little', (tester) async {
    await pump(tester);
    await touch(tester, 5000, 260, const [Offset(1, 1), Offset(-1, 2)]);
    expect(holds, 1);
    expect(model.page.strokes, isEmpty);
  });

  testWidgets('a tiny digit is ink, even if the pen rests on it', (
    tester,
  ) async {
    await pump(tester);
    // 6 px tall, and the pen rests at its end.
    await touch(tester, 5000, 1200, const [
      Offset(2, 1),
      Offset(3, 3),
      Offset(0, 6),
      Offset(3, 6),
      Offset(1, 1),
    ]);
    expect(holds, 0);
    expect(model.page.strokes, hasLength(1));
  });

  testWidgets('a slow period right after writing is ink', (tester) async {
    await pump(tester);
    await touch(tester, 5000, 150, const [Offset(10, 0), Offset(20, 0)]);
    await touch(tester, 5500, 350);
    expect(holds, 0);
    expect(model.page.strokes, hasLength(2));
    // Holding on still opens the menu.
    await touch(tester, 6500, 600);
    expect(holds, 1);
    // And after a pause it is quick again.
    await touch(tester, 9000, 260);
    expect(holds, 2);
    expect(model.page.strokes, hasLength(2));
  });

  testWidgets('a single tap leaves a dot', (tester) async {
    await pump(tester);
    final c = tester.getCenter(find.byType(PageCanvas));
    await tap(tester, c);
    await tester.pump(const Duration(milliseconds: 400));
    expect(model.page.strokes, hasLength(1));
    expect(actions, hasLength(1));
    expect(doubleTaps, 0);
  });

  testWidgets('a double tap leaves no ink and toggles', (tester) async {
    await pump(tester);
    final c = tester.getCenter(find.byType(PageCanvas));
    await tap(tester, c);
    await tester.pump(const Duration(milliseconds: 120));
    await tap(tester, c + const Offset(3, 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(doubleTaps, 1);
    expect(model.page.strokes, isEmpty);
    expect(actions, isEmpty);
  });

  testWidgets('a small equals sign is ink', (tester) async {
    await pump(tester);
    // Two dashes, 7 px long and 5 px apart, written fast.
    const dash = [Offset(4, 0), Offset(7, 0)];
    await touch(tester, 5000, 100, dash, Offset.zero, 120);
    await touch(tester, 5220, 100, dash, const Offset(0, 5));
    expect(doubleTaps, 0);
    expect(model.page.strokes, hasLength(2));
  });

  testWidgets('a small i is ink', (tester) async {
    await pump(tester);
    const stem = [Offset(0, 3), Offset(0, 6)];
    await touch(tester, 5000, 100, stem, Offset.zero, 120);
    await touch(tester, 5220, 50, const [], const Offset(0, -4));
    expect(doubleTaps, 0);
    expect(model.page.strokes, hasLength(2));
  });

  testWidgets('a colon right after a letter is ink', (tester) async {
    await pump(tester);
    const letter = [Offset(5, 10), Offset(10, 0)];
    await touch(tester, 5000, 120, letter, Offset.zero, 150);
    await touch(tester, 5270, 50, const [], const Offset(16, 2), 120);
    await touch(tester, 5440, 50, const [], const Offset(16, 9));
    expect(doubleTaps, 0);
    expect(model.page.strokes, hasLength(3));
    // After a pause, a double tap works again.
    await touch(tester, 6500, 50, const [], Offset.zero, 120);
    await touch(tester, 6670, 50, const [], const Offset(3, 2));
    expect(doubleTaps, 1);
    expect(model.page.strokes, hasLength(3));
  });

  testWidgets('taps far apart are two dots', (tester) async {
    await pump(tester);
    final c = tester.getCenter(find.byType(PageCanvas));
    await tap(tester, c);
    await tester.pump(const Duration(milliseconds: 120));
    await tap(tester, c + const Offset(60, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(doubleTaps, 0);
    expect(model.page.strokes, hasLength(2));
  });

  testWidgets('while panning the pen draws nothing', (tester) async {
    await pump(tester, panning: true);
    final c = tester.getCenter(find.byType(PageCanvas));
    final g = await tester.startGesture(c, kind: PointerDeviceKind.stylus);
    for (var i = 1; i <= 5; i++) {
      await g.moveBy(const Offset(20, 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(model.page.strokes, isEmpty);
    // It moved the page both ways at once, the whole distance.
    expect(panned, const Offset(100, 50));
    expect(panEnds, 1);
    // A double tap still switches back.
    await tap(tester, c);
    await tester.pump(const Duration(milliseconds: 120));
    await tap(tester, c);
    expect(doubleTaps, 1);
  });
}
