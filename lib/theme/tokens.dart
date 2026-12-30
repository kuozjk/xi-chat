import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 潮汐调色板（Tide）：浅色 / 深色。
class XiPalette extends ThemeExtension<XiPalette> {
  final Color bg;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
  final Color line;
  final Color danger;
  final Color mine;
  final Color onMine;
  final Color soft;

  const XiPalette({
    required this.bg,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
    required this.line,
    required this.danger,
    required this.mine,
    required this.onMine,
    required this.soft,
  });

  static const light = XiPalette(
    bg: Color(0xFFF4F7F9),
    surface: Color(0xD9FFFFFF),
    primary: Color(0xFF17365D),
    accent: Color(0xFF5B8DB8),
    text: Color(0xFF14243A),
    muted: Color(0xFF718096),
    line: Color(0xFFDCE5EC),
    danger: Color(0xFFD35B52),
    mine: Color(0xFF6E97B8),
    onMine: Colors.white,
    soft: Color(0xFFEAF1F7),
  );

  static const dark = XiPalette(
    bg: Color(0xFF0B2029),
    surface: Color(0x2EFFFFFF),
    primary: Color(0xFF57C7D8),
    accent: Color(0xFF2E9FB5),
    text: Color(0xFFE8F5F7),
    muted: Color(0xFF8FB3BD),
    line: Color(0x33FFFFFF),
    danger: Color(0xFFF08C84),
    mine: Color(0xFF1F6C7C),
    onMine: Colors.white,
    soft: Color(0x2457C7D8),
  );

  @override
  XiPalette copyWith({
    Color? bg,
    Color? surface,
    Color? primary,
    Color? accent,
    Color? text,
    Color? muted,
    Color? line,
    Color? danger,
    Color? mine,
    Color? onMine,
    Color? soft,
  }) =>
      XiPalette(
        bg: bg ?? this.bg,
        surface: surface ?? this.surface,
        primary: primary ?? this.primary,
        accent: accent ?? this.accent,
        text: text ?? this.text,
        muted: muted ?? this.muted,
        line: line ?? this.line,
        danger: danger ?? this.danger,
        mine: mine ?? this.mine,
        onMine: onMine ?? this.onMine,
        soft: soft ?? this.soft,
      );

  @override
  XiPalette lerp(ThemeExtension<XiPalette>? other, double t) {
    if (other is! XiPalette) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return XiPalette(
      bg: c(bg, other.bg),
      surface: c(surface, other.surface),
      primary: c(primary, other.primary),
      accent: c(accent, other.accent),
      text: c(text, other.text),
      muted: c(muted, other.muted),
      line: c(line, other.line),
      danger: c(danger, other.danger),
      mine: c(mine, other.mine),
      onMine: c(onMine, other.onMine),
      soft: c(soft, other.soft),
    );
  }
}

extension XiPaletteContext on BuildContext {
  XiPalette get xi => Theme.of(this).extension<XiPalette>() ?? XiPalette.light;
}

class XiMotion {
  static const fast = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 220);
  static const panel = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;
}

class XiRadius {
  static const bubble = 20.0;
  static const control = 999.0;
  static const card = 24.0;
  static const capsule = 999.0;
}

ThemeData xiTheme(bool dark) {
  final p = dark ? XiPalette.dark : XiPalette.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.primary,
    brightness: dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: p.primary,
    secondary: p.accent,
    surface: p.surface,
    onSurface: p.text,
    outline: p.line,
    error: p.danger,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    extensions: [p],
    fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: dark
          ? const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light)
          : const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              statusBarBrightness: Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.dark),
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 0.7, space: 1),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF), width: 1)),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      backgroundColor: p.surface,
      selectedColor: p.primary,
      labelStyle: TextStyle(fontSize: 12, color: p.text),
      secondaryLabelStyle: const TextStyle(fontSize: 12, color: Colors.white),
      side: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF)),
      showCheckmark: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor:
          dark ? const Color(0xF20E2832) : const Color(0xF7FFFFFF),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF2FFFFFF), width: 1)),
      titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text),
      contentTextStyle: TextStyle(fontSize: 14, height: 1.5, color: p.text),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xF0102630) : const Color(0xF0183A44),
      contentTextStyle: const TextStyle(fontSize: 13, color: Colors.white),
      actionTextColor: const Color(0xFF8FE0EC),
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(21),
          side: const BorderSide(color: Color(0x33FFFFFF), width: 1)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      hintStyle: TextStyle(color: p.muted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF), width: 1)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF), width: 1)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: p.primary, width: 1.4)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? const Color(0xF2102630) : const Color(0xF7FFFFFF),
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF), width: 1)),
      textStyle: TextStyle(fontSize: 14, color: p.text),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: p.onMine,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.primary),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(const StadiumBorder()),
        backgroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? p.primary : p.surface),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? Colors.white : p.text),
        side: WidgetStatePropertyAll(BorderSide(color: dark ? const Color(0x33FFFFFF) : const Color(0xF0FFFFFF))),
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: p.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(
              color: dark ? const Color(0x33FFFFFF) : const Color(0xF2FFFFFF))),
      dialBackgroundColor: p.soft,
      dialHandColor: p.primary,
      hourMinuteColor: p.soft,
      hourMinuteTextColor: p.text,
      dayPeriodColor: p.soft,
      dayPeriodTextColor: p.text,
      entryModeIconColor: p.primary,
      helpTextStyle: TextStyle(color: p.muted, fontSize: 12),
    ),
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Colors.white : null),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.accent : p.soft),
    ),
  );
}
