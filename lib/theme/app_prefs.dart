import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';

/// 本地偏好：对话字号缩放。
class AppPrefs extends ChangeNotifier {
  static final AppPrefs I = AppPrefs._();
  AppPrefs._();

  double _textScale = 1.0;
  double get textScale => _textScale;
  bool _systemTts = false;
  bool get systemTts => _systemTts;

  File get _file => File('${Directory.systemTemp.path}/xi_prefs.json');

  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      final s = (j['textScale'] as num?)?.toDouble() ?? 1.0;
      _textScale = s.clamp(0.9, 1.4);
      _systemTts = j['systemTts'] == true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setTextScale(double v) async {
    _textScale = v.clamp(0.9, 1.4);
    notifyListeners();
    try {
      await _file.writeAsString(jsonEncode({'textScale': _textScale, 'systemTts': _systemTts}));
    } catch (_) {}
  }

  Future<void> setSystemTts(bool v) async {
    _systemTts = v;
    notifyListeners();
    try {
      await _file.writeAsString(jsonEncode({'textScale': _textScale, 'systemTts': _systemTts}));
    } catch (_) {}
  }
}
