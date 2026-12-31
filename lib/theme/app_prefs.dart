import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../life/sensitive_apps.dart';
import '../xi_paths.dart';

/// 本地偏好：对话字号缩放。
class AppPrefs extends ChangeNotifier {
  static final AppPrefs I = AppPrefs._();
  AppPrefs._();

  double _textScale = 1.0;
  double get textScale => _textScale;
  bool _systemTts = true;
  bool get systemTts => _systemTts;
  // 新鲜安装默认手机自带声音：Breeze 服务不一定在跑，不能默认选中假可用
  String _ttsMode = 'system';
  String get ttsMode => _ttsMode;

  String get ttsLabel {
    switch (_ttsMode) {
      case 'system':
        return '手机自带';
      case 'deepseek':
        return 'DeepSeek 声音';
      case 'openai':
        return '自定义语音';
      default:
        return '自然声音';
    }
  }

  double _ttsSpeed = 1.0;
  double get ttsSpeed => _ttsSpeed;
  String _asrMode = 'auto';
  String get asrMode => _asrMode;
  String _asrLang = 'zh';
  String get asrLang => _asrLang;
  bool _callAutoRead = true;
  bool get callAutoRead => _callAutoRead;
  bool _callBargeIn = true;
  bool get callBargeIn => _callBargeIn;
  bool _callSpeakShort = false;
  bool get callSpeakShort => _callSpeakShort;
  bool _callHandsFree = false;
  bool get callHandsFree => _callHandsFree;
  bool _callThinkTone = false;
  bool get callThinkTone => _callThinkTone;
  bool _callBg = true;
  bool get callBg => _callBg;
  bool _attachHintSeen = false;
  bool get attachHintSeen => _attachHintSeen;
  bool _dndOn = false;
  bool get dndOn => _dndOn;
  String _language = 'zh_CN';
  String get language => _language;
  bool _phoneControl = false;
  bool get phoneControl => _phoneControl;
  // 只存用户自己加的；系统/支付类默认名单在 sensitive_apps.dart，删不掉
  String _sensitiveApps = '';
  String get sensitiveApps => _sensitiveApps;
  int _dndStart = 23;
  int get dndStart => _dndStart;
  int _dndEnd = 7;
  int get dndEnd => _dndEnd;

  bool get inDnd {
    if (!_dndOn) return false;
    final h = DateTime.now().hour;
    if (_dndStart == _dndEnd) return false;
    if (_dndStart < _dndEnd) return h >= _dndStart && h < _dndEnd;
    return h >= _dndStart || h < _dndEnd;
  }

  int _callPauseMs = 1200;
  int get callPauseMs => _callPauseMs;
  bool _splitReplies = true;
  bool get splitReplies => _splitReplies;
  bool _patEnabled = true;
  bool get patEnabled => _patEnabled;
  bool _reduceMotion = false;
  bool get reduceMotion => _reduceMotion;
  bool _voiceAsMessage = false;
  bool get voiceAsMessage => _voiceAsMessage;
  // 角色回复带真语音条（合成音频存成附件），不是点一下朗读
  bool _replyVoice = false;
  bool get replyVoice => _replyVoice;
  double _replyPace = 1.0;
  double get replyPace => _replyPace;
  bool _simpleMode = false;
  bool get simpleMode => _simpleMode;
  bool _blindMode = false;
  bool get blindMode => _blindMode;
  // 专业模式默认关：普通/简单模式完全不露工作区与日志入口
  bool _professionalMode = false;
  bool get professionalMode => _professionalMode;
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
      _applyJson(j);
      notifyListeners();
    } catch (_) {}
    // 启动就把提醒闸门同步给原生闹钟，关着的真取消、开着的按清单重排
    await _syncReminderGate();
  }

  void _applyJson(Map<String, dynamic> j) {
    final s = (j['textScale'] as num?)?.toDouble() ?? 1.0;
    _textScale = s.clamp(0.9, 1.4);
    _systemTts = j['systemTts'] != false;
    final tmode = (j['ttsMode'] ?? '').toString();
    _ttsMode = ['system', 'breeze', 'deepseek', 'openai'].contains(tmode)
        ? tmode
        : 'system';
    _systemTts = _ttsMode == 'system';
    final sp = (j['ttsSpeed'] as num?)?.toDouble() ?? 1.0;
    _ttsSpeed = sp.clamp(0.5, 2.0);
    final am = (j['asrMode'] ?? 'auto').toString();
    _asrMode = ['auto', 'deepseek', 'openai'].contains(am) ? am : 'auto';
    _asrLang = (j['asrLang'] ?? 'zh').toString();
    _callAutoRead = j['callAutoRead'] != false;
    _callBargeIn = j['callBargeIn'] != false;
    _callSpeakShort = j['callSpeakShort'] == true;
    _callHandsFree = j['callHandsFree'] == true;
    _callThinkTone = j['callThinkTone'] == true;
    _callBg = j['callBg'] != false;
    _attachHintSeen = j['attachHintSeen'] == true;
    _dndOn = j['dndOn'] == true;
    _phoneControl = j['phoneControl'] == true;
    _sensitiveApps =
        customSensitiveApps((j['sensitiveApps'] ?? '').toString()).join(',');
    final lg = (j['language'] ?? 'zh_CN').toString();
    _language = ['zh_CN', 'zh_TW', 'en'].contains(lg) ? lg : 'zh_CN';
    _dndStart = ((j['dndStart'] as num?)?.toInt() ?? 23).clamp(0, 23);
    _dndEnd = ((j['dndEnd'] as num?)?.toInt() ?? 7).clamp(0, 23);
    _callPauseMs = (j['callPauseMs'] as num?)?.toInt() ?? 1200;
    _splitReplies = j['splitReplies'] != false;
    _patEnabled = j['patEnabled'] != false;
    _reduceMotion = j['reduceMotion'] == true;
    _voiceAsMessage = j['voiceAsMessage'] == true;
    _replyVoice = j['replyVoice'] == true;
    final rp = (j['replyPace'] as num?)?.toDouble() ?? 1.0;
    _replyPace = rp.clamp(0.5, 1.6);
    _simpleMode = j['simpleMode'] == true;
    _blindMode = j['blindMode'] == true;
    _professionalMode = j['professionalMode'] == true;
    _notifyNew = j['notifyNew'] != false;
    _notifyAlert = j['notifyAlert'] != false;
    _notifyRemind = j['notifyRemind'] != false;
    _lifeReminders = j['lifeReminders'] == true;
    _usageStats = j['usageStats'] == true;
    final tm = (j['tokenMode'] ?? 'balance').toString();
    _tokenMode = ['save', 'balance', 'quality'].contains(tm) ? tm : 'balance';
    _notifyDigest = j['notifyDigest'] == true;
  }

  Map<String, dynamic> _toJson() => {
        'textScale': _textScale,
        'systemTts': _systemTts,
        'ttsMode': _ttsMode,
        'ttsSpeed': _ttsSpeed,
        'asrMode': _asrMode,
        'asrLang': _asrLang,
        'callAutoRead': _callAutoRead,
        'callBargeIn': _callBargeIn,
        'callSpeakShort': _callSpeakShort,
        'callHandsFree': _callHandsFree,
        'callThinkTone': _callThinkTone,
        'callBg': _callBg,
        'attachHintSeen': _attachHintSeen,
        'dndOn': _dndOn,
        'language': _language,
        'sensitiveApps': _sensitiveApps,
        'phoneControl': _phoneControl,
        'dndStart': _dndStart,
        'dndEnd': _dndEnd,
        'callPauseMs': _callPauseMs,
        'splitReplies': _splitReplies,
        'patEnabled': _patEnabled,
        'reduceMotion': _reduceMotion,
        'voiceAsMessage': _voiceAsMessage,
        'replyVoice': _replyVoice,
        'replyPace': _replyPace,
        'simpleMode': _simpleMode,
        'blindMode': _blindMode,
        'professionalMode': _professionalMode,
        'notifyNew': _notifyNew,
        'notifyAlert': _notifyAlert,
        'notifyRemind': _notifyRemind,
        'lifeReminders': _lifeReminders,
        'usageStats': _usageStats,
        'tokenMode': _tokenMode,
        'notifyDigest': _notifyDigest,
      };

  /// 备份用：全部本机设置（不含任何钥匙，钥匙不在这里存）。
  Map<String, dynamic> exportSettings() => _toJson();

  /// 从备份恢复设置。权限类开关（手机操控/通知摘要/使用时长/生活提醒）
  /// 不跟着备份文件打开——恢复后要用户自己重新开，避免备份文件静默开权限。
  Future<void> importSettings(Map<String, dynamic> j) async {
    final keep = <String, dynamic>{
      'phoneControl': _phoneControl,
      'notifyDigest': _notifyDigest,
      'usageStats': _usageStats,
      'lifeReminders': _lifeReminders,
      'professionalMode': _professionalMode,
    };
    _applyJson({...j, ...keep});
    notifyListeners();
    await _save();
    await _syncReminderGate();
  }

  static const _remCh = MethodChannel('xi/audio');

  /// 生活提醒总开关/通知开关/免打扰 -> 原生闹钟闸门。
  /// 只存偏好不算关：原生收到后关=取消全部闹钟，开=重排，免打扰到点不响。
  Future<void> _syncReminderGate() async {
    try {
      await _remCh.invokeMethod('reminderGate', {
        'masterOn': _lifeReminders,
        'notifyRemind': _notifyRemind,
        'dndOn': _dndOn,
        'dndStart': _dndStart,
        'dndEnd': _dndEnd,
      });
    } catch (_) {}
  }

  Future<void> setTextScale(double v) async {
    _textScale = v.clamp(0.9, 1.4);
    notifyListeners();
    await _save();
  }

  Future<void> _saveChain = Future.value();

  // 多个开关连着改时串行落盘，避免并发写同一文件互相截断成空文件
  Future<void> _save() {
    final data = jsonEncode(_toJson());
    // 保存链固定在 root zone 跑：调用方在什么 zone（界面回调/测试
    // fake-async）都不影响落盘完成，后续 await 不会等一个永远
    // 不被泵送的 zone。
    return Zone.root.run(() {
      _saveChain = _saveChain.then((_) async {
        try {
          await _file.writeAsString(data, flush: true);
        } catch (_) {}
      });
      return _saveChain;
    });
  }

  Future<void> setSystemTts(bool v) async {
    _systemTts = v;
    _ttsMode = v ? 'system' : 'deepseek';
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

  Future<void> setReplyVoice(bool v) async {
    _replyVoice = v;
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

  Future<void> setProfessionalMode(bool v) async {
    _professionalMode = v;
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
    await _syncReminderGate();
  }

  Future<void> setLifeReminders(bool v) async {
    _lifeReminders = v;
    notifyListeners();
    await _save();
    await _syncReminderGate();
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

  Future<void> setTtsMode(String v) async {
    _ttsMode =
        ['system', 'breeze', 'deepseek', 'openai'].contains(v) ? v : 'system';
    _systemTts = _ttsMode == 'system';
    notifyListeners();
    await _save();
  }

  Future<void> setTtsSpeed(double v) async {
    _ttsSpeed = v.clamp(0.5, 2.0);
    notifyListeners();
    await _save();
  }

  Future<void> setAsrMode(String v) async {
    _asrMode = ['auto', 'deepseek', 'openai'].contains(v) ? v : 'auto';
    notifyListeners();
    await _save();
  }

  Future<void> setAsrLang(String v) async {
    _asrLang = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallAutoRead(bool v) async {
    _callAutoRead = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallBargeIn(bool v) async {
    _callBargeIn = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallSpeakShort(bool v) async {
    _callSpeakShort = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallHandsFree(bool v) async {
    _callHandsFree = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallThinkTone(bool v) async {
    _callThinkTone = v;
    notifyListeners();
    await _save();
  }

  Future<void> setCallBg(bool v) async {
    _callBg = v;
    notifyListeners();
    await _save();
  }

  Future<void> setPhoneControl(bool v) async {
    _phoneControl = v;
    notifyListeners();
    await _save();
  }

  Future<void> setSensitiveApps(String v) async {
    _sensitiveApps = customSensitiveApps(v).join(',');
    notifyListeners();
    await _save();
  }

  Future<void> setLanguage(String v) async {
    _language = ['zh_CN', 'zh_TW', 'en'].contains(v) ? v : 'zh_CN';
    notifyListeners();
    await _save();
  }

  Future<void> setDndOn(bool v) async {
    _dndOn = v;
    notifyListeners();
    await _save();
    await _syncReminderGate();
  }

  Future<void> setDndStart(int v) async {
    _dndStart = v.clamp(0, 23);
    notifyListeners();
    await _save();
    await _syncReminderGate();
  }

  Future<void> setDndEnd(int v) async {
    _dndEnd = v.clamp(0, 23);
    notifyListeners();
    await _save();
    await _syncReminderGate();
  }

  Future<void> setAttachHintSeen() async {
    _attachHintSeen = true;
    await _save();
  }

  Future<void> setCallPauseMs(int v) async {
    _callPauseMs = v;
    notifyListeners();
    await _save();
  }
}
