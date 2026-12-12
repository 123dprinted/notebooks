import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One button on the ring.
class RadialItem {
  const RadialItem({
    required this.label,
    required this.icon,
    required this.onPick,
    this.selected = false,
    this.enabled = true,
  });

  final String label;
  final Widget icon;

  /// Shown highlighted (the current tool, say).
  final bool selected;
  final bool enabled;
  final VoidCallback onPick;
}

/// Distance from the center to the middle of each button.
const double radialRadius = 84;

/// Each button's diameter.
const double radialButton = 52;

/// The whole menu's diameter.
const double radialSize = 2 * (radialRadius + radialButton / 2 + 10);

/// Inside this distance from the center, nothing is picked.
const double _deadZone = 34;

/// Which of [count] buttons (clockwise from the top) the point [delta]
/// (from the menu's center) points at, or null in the middle. Past the ring
/// it still counts by direction, so a flick toward a button picks it.
int? radialHit(Offset delta, int count) {
  if (count == 0 || delta.distance < _deadZone) return null;
  // Angle clockwise from straight up, 0..2π.
  final angle = (math.atan2(delta.dx, -delta.dy) + 2 * math.pi) % (2 * math.pi);
  final step = 2 * math.pi / count;
  return ((angle + step / 2) / step).floor() % count;
}

/// Whether [delta] is so far out that letting go there means "never mind".
bool radialOutside(Offset delta) =>
    delta.distance > radialRadius + radialButton / 2 + 48;

/// The ring of buttons, [radialSize] square. [hover] is the button the pen
/// is sliding over, if any; tapping a button picks it, tapping the middle
/// calls [onClose].
class RadialMenu extends StatelessWidget {
  const RadialMenu({
    super.key,
    required this.items,
    required this.hover,
    required this.onClose,
  });

  final List<RadialItem> items;
  final int? hover;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hovered = hover == null ? null : items[hover!];
    const c = radialSize / 2;
    return SizedBox.square(
      dimension: radialSize,
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.surfaceContainer.withValues(alpha: 0.94),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: const [
                  BoxShadow(blurRadius: 16, color: Color(0x40000000)),
                ],
              ),
            ),
          ),
          // The middle: the name of the button being slid over, or a close
          // button.
          Positioned(
            left: c - _deadZone,
            top: c - _deadZone,
            width: 2 * _deadZone,
            height: 2 * _deadZone,
            child: hovered != null
                ? Center(
                    child: Text(
                      hovered.label,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  )
                : IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: const Icon(Icons.close, size: 20),
                  ),
          ),
          for (var i = 0; i < items.length; i++)
            _button(context, i, c, scheme),
        ],
      ),
    );
  }

  Widget _button(BuildContext context, int i, double c, ColorScheme scheme) {
    final item = items[i];
    final angle = 2 * math.pi * i / items.length;
    final x = c + radialRadius * math.sin(angle);
    final y = c - radialRadius * math.cos(angle);
    final hot = hover == i;
    final size = hot ? radialButton + 8 : radialButton;
    final fill = hot && item.enabled
        ? scheme.primary
        : item.selected
        ? scheme.secondaryContainer
        : scheme.surfaceContainerHighest;
    final fg = hot && item.enabled
        ? scheme.onPrimary
        : item.selected
        ? scheme.onSecondaryContainer
        : scheme.onSurface;
    return Positioned(
      left: x - size / 2,
      top: y - size / 2,
      width: size,
      height: size,
      child: Tooltip(
        message: item.label,
        child: Material(
          color: fill,
          shape: CircleBorder(
            side: BorderSide(
              color: item.selected ? scheme.primary : scheme.outlineVariant,
              width: item.selected ? 2 : 1,
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: item.enabled ? item.onPick : null,
            child: IconTheme(
              data: IconThemeData(
                color: item.enabled ? fg : fg.withValues(alpha: 0.35),
                size: 24,
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: item.enabled ? fg : fg.withValues(alpha: 0.35),
                  fontSize: 13,
                ),
                child: Center(child: item.icon),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
