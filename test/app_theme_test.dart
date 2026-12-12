import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notebooks/app_theme.dart';

void main() {
  test('every look has a theme that knows its own style', () {
    for (final style in UiStyle.values) {
      expect(buildTheme(style).extension<Look>()?.style, style);
      expect(UiStyle.fromName(style.name), style);
    }
    expect(UiStyle.fromName(null), UiStyle.classic);
  });

  test('Classic dark is dark, with marks that show on white paper', () {
    final theme = buildTheme(UiStyle.classicDark);
    expect(theme.brightness, Brightness.dark);
    expect(buildTheme(UiStyle.classic).brightness, Brightness.light);
    final look = theme.extension<Look>()!;
    expect(look.terminal, isFalse);
    expect(look.desk.computeLuminance(), lessThan(0.05));
    expect(look.onPaper!.computeLuminance(), lessThan(0.2));
  });
}
