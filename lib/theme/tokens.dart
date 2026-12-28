import 'package:flutter/material.dart';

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
    bg: Color(0xFFF3FAFA),
    surface: Colors.white,
    primary: Color(0xFF1B7D8F),
    accent: Color(0xFF2E9FB5),
    text: Color(0xFF12313B),
    muted: Color(0xFF6D8A94),
    line: Color(0xFFDDECEF),
    danger: Color(0xFFD35B52),
    mine: Color(0xFF1B7D8F),
    onMine: Colors.white,
    soft: Color(0xFFE5F4F6),
  );

  static const dark = XiPalette(
    bg: Color(0xFF071921),
    surface: Color(0xFF10262F),
    primary: Color(0xFF57C7D8),
    accent: Color(0xFF2E9FB5),
    text: Color(0xFFE8F5F7),
    muted: Color(0xFF86A6B0),
    line: Color(0xFF1D3B45),
    danger: Color(0xFFF08C84),
    mine: Color(0xFF1F6C7C),
    onMine: Colors.white,
    soft: Color(0xFF12303A),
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
  static const bubble = 18.0;
  static const control = 14.0;
  static const card = 20.0;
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
    scaffoldBackgroundColor: p.bg,
    extensions: [p],
    fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 0.7, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF1B3A45) : const Color(0xFF12313B),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      hintStyle: TextStyle(color: p.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: p.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: p.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: p.primary, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: p.onMine,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(21)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.primary),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Colors.white : null),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? p.primary : p.soft),
    ),
  );
}
