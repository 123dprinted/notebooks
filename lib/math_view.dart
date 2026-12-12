// Typesets the formulas in an answer (stacked fractions, roots, matrices) with
// the flutter_math_fork package, which bundles its fonts, so it works offline.

import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:material_ui/material_ui.dart';

import 'latex.dart';

/// [math] as part of a text with [style]. Long formulas can continue on the
/// next line after a sign such as = or +.
InlineSpan mathSpan(LatexMath math, TextStyle style) {
  final pieces = _parsed[math] ??= _parse(math);
  if (pieces.isEmpty) return TextSpan(text: math.plain, style: style);
  return TextSpan(
    children: [
      for (final (i, piece) in pieces.indexed)
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: _Baseline(
            child: Semantics(
              label: i == 0 ? math.plain : null,
              excludeSemantics: true,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: math.display ? 4 : 1),
                // A piece wider than the chat shrinks to fit.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Math(
                    ast: piece.ast,
                    mathStyle: math.display
                        ? MathStyle.display
                        : MathStyle.text,
                    // Its letters are small for their size.
                    textStyle: style.copyWith(
                      fontSize: (style.fontSize ?? 16) * 1.15,
                    ),
                    // The text around it already scales it.
                    textScaleFactor: 1,
                    onErrorFallback: (_) =>
                        Text(i == 0 ? math.plain : '', style: style),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// Parsed once per formula, not on every rebuild.
final _parsed = Expando<List<Math>>();

/// Empty if the formula can't be typeset.
List<Math> _parse(LatexMath math) {
  if (math.tex.isEmpty) return const [];
  Math parse(String tex) =>
      Math.tex(tex, settings: const TexParserSettings(strict: Strict.ignore));
  final whole = parse(math.tex);
  if (whole.parseError != null) return const [];
  // Short ones stay together.
  if (math.plain.length <= 12) return [whole];
  final pieces = [for (final piece in splitLatex(math.tex)) parse(piece)];
  return pieces.any((p) => p.parseError != null) ? [whole] : pieces;
}

/// The math package can't tell where its baseline will be before it is laid
/// out, which a table column asks for to find its width. An estimate is
/// enough there: only the width is used.
class _Baseline extends SingleChildRenderObjectWidget {
  const _Baseline({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBaseline();
}

class _RenderBaseline extends RenderProxyBox {
  @override
  double? computeDryBaseline(
    BoxConstraints constraints,
    TextBaseline baseline,
  ) => getDryLayout(constraints).height * 0.7;
}
