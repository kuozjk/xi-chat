import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../xi_paths.dart';

/// 主题模式：跟随系统 / 浅色 / 深色，保存在本机缓存里。
class ThemeController extends ChangeNotifier {
  static final ThemeController I = ThemeController._();
  ThemeController._();

  ThemeMode _mode = ThemeMode.dark;
  ThemeMode get mode => _mode;

  File get _file => XiPaths.file('xi_theme.json');

  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      // B 套深色科技为默认：旧记录迁移一次到深色，
      // 之后用户在外观页明确选的才保留（带 v3 标记）。
      _mode = j['v'] == 3
          ? switch (j['mode']) {
              'dark' => ThemeMode.dark,
              'system' => ThemeMode.system,
              _ => ThemeMode.light,
            }
          : ThemeMode.dark;
      notifyListeners();
    } catch (_) {}
  }

  /// 写完回读对上才回 true；没存上回 false，界面不许假报已保存。
  Future<bool> set(ThemeMode m) async {
    _mode = m;
    notifyListeners();
    try {
      final name = switch (m) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        _ => 'system',
      };
      final data = jsonEncode({'mode': name, 'v': 3});
      await _file.parent.create(recursive: true);
      final tmp = XiPaths.file('xi_theme.json.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(_file.path);
      return await _file.readAsString() == data;
    } catch (_) {
      return false;
    }
  }
}
