import 'package:flutter/material.dart';

/// 汐蓝调色板：浅色 / 深色（深海）。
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
    bg: Color(0xFFF5F7FB),
    surface: Colors.white,
    primary: Color(0xFF1F4E79),
    accent: Color(0xFF7FB8E6),
    text: Color(0xFF1A1D24),
    muted: Color(0xFF7A8290),
    line: Color(0xFFE7EAF0),
    danger: Color(0xFFD9534F),
    mine: Color(0xFF1F4E79),
    onMine: Colors.white,
    soft: Color(0xFFEAF3FB),
  );

  static const dark = XiPalette(
    bg: Color(0xFF0E1621),
    surface: Color(0xFF16202C),
    primary: Color(0xFF7FB8E6),
    accent: Color(0xFF7FB8E6),
    text: Color(0xFFE8EEF5),
    muted: Color(0xFF8A96A6),
    line: Color(0xFF243141),
    danger: Color(0xFFE57373),
    mine: Color(0xFF2E5E8C),
    onMine: Colors.white,
    soft: Color(0xFF1C2836),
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
    return t < 0.5 ? this : other;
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
  static const card = 16.0;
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
    ),
  );
}
