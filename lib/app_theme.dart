import 'package:material_ui/material_ui.dart';

/// The app's overall look, chosen from the palette menu on the notebook
/// shelf and saved as the setting `uiStyle`.
///
/// To remove the Terminal look entirely: delete it from this enum and
/// [buildTheme], and the few `Look.of(context).terminal` checks.
enum UiStyle {
  /// Material, light, rounded: the original look.
  classic('Classic'),

  /// Dark and flat with a monospace font, like a terminal or Discord.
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
  const Look({required this.style, required this.desk});

  final UiStyle style;

  /// Background behind the pages in a notebook.
  final Color desk;

  bool get terminal => style == UiStyle.terminal;

  static Look of(BuildContext context) =>
      Theme.of(context).extension<Look>() ?? _classic;

  static const _classic = Look(style: UiStyle.classic, desk: Color(0xFFE9EAEE));

  @override
  Look copyWith({UiStyle? style, Color? desk}) =>
      Look(style: style ?? this.style, desk: desk ?? this.desk);

  @override
  Look lerp(Look? other, double t) {
    if (other == null) return this;
    return Look(
      style: t < 0.5 ? style : other.style,
      desk: Color.lerp(desk, other.desk, t)!,
    );
  }
}

ThemeData buildTheme(UiStyle style) => switch (style) {
  UiStyle.classic => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F51B5)),
    extensions: const [Look._classic],
  ),
  UiStyle.terminal => _terminalTheme(),
};

// Terminal palette: Discord-like dark grays with a terminal-green accent.
const _bg = Color(0xFF1E1F22); // darkest: window background
const _panel = Color(0xFF2B2D31); // bars, menus, dialogs
const _raised = Color(0xFF313338); // cards
const _line = Color(0xFF3F4147); // borders
const _text = Color(0xFFDBDEE1);
const _muted = Color(0xFF949BA4);
const _green = Color(0xFF3FB950);
const _red = Color(0xFFF23F43);
const _blurple = Color(0xFF5865F2);

const terminalFont = 'AdwaitaMono';

ThemeData _terminalTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: _green,
    onPrimary: Color(0xFF07160B),
    primaryContainer: Color(0xFF1C3A25),
    onPrimaryContainer: Color(0xFF8FE3A2),
    secondary: _blurple,
    onSecondary: Colors.white,
    secondaryContainer: Color(0xFF353B6E),
    onSecondaryContainer: Color(0xFFDDE0FF),
    tertiary: Color(0xFFF0B232),
    onTertiary: Color(0xFF231A00),
    error: _red,
    onError: Colors.white,
    surface: _raised,
    onSurface: _text,
    onSurfaceVariant: _muted,
    surfaceContainerLowest: _bg,
    surfaceContainerLow: _panel,
    surfaceContainer: _panel,
    surfaceContainerHigh: _raised,
    surfaceContainerHighest: Color(0xFF393C41),
    outline: _line,
    outlineVariant: Color(0xFF2E3035),
    inverseSurface: _text,
    onInverseSurface: _bg,
    inversePrimary: Color(0xFF1E7A33),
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
      shape: Border(bottom: BorderSide(color: Color(0xFF1A1B1E), width: 1)),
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
      backgroundColor: _green,
      foregroundColor: Color(0xFF07160B),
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
        borderSide: BorderSide(color: _green, width: 1.5),
      ),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: Color(0xFF111214), borderRadius: radius),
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
      activeTrackColor: _green,
      thumbColor: _green,
      inactiveTrackColor: _line,
    ),
  );
}
