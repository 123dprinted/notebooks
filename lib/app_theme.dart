import 'package:material_ui/material_ui.dart';

/// The app's overall look, chosen from the palette menu on the notebook
/// shelf and saved as the setting `uiStyle`.
///
/// To remove the Terminal look entirely: delete it from this enum and
/// [buildTheme], and the few `Look.of(context).terminal` checks.
enum UiStyle {
  /// Material, light, rounded: the original look.
  classic('Classic'),

  /// The same in dark gray. The paper stays white.
  classicDark('Classic dark'),

  /// Dark and flat with a monospace font and the Nord colors, like a
  /// terminal.
  terminal('Terminal');

  const UiStyle(this.label);

  final String label;

  static UiStyle fromName(String? name) => UiStyle.values.firstWhere(
    (s) => s.name == name,
    orElse: () => UiStyle.classic,
  );
}

/// Extra per-look values that [ThemeData] has no slot for.
class Look extends ThemeExtension<Look> {
  const Look({required this.style, required this.desk, this.onPaper});

  final UiStyle style;

  /// Background behind the pages in a notebook.
  final Color desk;

  /// For marks on the white paper, such as the selection box, where the
  /// theme's primary color would be too pale. Null: use the primary color.
  final Color? onPaper;

  bool get terminal => style == UiStyle.terminal;

  static Look of(BuildContext context) =>
      Theme.of(context).extension<Look>() ?? _classic;

  static const _classic = Look(style: UiStyle.classic, desk: Color(0xFFE9EAEE));
  static const _classicDark = Look(
    style: UiStyle.classicDark,
    desk: Color(0xFF1C1C21),
    onPaper: _indigo,
  );

  @override
  Look copyWith({UiStyle? style, Color? desk, Color? onPaper}) => Look(
    style: style ?? this.style,
    desk: desk ?? this.desk,
    onPaper: onPaper ?? this.onPaper,
  );

  @override
  Look lerp(Look? other, double t) {
    if (other == null) return this;
    return Look(
      style: t < 0.5 ? style : other.style,
      desk: Color.lerp(desk, other.desk, t)!,
      onPaper: t < 0.5 ? onPaper : other.onPaper,
    );
  }
}

const _indigo = Color(0xFF3F51B5);

ThemeData buildTheme(UiStyle style) => switch (style) {
  UiStyle.classic => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: _indigo),
    extensions: const [Look._classic],
  ),
  UiStyle.classicDark => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _indigo,
      brightness: Brightness.dark,
    ),
    extensions: const [Look._classicDark],
  ),
  UiStyle.terminal => _terminalTheme(),
};

// Terminal palette: Nord (https://www.nordtheme.com), nord0–nord15.
const _bg = Color(0xFF2E3440); // nord0: window background, inputs
const _panel = Color(0xFF3B4252); // nord1: bars, menus, dialogs
const _raised = Color(0xFF3B4252); // nord1: cards
const _line = Color(0xFF4C566A); // nord3: borders
const _text = Color(0xFFD8DEE9); // nord4
const _muted = Color(0xFF9AA3B5); // nord4 dimmed toward nord3, still readable
const _accent = Color(0xFF88C0D0); // nord8: Nord's main accent
const _red = Color(0xFFBF616A); // nord11
const _frost = Color(0xFF81A1C1); // nord9

const terminalFont = 'AdwaitaMono';

ThemeData _terminalTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: _accent,
    onPrimary: _bg,
    primaryContainer: Color(0xFF5E81AC), // nord10
    onPrimaryContainer: Color(0xFFECEFF4), // nord6
    secondary: _frost,
    onSecondary: _bg,
    secondaryContainer: Color(0xFF434C5E), // nord2
    onSecondaryContainer: Color(0xFFECEFF4),
    tertiary: Color(0xFFEBCB8B), // nord13
    onTertiary: _bg,
    error: _red,
    onError: Color(0xFFECEFF4),
    surface: _raised,
    onSurface: _text,
    onSurfaceVariant: _muted,
    surfaceContainerLowest: _bg,
    surfaceContainerLow: _panel,
    surfaceContainer: _panel,
    surfaceContainerHigh: _raised,
    surfaceContainerHighest: Color(0xFF434C5E),
    outline: _line,
    outlineVariant: Color(0xFF3B4252),
    inverseSurface: _text,
    onInverseSurface: _bg,
    inversePrimary: Color(0xFF5E81AC),
    shadow: Colors.black,
    scrim: Colors.black,
  );
  const radius = BorderRadius.all(Radius.circular(4));
  const shape = RoundedRectangleBorder(borderRadius: radius);
  const bordered = RoundedRectangleBorder(
    borderRadius: radius,
    side: BorderSide(color: _line),
  );
  final menuStyle = MenuStyle(
    backgroundColor: const WidgetStatePropertyAll(_bg),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(6),
    shape: const WidgetStatePropertyAll(bordered),
  );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: terminalFont,
    scaffoldBackgroundColor: _bg,
    canvasColor: _panel,
    dividerColor: _line,
    splashFactory: NoSplash.splashFactory,
    extensions: const [Look(style: UiStyle.terminal, desk: _bg)],
    appBarTheme: const AppBarTheme(
      backgroundColor: _panel,
      foregroundColor: _text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: Color(0xFF272C36), width: 1)),
      titleTextStyle: TextStyle(
        fontFamily: terminalFont,
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: _text,
      ),
    ),
    cardTheme: const CardThemeData(
      color: _raised,
      elevation: 0,
      shape: bordered,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: _panel,
      surfaceTintColor: Colors.transparent,
      shape: bordered,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: _bg,
      surfaceTintColor: Colors.transparent,
      shape: bordered,
    ),
    menuTheme: MenuThemeData(style: menuStyle),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: _accent,
      foregroundColor: _bg,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: shape,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: shape),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: shape),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        side: const BorderSide(color: _line),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: shape),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: _bg,
      border: OutlineInputBorder(borderRadius: radius),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: _line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: _accent, width: 1.5),
      ),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: Color(0xFF242933), borderRadius: radius),
      textStyle: TextStyle(
        fontFamily: terminalFont,
        color: _text,
        fontSize: 12,
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: _bg,
      contentTextStyle: TextStyle(fontFamily: terminalFont, color: _text),
      shape: bordered,
      behavior: SnackBarBehavior.floating,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: _accent,
      thumbColor: _accent,
      inactiveTrackColor: _line,
    ),
  );
}
