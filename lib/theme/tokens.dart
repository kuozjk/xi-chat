import 'package:flutter/material.dart';

/// 汐蓝设计 token
class XiColors {
  static const bg = Color(0xFFF5F7FB);
  static const surface = Color(0xFFFFFFFF);
  static const primary = Color(0xFF1F4E79);
  static const accent = Color(0xFF7FB8E6);
  static const text = Color(0xFF1A1D24);
  static const muted = Color(0xFF7A8290);
  static const line = Color(0xFFE7EAF0);
  static const danger = Color(0xFFD9534F);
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

ThemeData xiTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: XiColors.primary,
    brightness: Brightness.light,
  ).copyWith(
    primary: XiColors.primary,
    secondary: XiColors.accent,
    surface: XiColors.surface,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: XiColors.bg,
    fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
    splashFactory: InkSparkle.splashFactory,
  );
}
