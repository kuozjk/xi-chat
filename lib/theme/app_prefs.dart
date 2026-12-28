import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../xi_paths.dart';

/// 本地偏好：对话字号缩放。
class AppPrefs extends ChangeNotifier {
  static final AppPrefs I = AppPrefs._();
  AppPrefs._();

  double _textScale = 1.0;
  double get textScale => _textScale;
  bool _systemTts = false;
  bool get systemTts => _systemTts;
  bool _splitReplies = true;
  bool get splitReplies => _splitReplies;
  bool _patEnabled = true;
  bool get patEnabled => _patEnabled;
  bool _reduceMotion = false;
  bool get reduceMotion => _reduceMotion;
  bool _voiceAsMessage = false;
  bool get voiceAsMessage => _voiceAsMessage;
  double _replyPace = 1.0;
  double get replyPace => _replyPace;
  bool _simpleMode = false;
  bool get simpleMode => _simpleMode;
  bool _blindMode = false;
  bool get blindMode => _blindMode;
  bool _allowPasswords = false;
  bool get allowPasswords => _allowPasswords;
  bool _notifyNew = true;
  bool get notifyNew => _notifyNew;
  bool _notifyAlert = true;
  bool get notifyAlert => _notifyAlert;
  bool _notifyRemind = true;
  bool get notifyRemind => _notifyRemind;
  bool _lifeReminders = false;
  bool get lifeReminders => _lifeReminders;
  bool _usageStats = false;
  bool get usageStats => _usageStats;
  String _tokenMode = 'balance';
  String get tokenMode => _tokenMode;
  bool _notifyDigest = false;
  bool get notifyDigest => _notifyDigest;

  File get _file => XiPaths.file('xi_prefs.json');

  Future<void> load() async {
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      final s = (j['textScale'] as num?)?.toDouble() ?? 1.0;
      _textScale = s.clamp(0.9, 1.4);
      _systemTts = j['systemTts'] != false;
      _splitReplies = j['splitReplies'] != false;
      _patEnabled = j['patEnabled'] != false;
      _reduceMotion = j['reduceMotion'] == true;
      _voiceAsMessage = j['voiceAsMessage'] == true;
      final rp = (j['replyPace'] as num?)?.toDouble() ?? 1.0;
      _replyPace = rp.clamp(0.5, 1.6);
      _simpleMode = j['simpleMode'] == true;
      _blindMode = j['blindMode'] == true;
      _allowPasswords = j['allowPasswords'] == true;
      _notifyNew = j['notifyNew'] != false;
      _notifyAlert = j['notifyAlert'] != false;
      _notifyRemind = j['notifyRemind'] != false;
      _lifeReminders = j['lifeReminders'] == true;
      _usageStats = j['usageStats'] == true;
      final tm = (j['tokenMode'] ?? 'balance').toString();
      _tokenMode = ['save', 'balance', 'quality'].contains(tm) ? tm : 'balance';
      _notifyDigest = j['notifyDigest'] == true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setTextScale(double v) async {
    _textScale = v.clamp(0.9, 1.4);
    notifyListeners();
    await _save();
  }

  Future<void> _save() async {
    try {
      await _file.writeAsString(jsonEncode({
        'textScale': _textScale,
        'systemTts': _systemTts,
        'splitReplies': _splitReplies,
        'patEnabled': _patEnabled,
        'reduceMotion': _reduceMotion,
        'voiceAsMessage': _voiceAsMessage,
        'replyPace': _replyPace,
        'simpleMode': _simpleMode,
        'blindMode': _blindMode,
        'allowPasswords': _allowPasswords,
        'notifyNew': _notifyNew,
        'notifyAlert': _notifyAlert,
        'notifyRemind': _notifyRemind,
        'lifeReminders': _lifeReminders,
        'usageStats': _usageStats,
        'tokenMode': _tokenMode,
        'notifyDigest': _notifyDigest,
      }));
    } catch (_) {}
  }

  Future<void> setSystemTts(bool v) async {
    _systemTts = v;
    notifyListeners();
    await _save();
  }

  Future<void> setSplitReplies(bool v) async {
    _splitReplies = v;
    notifyListeners();
    await _save();
  }

  Future<void> setPatEnabled(bool v) async {
    _patEnabled = v;
    notifyListeners();
    await _save();
  }

  Future<void> setReduceMotion(bool v) async {
    _reduceMotion = v;
    notifyListeners();
    await _save();
  }

  Future<void> setVoiceAsMessage(bool v) async {
    _voiceAsMessage = v;
    notifyListeners();
    await _save();
  }

  Future<void> setReplyPace(double v) async {
    _replyPace = v.clamp(0.5, 1.6);
    notifyListeners();
    await _save();
  }

  Future<void> setSimpleMode(bool v) async {
    _simpleMode = v;
    notifyListeners();
    await _save();
  }

  Future<void> setBlindMode(bool v) async {
    _blindMode = v;
    notifyListeners();
    await _save();
  }

  Future<void> setAllowPasswords(bool v) async {
    _allowPasswords = v;
    notifyListeners();
    await _save();
  }

  Future<void> setNotifyNew(bool v) async {
    _notifyNew = v;
    notifyListeners();
    await _save();
  }

  Future<void> setNotifyAlert(bool v) async {
    _notifyAlert = v;
    notifyListeners();
    await _save();
  }

  Future<void> setNotifyRemind(bool v) async {
    _notifyRemind = v;
    notifyListeners();
    await _save();
  }

  Future<void> setLifeReminders(bool v) async {
    _lifeReminders = v;
    notifyListeners();
    await _save();
  }

  Future<void> setUsageStats(bool v) async {
    _usageStats = v;
    notifyListeners();
    await _save();
  }

  Future<void> setTokenMode(String v) async {
    _tokenMode = ['save', 'balance', 'quality'].contains(v) ? v : 'balance';
    notifyListeners();
    await _save();
  }

  Future<void> setNotifyDigest(bool v) async {
    _notifyDigest = v;
    notifyListeners();
    await _save();
  }
}
