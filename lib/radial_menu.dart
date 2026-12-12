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
/// is sliding over, if any; tapping a button picks it. Just the buttons
/// float: taps anywhere else fall through (the backdrop closes the menu).
class RadialMenu extends StatelessWidget {
  const RadialMenu({
    super.key,
    required this.items,
    required this.hover,
  });

  final List<RadialItem> items;
  final int? hover;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hovered = hover == null ? null : items[hover!];
    const c = radialSize / 2;
    return SizedBox.square(
      dimension: radialSize,
      child: Stack(
        children: [
          // The middle shows the name of the button being slid over.
          // Nothing else is hit here, so a tap in the middle (or anywhere
          // off the buttons) reaches the backdrop behind, which closes.
          if (hovered != null)
            Positioned(
              left: c - 60,
              top: c - 14,
              width: 120,
              height: 28,
              child: IgnorePointer(
                child: Center(
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: scheme.inverseSurface,
                      shape: const StadiumBorder(),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        hovered.label,
                        maxLines: 1,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onInverseSurface),
                      ),
                    ),
                  ),
                ),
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
          elevation: 4,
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
