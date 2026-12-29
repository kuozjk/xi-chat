import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../xi_paths.dart';

/// 主题模式：跟随系统 / 浅色 / 深色，保存在本机缓存里。
class ThemeController extends ChangeNotifier {
  static final ThemeController I = ThemeController._();
  ThemeController._();

  ThemeMode _mode = ThemeMode.light;
  ThemeMode get mode => _mode;

  File get _file => XiPaths.file('xi_theme.json');

  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      _mode = switch (j['mode']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };
      notifyListeners();
    } catch (_) {}
  }

  Future<void> set(ThemeMode m) async {
    _mode = m;
    notifyListeners();
    try {
      final name = switch (m) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        _ => 'system',
      };
      await _file.writeAsString(jsonEncode({'mode': name}));
    } catch (_) {}
  }
}
