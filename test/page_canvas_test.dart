import 'package:class_notes/editing.dart';
import 'package:class_notes/models.dart';
import 'package:class_notes/page_canvas.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late PageModel model;
  late List<EditAction> actions;
  late int doubleTaps;
  late Offset panned;
  late int panEnds;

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
