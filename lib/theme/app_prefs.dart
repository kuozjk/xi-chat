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
    // 先等已排队的保存真落盘再读，免得读到旧文件又被队列里的
    // 旧快照盖回去，内存和磁盘对不上。
    await _saveChain;
    try {
      final raw = await _file.readAsString();
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _applyJson(j);
      // 记下最后一次验过落盘的内容：之后保存失败就回滚到这里，
      // 保证内存里看到的和重启后读到的永远是同一份。
      _persistedData = raw;
      notifyListeners();
    } catch (_) {
      // 没文件/文件坏了：重启后也是默认值，回滚基线同理为空。
      _persistedData = null;
    }
    // 启动就把提醒闸门同步给原生闹钟，关着的真取消、开着的按清单重排
    await _syncReminderGate();
  }

  void _applyJson(Map<String, dynamic> j) {
    final s = (j['textScale'] as num?)?.toDouble() ?? 1.0;
    _textScale = s.clamp(1.0, 1.4); // 档位只有标准/大/特大，旧小档位归一到标准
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
  Future<bool> importSettings(Map<String, dynamic> j) async {
    final keep = <String, dynamic>{
      'phoneControl': _phoneControl,
      'notifyDigest': _notifyDigest,
      'usageStats': _usageStats,
      'lifeReminders': _lifeReminders,
      'professionalMode': _professionalMode,
    };
    _applyJson({...j, ...keep});
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;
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

  Future<bool> setTextScale(double v) async {
    _textScale = v.clamp(1.0, 1.4); // 档位只有标准/大/特大，旧小档位归一到标准
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> _saveChain = Zone.root.run(() => Future.value(true));

  /// 最近一次保存是否真落盘（写完回读对上才算）。界面报「存好了」前看它，
  /// 或直接用各 setter 的返回值；没存上不许假报。
  bool lastSaveOk = true;

  /// 最近一次保存失败的原因（写盘异常/回读不一致）；保存成功后清掉。
  /// setter 返回 false 时界面可查它说明到底哪一步没成。
  Object? lastPersistError;

  // 最后一次回读验过落盘的整份内容；null = 磁盘上还没有（或已坏）。
  // 保存失败的回滚基线就是它，而不是「上一次内存值」——连着改几个
  // 开关时中间值可能从没落过盘，退回中间值重启后还是会变。
  String? _persistedData;

  // 改动序号：每次保存对应一次内存改动。失败时若已有更新的改动排在
  // 后面，先不回滚——后面那份快照包含这次改动，它落盘成功就全算数，
  // 它也失败时再一次性退回 _persistedData，不会退一半。
  int _saveGen = 0;

  Future<void> _writeVerified(String data) async {
    await _file.parent.create(recursive: true);
    final tmp = XiPaths.file('xi_prefs.json.tmp');
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(_file.path);
    if (await _file.readAsString() != data) {
      throw StateError('设置写完回读不一致');
    }
  }

  // 多个开关连着改时串行落盘，避免并发写同一文件互相截断成空文件。
  // 写完回读逐字对上才回 true；写失败/对不上回 false，且内存退回
  // 最后一次验过落盘的状态并通知界面，不许界面显示已改、重启又变回去。
  Future<bool> _save() {
    final data = jsonEncode(_toJson());
    final gen = ++_saveGen;
    // 保存链固定在 root zone 跑：调用方在什么 zone（界面回调/测试
    // fake-async）都不影响落盘完成，后续 await 不会等一个永远
    // 不被泵送的 zone。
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
            // 没有更新的改动在排队：这次改动没落盘，内存退回基线。
            // 先尽力把磁盘也恢复成基线（改名已成但回读不一致时磁盘
            // 上是新数据，不恢复的话重启又会冒出来）；磁盘真坏了
            // 恢复也会失败，此时旧文件原样未动，仍与基线一致。
            try {
              final base = _persistedData;
              if (base == null) {
                if (await _file.exists()) await _file.delete();
              } else {
                await _writeVerified(base);
              }
            } catch (_) {}
            // 恢复磁盘期间若又有新改动进来，内存已是新值，别盖掉它，
            // 交给排在后面的那次保存成败决定。
            if (gen == _saveGen) {
              _applyJson(_persistedData == null
                  ? const {}
                  : jsonDecode(_persistedData!) as Map<String, dynamic>);
              notifyListeners();
            }
          }
          return false;
        }
      });
      return _saveChain;
    });
  }

  Future<bool> setSystemTts(bool v) async {
    _systemTts = v;
    _ttsMode = v ? 'system' : 'deepseek';
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setSplitReplies(bool v) async {
    _splitReplies = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setPatEnabled(bool v) async {
    _patEnabled = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setReduceMotion(bool v) async {
    _reduceMotion = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setVoiceAsMessage(bool v) async {
    _voiceAsMessage = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setReplyVoice(bool v) async {
    _replyVoice = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setReplyPace(double v) async {
    _replyPace = v.clamp(0.5, 1.6);
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setSimpleMode(bool v) async {
    _simpleMode = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setBlindMode(bool v) async {
    _blindMode = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setProfessionalMode(bool v) async {
    _professionalMode = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setNotifyNew(bool v) async {
    _notifyNew = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setNotifyAlert(bool v) async {
    _notifyAlert = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setNotifyRemind(bool v) async {
    _notifyRemind = v;
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;}

  Future<bool> setLifeReminders(bool v) async {
    _lifeReminders = v;
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;}

  Future<bool> setUsageStats(bool v) async {
    _usageStats = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setTokenMode(String v) async {
    _tokenMode = ['save', 'balance', 'quality'].contains(v) ? v : 'balance';
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setNotifyDigest(bool v) async {
    _notifyDigest = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setTtsMode(String v) async {
    _ttsMode =
        ['system', 'breeze', 'deepseek', 'openai'].contains(v) ? v : 'system';
    _systemTts = _ttsMode == 'system';
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setTtsSpeed(double v) async {
    _ttsSpeed = v.clamp(0.5, 2.0);
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setAsrMode(String v) async {
    _asrMode = ['auto', 'deepseek', 'openai'].contains(v) ? v : 'auto';
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setAsrLang(String v) async {
    _asrLang = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallAutoRead(bool v) async {
    _callAutoRead = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallBargeIn(bool v) async {
    _callBargeIn = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallSpeakShort(bool v) async {
    _callSpeakShort = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallHandsFree(bool v) async {
    _callHandsFree = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallThinkTone(bool v) async {
    _callThinkTone = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallBg(bool v) async {
    _callBg = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setPhoneControl(bool v) async {
    _phoneControl = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setSensitiveApps(String v) async {
    _sensitiveApps = customSensitiveApps(v).join(',');
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setLanguage(String v) async {
    _language = ['zh_CN', 'zh_TW', 'en'].contains(v) ? v : 'zh_CN';
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  Future<bool> setDndOn(bool v) async {
    _dndOn = v;
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;}

  Future<bool> setDndStart(int v) async {
    _dndStart = v.clamp(0, 23);
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;}

  Future<bool> setDndEnd(int v) async {
    _dndEnd = v.clamp(0, 23);
    notifyListeners();
    final ok = await _save();
    await _syncReminderGate();
    return ok;}

  Future<bool> setAttachHintSeen() async {
    _attachHintSeen = true;
    final ok = await _save();
    return ok;
  }

  Future<bool> setCallPauseMs(int v) async {
    _callPauseMs = v;
    notifyListeners();
    final ok = await _save();
    return ok;
  }

  /// 用法模式三件套一次落盘：以前欢迎页连着调三个 setter，
  /// 第二个失败时第一个已经存了，模式组合半新半旧。
  Future<bool> setUsageModes({
    required bool simple,
    required bool professional,
    required bool blind,
  }) async {
    _simpleMode = simple;
    _professionalMode = professional;
    _blindMode = blind;
    notifyListeners();
    return _save();
  }

  /// 欢迎页收尾的全部偏好一次落盘：模式+通知+声音要么全存上、
  /// 要么全退回，不许存一半就进首页假报设置好了。
  Future<bool> setWelcomePrefs({
    required bool notifyNew,
    required bool simple,
    required bool professional,
    required bool blind,
    required String ttsMode,
  }) async {
    _notifyNew = notifyNew;
    _simpleMode = simple;
    _professionalMode = professional;
    _blindMode = blind;
    _ttsMode = ['system', 'breeze', 'deepseek', 'openai'].contains(ttsMode)
        ? ttsMode
        : 'system';
    _systemTts = _ttsMode == 'system';
    notifyListeners();
    return _save();
  }
}
