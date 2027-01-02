import 'dart:async';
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

  /// 最近一次保存是否真落盘（写完回读对上才算）；没存上不许假报。
  bool lastSaveOk = true;

  /// 最近一次保存失败的原因；保存成功后清掉。
  Object? lastPersistError;

  // 最后一次验过落盘的整份内容；null = 磁盘上还没有（或已坏）。
  // 保存失败时内存退回它，保证界面看到的和重启读到的一致。
  String? _persistedData;

  Future<bool> _saveChain = Zone.root.run(() => Future.value(true));
  int _saveGen = 0;

  Future<void> load() async {
    // 图片缓存上限：头像/附件图多时别把内存吃满导致滑动回收重解码。
    // 64MB / 200 张，配合页面 cacheWidth 解码尺寸一起用。
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;
    PaintingBinding.instance.imageCache.maximumSize = 200;
    // 先等排队中的保存落盘再读，免得读旧值又被队列旧快照盖回。
    await _saveChain;
    try {
      final raw = await _file.readAsString();
      final j = jsonDecode(raw) as Map<String, dynamic>;
      // B 套极光夜汐为默认：旧记录迁移一次到深色，
      // 之后用户在外观页明确选的才保留（带 v3 标记）。
      _mode = j['v'] == 3
          ? switch (j['mode']) {
              'dark' => ThemeMode.dark,
              'system' => ThemeMode.system,
              _ => ThemeMode.light,
            }
          : ThemeMode.dark;
      _persistedData = raw;
      notifyListeners();
    } catch (_) {
      _persistedData = null;
    }
  }

  ThemeMode _modeOf(String? data) {
    if (data == null) return ThemeMode.dark;
    try {
      final j = jsonDecode(data) as Map<String, dynamic>;
      if (j['v'] != 3) return ThemeMode.dark;
      return switch (j['mode']) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };
    } catch (_) {
      return ThemeMode.dark;
    }
  }

  Future<void> _writeVerified(String data) async {
    await _file.parent.create(recursive: true);
    final tmp = XiPaths.file('xi_theme.json.tmp');
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(_file.path);
    if (await _file.readAsString() != data) {
      throw StateError('主题写完回读不一致');
    }
  }

  /// 写完回读对上才回 true；没存上回 false 并把内存退回最后一次
  /// 验过落盘的模式、通知界面，不许界面显示已切换、重启又变回去。
  /// 连着切换时串行落盘，避免并发写同一临时文件互相截断。
  Future<bool> set(ThemeMode m) {
    _mode = m;
    notifyListeners();
    final name = switch (m) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      _ => 'system',
    };
    final data = jsonEncode({'mode': name, 'v': 3});
    final gen = ++_saveGen;
    return Zone.root.run(() {
      _saveChain = _saveChain.then((_) async {
        try {
          await _writeVerified(data);
          _persistedData = data;
          lastSaveOk = true;
          lastPersistError = null;
          return true;
        } catch (e) {
          lastSaveOk = false;
          lastPersistError = e;
          if (gen == _saveGen) {
            // 尽力把磁盘恢复成基线（改名已成但回读不一致时），
            // 磁盘真坏时旧文件原样未动，仍与基线一致。
            try {
              final base = _persistedData;
              if (base == null) {
                if (await _file.exists()) await _file.delete();
              } else {
                await _writeVerified(base);
              }
            } catch (_) {}
            if (gen == _saveGen) {
              _mode = _modeOf(_persistedData);
              notifyListeners();
            }
          }
          return false;
        }
      });
      return _saveChain;
    });
  }
}
