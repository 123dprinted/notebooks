// The frame shared by the cards that float over the pages (the AI chat and
// the document viewer): a rounded card you resize by dragging its corner
// handle or, if [FloatingFrame.pinchResize], by pinching it with two
// fingers. The card's content says whether a pinch is going on, so it can
// stop scrolling meanwhile.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class FloatingFrame extends StatefulWidget {
  const FloatingFrame({
    super.key,
    required this.size,
    required this.onResize,
    required this.onResizeBy,
    required this.builder,
    this.pinchResize = true,
  });

  /// Whether a two-finger pinch resizes the card (the document viewer uses
  /// pinching to zoom instead).
  final bool pinchResize;

  final Size size;

  /// A pinch sets a new size; the corner handle moves the corner.
  final ValueChanged<Size> onResize;
  final ValueChanged<Offset> onResizeBy;

  /// Builds the content; `pinching` is true while two fingers resize it.
  final Widget Function(BuildContext context, bool pinching) builder;

  @override
  State<FloatingFrame> createState() => _FloatingFrameState();
}

class _FloatingFrameState extends State<FloatingFrame> {
  /// Fingers on the card, for pinch-to-resize.
  final _touches = <int, Offset>{};
  Size? _pinchSize;
  double _pinchSpan = 1;

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch || !widget.pinchResize) return;
    _touches[e.pointer] = e.position;
    if (_touches.length == 2) {
      final [a, b] = _touches.values.toList();
      setState(() {
        _pinchSize = widget.size;
        _pinchSpan = math.max((a - b).distance, 1);
      });
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    _touches[e.pointer] = e.position;
    final start = _pinchSize;
    if (start == null || _touches.length < 2) return;
    final [a, b, ...] = _touches.values.toList();
    widget.onResize(start * ((a - b).distance / _pinchSpan));
  }

  void _up(PointerEvent e) {
    _touches.remove(e.pointer);
    if (_touches.length < 2 && _pinchSize != null) {
      setState(() => _pinchSize = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cardShape = theme.cardTheme.shape;
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Stack(
        children: [
          Material(
            elevation: 10,
            color: scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: cardShape is RoundedRectangleBorder
                  ? cardShape.borderRadius
                  : BorderRadius.circular(16),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox.fromSize(
              size: widget.size,
              child: widget.builder(context, _pinchSize != null),
            ),
          ),
          // Corner handle, for resizing with a mouse or the Pencil.
          Positioned(
            right: 0,
            bottom: 0,
            child: GestureDetector(
              onPanUpdate: (d) => widget.onResizeBy(d.delta),
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeDownRight,
                child: SizedBox.square(
                  // Big enough to grab with a finger.
                  dimension: 32,
                  child: CustomPaint(
                    painter: _GripPainter(scheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Three short diagonal lines in the card's bottom-right corner.
class _GripPainter extends CustomPainter {
  _GripPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    for (final d in [6.0, 11.0, 16.0]) {
      canvas.drawLine(
        Offset(size.width - 4, size.height - 4 - d),
        Offset(size.width - 4 - d, size.height - 4),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}
