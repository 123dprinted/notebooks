import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'editing.dart';
import 'models.dart';
import 'painting.dart';

enum Tool {
  pen,
  eraser,

  /// Drag a box around part of a page (to ask AI about it).
  select,

  /// Draw a loop around writing, then drag it somewhere else.
  lasso,
}

/// The current tool choice, passed down to every page.
class ToolSettings {
  const ToolSettings({
    required this.tool,
    required this.color,
    required this.width,
    required this.fingerDraws,
    this.eraserRadius = 14,
    this.panning = false,
  });

  final Tool tool;
  final int color;
  final double width;
  final bool fingerDraws;

  /// In page units. The notebook shrinks it when zoomed in, so the eraser
  /// stays the same size on screen.
  final double eraserRadius;

  /// The pen moves the notebook instead of drawing (double-tap toggles).
  final bool panning;
}

/// Moving the notebook with the pen (while [ToolSettings.panning]):
/// [update] gets each move in logical pixels, [end] the pen's speed at
/// lift-off (px/s). Both directions at once, unlike the scroll views.
class PenPan {
  const PenPan({required this.start, required this.update, required this.end});

  final VoidCallback start;
  final ValueChanged<Offset> update;
  final ValueChanged<Offset> end;
}

/// A tap's effect, held back for a moment in case it is the first half of
/// a double tap (which takes it back).
class _Tap {
  _Tap(this.at, this.time, this.commit, this.revert);

  /// Where (global) and when the pen lifted.
  final Offset at;
  final Duration time;
  final VoidCallback commit;
  final VoidCallback revert;

  /// Whether a touch landing at [downAt], [downTime] makes a double tap.
  bool pairs(Offset downAt, Duration downTime) =>
      downTime - time <= DoubleTap.gap &&
      (downAt - at).distance <= DoubleTap.reach;
}

/// Double-tapping the page with the pen toggles moving the page around.
abstract final class DoubleTap {
  /// The longest a tap can last.
  static const tapTime = Duration(milliseconds: 180);

  /// The longest wait between the first lift and the second touch.
  static const gap = Duration(milliseconds: 300);

  /// How close (logical px) the second tap must land to the first.
  static const reach = 14.0;

  /// How far (logical px) the pen may move during a tap. Further is a short
  /// stroke: the stem of an i, a dash of an equals sign. (While panning
  /// there is nothing to write, so there [PenHold.slop] is the limit.)
  static const still = 4.0;

  /// Taps this soon after a stroke are part of the writing (a colon, say).
  static const writing = Duration(milliseconds: 700);
}

/// What happens when the pen is held still on a page: the tool menu opens
/// at [start], follows the pen with [move] (slide onto a button) and gets
/// [end] when the pen lifts (null if the touch was cancelled). Positions
/// are global.
class PenHold {
  const PenHold({required this.start, required this.move, required this.end});

  final ValueChanged<Offset> start;
  final ValueChanged<Offset> move;
  final ValueChanged<Offset?> end;

  /// How long the pen must stay put before the menu opens.
  static const delay = Duration(milliseconds: 200);

  /// The same just after writing, when a still pen is more likely a period
  /// or the dot on an i; [writing] is how long "just after" lasts.
  static const delayWriting = Duration(milliseconds: 500);
  static const writing = Duration(milliseconds: 1500);

  /// How far (logical px) a pen held still may tremble. Once it has gone
  /// further, the touch is writing, however small, and never opens the menu.
  static const still = 3.0;

  /// How far it may go and still count as a tap, or as not having chosen
  /// anything in the menu.
  static const slop = 8.0;
}

/// A page plus a way to tell painters it changed.
///
/// It also keeps the page's paper and ink recorded as a [ui.Picture] in page
/// coordinates. Painting replays it at any size, so a zoom (which repaints
/// every frame during a pinch) doesn't rebuild every stroke's path.
class PageModel extends ChangeNotifier {
  PageModel(this.page);
  final NotebookPage page;

  ui.Picture? _picture;
  PaperStyle? _pictureFor;

  /// Strokes being dragged with the lasso: left out of [picture], as they
  /// are drawn where the pen has them.
  Set<Stroke> _lifted = const {};

  void lift(Set<Stroke> strokes) {
    _lifted = strokes;
    changed();
  }

  /// Puts lifted strokes back without repainting now (for a page that is
  /// going away mid-drag).
  void dropLifted() {
    _lifted = const {};
    _dropPicture();
  }

  /// Call after changing [page]'s strokes.
  void changed() {
    _dropPicture();
    notifyListeners();
  }

  ui.Picture picture(PaperStyle paper) {
    final cached = _picture;
    if (cached != null && _pictureFor == paper) return cached;
    _dropPicture();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      const Rect.fromLTWH(0, 0, kPageWidth, kPageHeight),
    );
    paintPaper(canvas, paper);
    for (final stroke in page.strokes) {
      if (!_lifted.contains(stroke)) paintStroke(canvas, stroke);
    }
    _pictureFor = paper;
    return _picture = recorder.endRecording();
  }

  void _dropPicture() {
    _picture?.dispose();
    _picture = null;
  }

  @override
  void dispose() {
    _dropPicture();
    super.dispose();
  }
}

/// One sheet of paper you can draw on. Apple Pencil (and mouse) always
/// draw; fingers draw only when [ToolSettings.fingerDraws] is on, and
/// otherwise scroll the notebook.
class PageCanvas extends StatefulWidget {
  const PageCanvas({
    super.key,
    required this.model,
    required this.paper,
    required this.settings,
    required this.penDown,
    required this.pinching,
    required this.onAction,
    this.selection,
    this.onSelect,
    this.selectionBadge,
    this.lasso,
    this.onLasso,
    this.hold,
    this.onDoubleTap,
    this.pan,
  });

  final PageModel model;
  final PaperStyle paper;
  final ToolSettings settings;
  final ValueNotifier<bool> penDown;

  /// True while two fingers are on the notebook (pinch zoom). Finger
  /// drawing stops then, so a pinch doesn't leave a stray line.
  final ValueListenable<bool> pinching;
  final void Function(PageModel model, EditAction action) onAction;

  /// The selected area on this page (page coordinates), if any.
  final Rect? selection;

  /// Called when a select drag ends, with the area, or with null for a tap
  /// (which clears the selection).
  final ValueChanged<Rect?>? onSelect;

  /// Shown over the top-left corner of [selection] (the Ask AI button).
  /// It sits outside the drawing area's pointer handling, so tapping it
  /// doesn't start a new selection.
  final Widget? selectionBadge;

  /// The strokes on this page picked with the lasso, if any. Dragging them
  /// moves them.
  final Set<Stroke>? lasso;

  /// Called when the lasso picked strokes, with the moved copies after a
  /// drag, and with null when nothing is picked any more.
  final ValueChanged<Set<Stroke>?>? onLasso;

  /// Holding the pen still opens the tool menu through this.
  final PenHold? hold;

  /// Called when the pen double-taps the page. The taps leave no ink.
  final VoidCallback? onDoubleTap;

  /// Moves the notebook while panning.
  final PenPan? pan;

  /// The badge's size; it is centered on the corner, kept on the page.
  static const badgeSize = 44.0;

  @override
  State<PageCanvas> createState() => _PageCanvasState();
}

class _PageCanvasState extends State<PageCanvas> {
  final _live = _LiveLayer();
  int? _pointer;
  PointerDeviceKind? _pointerKind;
  Tool? _activeTool;
  double _scale = 1;
  Offset? _lastErase;

  /// The page's strokes when the current eraser swipe began, for undo.
  List<Stroke>? _eraseBefore;
  bool _erasedAny = false;

  /// Where the current select drag began.
  Offset? _selectStart;

  /// The lassoed strokes this touch is moving, and where it took hold of
  /// them (page coordinates).
  Set<Stroke>? _moving;
  Offset _grabbedAt = Offset.zero;

  /// How far (logical px) outside the lassoed strokes' box still takes hold
  /// of them: a lone digit is a small thing to hit.
  static const _grabReach = 16.0;

  /// Runs while the pen is held still after touching down.
  Timer? _holdTimer;
  Offset? _downAt;
  Offset? _lastAt;

  /// True once a hold opened the tool menu: the rest of this touch goes to
  /// the menu.
  bool _holding = false;

  /// When the pen last finished drawing or erasing something here.
  Duration? _inkTime;

  /// When the pen last finished a stroke, not just a dot.
  Duration? _strokeTime;

  /// The furthest the current touch got from where it began (logical px).
  double _strayed = 0;

  /// When the current touch began and ended, whether it strayed past
  /// [PenHold.slop], and whether it moves the notebook instead of drawing.
  Duration _downTime = Duration.zero;
  Duration _upTime = Duration.zero;
  bool _wandered = false;
  bool _panTouch = false;

  /// While a pan touch moves the notebook: where it was last, and its speed.
  Offset? _panAt;
  VelocityTracker? _panSpeed;

  /// The last tap, until it is committed or a second tap takes it back.
  _Tap? _lastTap;
  Timer? _tapTimer;

  @override
  void initState() {
    super.initState();
    widget.pinching.addListener(_onPinching);
    _live
      ..selection = widget.selection
      ..lassoed = inkBounds(widget.lasso ?? const {});
  }

  @override
  void didUpdateWidget(PageCanvas old) {
    super.didUpdateWidget(old);
    if (old.selection != widget.selection) {
      _live
        ..selection = widget.selection
        ..update();
    }
    if (!identical(old.lasso, widget.lasso)) {
      _live
        ..lassoed = inkBounds(widget.lasso ?? const {})
        ..update();
    }
    if (old.pinching != widget.pinching) {
      old.pinching.removeListener(_onPinching);
      widget.pinching.addListener(_onPinching);
    }
  }

  @override
  void dispose() {
    widget.pinching.removeListener(_onPinching);
    _holdTimer?.cancel();
    _tapTimer?.cancel();
    // Keep a tap still waiting to be committed (once this frame is done).
    final tap = _lastTap;
    if (tap != null) scheduleMicrotask(tap.commit);
    if (_moving != null) widget.model.dropLifted();
    _live.dispose();
    super.dispose();
  }

  void _onPinching() {
    final pointer = _pointer;
    if (widget.pinching.value &&
        pointer != null &&
        _pointerKind == PointerDeviceKind.touch) {
      _finish(pointer, cancelled: true);
    }
  }

  bool _accepts(PointerEvent e) => switch (e.kind) {
    PointerDeviceKind.stylus ||
    PointerDeviceKind.invertedStylus ||
    PointerDeviceKind.mouse => true,
    PointerDeviceKind.touch =>
      widget.settings.fingerDraws && !widget.pinching.value,
    _ => false,
  };

  double _pressure(PointerEvent e) {
    if (e.kind != PointerDeviceKind.stylus &&
        e.kind != PointerDeviceKind.invertedStylus) {
      return 0.5;
    }
    final range = e.pressureMax - e.pressureMin;
    if (range <= 0) return 0.5;
    final p = (e.pressure - e.pressureMin) / range;
    if (p <= 0) return 0.5; // Device reports no pressure.
    return p.clamp(0.05, 1.0);
  }

  Offset _toPage(Offset local) => local / _scale;

  static bool _isPen(PointerDeviceKind? kind) =>
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus ||
      kind == PointerDeviceKind.mouse;

  void _down(PointerDownEvent e) {
    if (!_accepts(e)) return;
    if (e.kind == PointerDeviceKind.mouse && e.buttons != kPrimaryButton) {
      return;
    }
    final current = _pointer;
    if (current != null) {
      // Fingers never interrupt a stroke.
      if (!_isPen(e.kind)) return;
      // There is only one pencil, so a new pencil touch means the end of the
      // last stroke hasn't arrived yet (Safari can deliver it late when you
      // write fast). Keep that stroke and start this one. A pencil also
      // replaces a stroke a finger had started.
      _finish(current, cancelled: !_isPen(_pointerKind));
    }
    _pointer = e.pointer;
    _pointerKind = e.kind;
    _downAt = _lastAt = e.position;
    _downTime = e.timeStamp;
    _wandered = false;
    _strayed = 0;
    // A touch that can't be the second half of a double tap settles the
    // last tap now, so strokes keep their order.
    final last = _lastTap;
    if (last != null && !last.pairs(e.position, e.timeStamp)) _flushTap();
    final pos = _toPage(e.localPosition);
    final lasso = widget.lasso;
    // Taking hold of lassoed writing: resting the pen on it before dragging
    // mustn't open the menu.
    final grabs =
        !widget.settings.panning &&
        widget.settings.tool == Tool.lasso &&
        e.kind != PointerDeviceKind.invertedStylus &&
        lasso != null &&
        (_live.lassoed?.inflate(_grabReach / _scale).contains(pos) ?? false);
    if (widget.hold != null && !grabs) {
      final ink = _inkTime;
      final writing = ink != null && e.timeStamp - ink < PenHold.writing;
      _holdTimer = Timer(
        writing ? PenHold.delayWriting : PenHold.delay,
        _startHold,
      );
    }
    _panTouch = widget.settings.panning;
    _panAt = null;
    _panSpeed = null;
    // The notebook's scroll views move the page for this touch; it only
    // watches for a hold or a double tap.
    if (_panTouch) return;
    widget.penDown.value = true;
    final eraser =
        widget.settings.tool == Tool.eraser ||
        e.kind == PointerDeviceKind.invertedStylus;
    final tool = eraser ? Tool.eraser : widget.settings.tool;
    _activeTool = tool;
    if (grabs) {
      _moving = lasso;
      _grabbedAt = pos;
    } else if (tool == Tool.lasso) {
      _live.loop = [pos];
      _live.update();
    } else if (tool == Tool.select) {
      _selectStart = pos;
      _live.selecting = Rect.fromPoints(pos, pos);
      _live.update();
    } else if (eraser) {
      _eraseBefore = List.of(widget.model.page.strokes);
      _erasedAny = false;
      _lastErase = pos;
      _eraseTo(pos);
    } else {
      _live.stroke = Stroke(
        color: widget.settings.color,
        width: widget.settings.width,
      )..add(pos.dx, pos.dy, _pressure(e));
      _live.update();
    }
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    _lastAt = e.position;
    if (_holding) {
      widget.hold?.move(e.position);
      return;
    }
    final downAt = _downAt;
    if (!_wandered && downAt != null) {
      final strayed = (e.position - downAt).distance;
      _strayed = math.max(_strayed, strayed);
      if (strayed > PenHold.still) {
        _holdTimer?.cancel();
        _holdTimer = null;
      }
      if (strayed > PenHold.slop) _wandered = true;
    }
    if (_panTouch) {
      // Only once the pen has left its spot, so a hold or tap holds still.
      if (_wandered && !_holding) {
        if (_panAt == null) {
          _panAt = downAt;
          _panSpeed = VelocityTracker.withKind(e.kind);
          widget.pan?.start();
        }
        _panSpeed!.addPosition(e.timeStamp, e.position);
        widget.pan?.update(e.position - _panAt!);
        _panAt = e.position;
      }
      return;
    }
    final pos = _toPage(e.localPosition);
    if (_activeTool == Tool.eraser) {
      _eraseTo(pos);
      return;
    }
    if (_activeTool == Tool.lasso) {
      _lassoTo(pos, (e.position - (downAt ?? e.position)).distance);
      return;
    }
    if (_activeTool == Tool.select) {
      final start = _selectStart;
      if (start != null) {
        _live.selecting = Rect.fromPoints(start, pos);
        _live.update();
      }
      return;
    }
    final stroke = _live.stroke;
    if (stroke == null) return;
    final last = stroke.pointAt(stroke.length - 1);
    if ((pos - last).distance < 0.6) return;
    stroke.add(pos.dx, pos.dy, _pressure(e));
    _live.update();
  }

  /// The pen, [strayed] logical px from where it landed, moves the lassoed
  /// strokes or goes on with the loop.
  void _lassoTo(Offset pos, double strayed) {
    final moving = _moving;
    final box = _live.lassoed;
    if (moving == null) {
      final loop = _live.loop;
      if (loop == null || (pos - loop.last).distance < 1) return;
      loop.add(pos);
    } else if (box != null) {
      if (_live.lifted == null) {
        // Not for a tap's trembling.
        if (strayed <= PenHold.still) return;
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        for (final stroke in widget.model.page.strokes) {
          if (moving.contains(stroke)) paintStroke(canvas, stroke);
        }
        _live.lifted = recorder.endRecording();
        widget.model.lift(moving);
      }
      _live.liftedBy = keepOnPage(box, pos - _grabbedAt);
    }
    _live.update();
  }

  void _eraseTo(Offset pos) {
    final radius = widget.settings.eraserRadius;
    final changed = eraseAlong(
      widget.model.page,
      _lastErase ?? pos,
      pos,
      radius,
    );
    _lastErase = pos;
    _live.eraser = pos;
    _live.eraserRadius = radius;
    _live.update();
    if (changed) {
      _erasedAny = true;
      widget.model.changed();
    }
  }

  /// The pen stayed put: undo what the touch did so far (a dot, a bit of
  /// erasing, a tiny box) and open the tool menu.
  void _startHold() {
    _holdTimer = null;
    final at = _lastAt;
    if (_pointer == null || at == null) return;
    switch (_activeTool) {
      case Tool.eraser:
        final before = _eraseBefore;
        if (_erasedAny && before != null) {
          widget.model.page.strokes
            ..clear()
            ..addAll(before);
          widget.model.changed();
        }
        _eraseBefore = null;
        _erasedAny = false;
        _lastErase = null;
        _live.eraser = null;
      case Tool.select:
        _live.selecting = null;
        _selectStart = null;
      case Tool.lasso:
        _live.loop = null;
      case Tool.pen || null:
        _live.stroke = null;
    }
    _activeTool = null;
    _holding = true;
    _live.update();
    widget.hold?.start(at);
  }

  void _finish(int pointer, {required bool cancelled}) {
    if (pointer != _pointer) return;
    _pointer = null;
    _pointerKind = null;
    widget.penDown.value = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    final panTouch = _panTouch;
    _panTouch = false;
    final panSpeed = _panSpeed;
    if (_panAt != null && panSpeed != null) {
      _panAt = null;
      _panSpeed = null;
      widget.pan?.end(
        cancelled ? Offset.zero : panSpeed.getVelocity().pixelsPerSecond,
      );
    }
    if (_holding) {
      _holding = false;
      widget.hold?.end(cancelled ? null : _lastAt);
      return;
    }
    final stroke = _strokeTime;
    final writing =
        !panTouch && stroke != null && _downTime - stroke < DoubleTap.writing;
    final isTap =
        widget.onDoubleTap != null &&
        !cancelled &&
        !writing &&
        _strayed <= (panTouch ? PenHold.slop : DoubleTap.still) &&
        _upTime >= _downTime &&
        _upTime - _downTime <= DoubleTap.tapTime;
    final last = _lastTap;
    final downAt = _downAt;
    final isDouble =
        isTap &&
        last != null &&
        downAt != null &&
        last.pairs(downAt, _downTime);
    if (isDouble) {
      // Take back both taps (a dot, a bit of erasing) and switch modes.
      _tapTimer?.cancel();
      _lastTap = null;
      _endTouch(panTouch: panTouch, cancelled: true);
      last.revert();
      widget.onDoubleTap!();
      return;
    }
    if (!panTouch && !cancelled) {
      // The lift may not have arrived (see _down).
      _inkTime = _upTime > _downTime ? _upTime : _downTime;
      if (_activeTool == Tool.pen && _strayed > DoubleTap.still) {
        _strokeTime = _inkTime;
      }
    }
    _flushTap();
    final (commit, revert) = _endTouch(
      panTouch: panTouch,
      cancelled: cancelled,
      tap: isTap,
    );
    if (isTap && _lastAt != null) {
      _lastTap = _Tap(_lastAt!, _upTime, commit, revert);
      _tapTimer = Timer(DoubleTap.gap, _flushTap);
    } else {
      commit();
    }
  }

  /// Commits the waiting tap, if any.
  void _flushTap() {
    _tapTimer?.cancel();
    _tapTimer = null;
    final tap = _lastTap;
    _lastTap = null;
    tap?.commit();
  }

  /// Ends what the touch was doing. Returns how to commit it (record the
  /// stroke or erasing for undo) and how to take it back instead.
  (VoidCallback, VoidCallback) _endTouch({
    required bool panTouch,
    required bool cancelled,
    bool tap = false,
  }) {
    void none() {}
    final tool = _activeTool;
    _activeTool = null;
    if (panTouch || tool == null) return (none, none);
    final model = widget.model;
    switch (tool) {
      case Tool.select:
        final rect = _live.selecting;
        _live.selecting = null;
        _selectStart = null;
        _live.update();
        if (!cancelled && rect != null) {
          const page = Rect.fromLTWH(0, 0, kPageWidth, kPageHeight);
          final area = rect.intersect(page);
          // A tap (or a sliver) clears the selection instead.
          final big = area.width >= 12 && area.height >= 12;
          widget.onSelect?.call(big ? area : null);
        }
        return (none, none);
      case Tool.lasso:
        final loop = _live.loop;
        _live.loop = null;
        final moving = _moving;
        _moving = null;
        if (moving == null) {
          _live.update();
          if (cancelled || loop == null) return (none, none);
          // A tap lets go of the strokes, unless it turns out to be half of
          // a double tap.
          if (tap) return (() => widget.onLasso?.call(null), none);
          final caught = strokesInLoop(model.page, loop);
          widget.onLasso?.call(caught.isEmpty ? null : caught);
          return (none, none);
        }
        if (_live.lifted == null) return (none, none);
        final by = _live.liftedBy;
        _live.dropLifted();
        if (!cancelled && !tap && by != Offset.zero) {
          final before = List.of(model.page.strokes);
          final moved = moveStrokes(model.page, moving, by);
          // Already here, so the box doesn't jump back for a frame.
          _live.lassoed = inkBounds(moved);
          widget.onAction(
            model,
            EditAction.replace(model.page.id, before, model.page.strokes),
          );
          widget.onLasso?.call(moved);
        }
        model.lift(const {});
        _live.update();
        return (none, none);
      case Tool.eraser:
        final before = _eraseBefore;
        final erased = _erasedAny;
        _eraseBefore = null;
        _erasedAny = false;
        _lastErase = null;
        _live.eraser = null;
        _live.update();
        if (!erased || before == null) return (none, none);
        void restore() {
          model.page.strokes
            ..clear()
            ..addAll(before);
          model.changed();
        }

        if (cancelled) {
          restore();
          return (none, none);
        }
        final after = List.of(model.page.strokes);
        return (
          () => widget.onAction(
            model,
            EditAction.replace(model.page.id, before, after),
          ),
          restore,
        );
      case Tool.pen:
        final stroke = _live.stroke;
        _live.stroke = null;
        if (stroke == null || cancelled) {
          _live.update();
          return (none, none);
        }
        // Shown from the live layer until committed.
        _live.pending.add(stroke);
        _live.update();
        void drop() {
          _live.pending.remove(stroke);
          if (mounted) _live.update();
        }

        return (
          () {
            drop();
            model.page.strokes.add(stroke);
            model.changed();
            widget.onAction(model, EditAction.add(model.page.id, stroke));
          },
          drop,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _scale = constraints.maxWidth / kPageWidth;
        _live.selectionColor =
            Look.of(context).onPaper ?? Theme.of(context).colorScheme.primary;
        final canvas = Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: (e) {
            if (e.pointer == _pointer) {
              _lastAt = e.position;
              _upTime = e.timeStamp;
            }
            _finish(e.pointer, cancelled: false);
          },
          onPointerCancel: (e) => _finish(e.pointer, cancelled: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _PagePainter(widget.model, widget.paper),
                ),
              ),
              RepaintBoundary(child: CustomPaint(painter: _LivePainter(_live))),
            ],
          ),
        );
        final badge = widget.selectionBadge;
        final selection = widget.selection;
        if (badge == null || selection == null) return canvas;
        const size = PageCanvas.badgeSize;
        final maxX = math.max(0.0, constraints.maxWidth - size);
        final maxY = math.max(0.0, constraints.maxHeight - size);
        return Stack(
          fit: StackFit.expand,
          children: [
            canvas,
            Positioned(
              left: (selection.left * _scale - size / 2).clamp(0.0, maxX),
              top: (selection.top * _scale - size / 2).clamp(0.0, maxY),
              width: size,
              height: size,
              child: badge,
            ),
          ],
        );
      },
    );
  }
}

/// What is being drawn right now, before it is added to the page.
class _LiveLayer extends ChangeNotifier {
  Stroke? stroke;

  /// Finished taps (dots) waiting to see if they are a double tap.
  final pending = <Stroke>[];
  Offset? eraser;
  double eraserRadius = 14;

  /// The box being dragged with the select tool, and the finished one.
  Rect? selecting;
  Rect? selection;
  Color selectionColor = const Color(0xFF3F51B5);

  /// The loop being drawn with the lasso, and the box around what it caught.
  List<Offset>? loop;
  Rect? lassoed;

  /// The caught strokes while they are dragged, and how far.
  ui.Picture? lifted;
  Offset liftedBy = Offset.zero;

  void dropLifted() {
    lifted?.dispose();
    lifted = null;
    liftedBy = Offset.zero;
  }

  void update() => notifyListeners();

  @override
  void dispose() {
    dropLifted();
    super.dispose();
  }
}

class _PagePainter extends CustomPainter {
  _PagePainter(this.model, this.paper) : super(repaint: model);

  final PageModel model;
  final PaperStyle paper;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / kPageWidth;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.drawPicture(model.picture(paper));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PagePainter old) =>
      old.model != model || old.paper != paper;
}

class _LivePainter extends CustomPainter {
  _LivePainter(this.live) : super(repaint: live);

  final _LiveLayer live;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / kPageWidth;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    for (final dot in live.pending) {
      paintStroke(canvas, dot);
    }
    final stroke = live.stroke;
    if (stroke != null) paintStroke(canvas, stroke);
    final box = live.selecting ?? live.selection;
    if (box != null) _paintSelection(canvas, box, scale, live.selectionColor);
    final lassoed = live.lassoed;
    if (lassoed != null && live.loop == null) {
      canvas.save();
      canvas.translate(live.liftedBy.dx, live.liftedBy.dy);
      final lifted = live.lifted;
      if (lifted != null) canvas.drawPicture(lifted);
      _paintSelection(
        canvas,
        lassoed.inflate(6 / scale),
        scale,
        live.selectionColor,
      );
      canvas.restore();
    }
    final loop = live.loop;
    if (loop != null) _paintLoop(canvas, loop, scale, live.selectionColor);
    final eraser = live.eraser;
    if (eraser != null) {
      canvas.drawCircle(
        eraser,
        live.eraserRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale
          ..color = const Color(0x99606060),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LivePainter old) => old.live != live;

  /// The lasso's line so far, and a fainter one showing how it will close.
  static void _paintLoop(
    Canvas canvas,
    List<Offset> loop,
    double scale,
    Color c,
  ) {
    if (loop.length < 2) return;
    final line = Paint()
      ..color = c
      ..strokeWidth = 2 / scale
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()..addPolygon(loop, false);
    canvas.drawPath(path, Paint()..color = c.withValues(alpha: 0.08));
    canvas.drawPath(path, line);
    canvas.drawLine(
      loop.last,
      loop.first,
      line..color = c.withValues(alpha: 0.35),
    );
  }

  /// A tinted box with a dashed outline, the same thickness at any zoom.
  static void _paintSelection(Canvas canvas, Rect box, double scale, Color c) {
    final rect = Rect.fromLTRB(
      box.left,
      box.top,
      math.max(box.right, box.left + 1),
      math.max(box.bottom, box.top + 1),
    );
    canvas.drawRect(rect, Paint()..color = c.withValues(alpha: 0.08));
    final paint = Paint()
      ..color = c
      ..strokeWidth = 1.5 / scale
      ..style = PaintingStyle.stroke;
    final dash = 6 / scale, gap = 4 / scale;
    void dashed(Offset a, Offset b) {
      final length = (b - a).distance;
      final dir = (b - a) / length;
      for (var d = 0.0; d < length; d += dash + gap) {
        final end = math.min(d + dash, length);
        canvas.drawLine(a + dir * d, a + dir * end, paint);
      }
    }

    dashed(rect.topLeft, rect.topRight);
    dashed(rect.topRight, rect.bottomRight);
    dashed(rect.bottomRight, rect.bottomLeft);
    dashed(rect.bottomLeft, rect.topLeft);
  }
}
