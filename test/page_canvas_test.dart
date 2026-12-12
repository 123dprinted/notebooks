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

  Future<void> pump(WidgetTester tester, {bool panning = false}) {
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
                tool: Tool.pen,
                color: 0xFF000000,
                width: 3,
                fingerDraws: false,
                panning: panning,
              ),
              penDown: ValueNotifier(false),
              pinching: ValueNotifier(false),
              onAction: (_, a) => actions.add(a),
              onDoubleTap: () => doubleTaps++,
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
  });

  /// Touches down at [start] (ms) for [held] ms, going through [path] (a
  /// point every 40 ms) and resting at its end, then lifts.
  Future<void> touch(
    WidgetTester tester,
    int start,
    int held, [
    List<Offset> path = const [],
  ]) async {
    final c = tester.getCenter(find.byType(PageCanvas));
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
    await tester.pump(const Duration(milliseconds: 400));
  }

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
