import 'dart:io';

import 'package:flutter/services.dart';

/// 本机持久目录（应用私有 data 目录，不会被“清除缓存”清掉）。
/// 取不到时退回临时目录。
class XiPaths {
  static const _ch = MethodChannel('xi/audio');
  static String? _dir;

  static Future<void> init() async {
    try {
      final d = await _ch.invokeMethod<String>('getDataDir');
      if (d != null && d.isNotEmpty) _dir = d;
    } catch (_) {}
  }

  /// 测试注入目录（单元测试隔离，不碰真实用户数据）。
  static String? dirOverride;
  static String get dir => dirOverride ?? _dir ?? Directory.systemTemp.path;

  static File file(String name) => File('$dir/$name');

  /// 原子写 + 回读验落盘：先写临时文件再改名，读回来逐字对上才回 true。
  /// 保存类代码统一走这里，没存上回 false，不许上层假报「存好了」。
  static Future<bool> writeVerified(String name, String data) async {
    try {
      final f = file(name);
      await f.parent.create(recursive: true);
      final tmp = file('$name.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(f.path);
      return await f.readAsString() == data;
    } catch (_) {
      return false;
    }
  }

  static bool writeVerifiedSync(String name, String data) {
    try {
      final f = file(name);
      f.parent.createSync(recursive: true);
      final tmp = file('$name.tmp');
      tmp.writeAsStringSync(data, flush: true);
      tmp.renameSync(f.path);
      return f.readAsStringSync() == data;
    } catch (_) {
      return false;
    }
  }

  static const _names = [
    'xi_welcome_seen',
    'xi_theme.json',
    'xi_prefs.json',
    'xi_auth_3083.json',
    'xi_base.txt',
  ];

  /// 把以前存在缓存目录里的旧文件搬（复制）到数据目录。
  static Future<void> migrate() async {
    for (final name in _names) {
      try {
        final old = File('${Directory.systemTemp.path}/$name');
        if (await old.exists()) {
          final nw = file(name);
          if (!await nw.exists()) await old.copy(nw.path);
        }
      } catch (_) {}
    }
  }
}
