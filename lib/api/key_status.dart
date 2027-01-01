import 'package:flutter/foundation.dart';
import 'engine_status.dart';
import 'local_model_store.dart';
import 'model_provider.dart';
import 'secure_config_error.dart';
import 'xi_api.dart';

/// 模型钥匙状态的唯一来源，和 [EngineStatus] 分开判。
///
/// 引擎连上 ≠ 能聊天：没填钥匙时引擎照样答话，但角色回不了话、
/// 主动找你也发不出来。以前各页把这两种情况混成「引擎未连上」，
/// 用户明明看着引擎已连接，却被告知没连上。
///
/// - [KeyState.ok]：本机存了钥匙且已同步，或引擎里有填好的服务。
/// - [KeyState.pendingSync]：钥匙填了、还没同步到引擎（引擎离线时，
///   或同步试过没成，[syncError] 写明原因、可重试）。
/// - [KeyState.missing]：确认没钥匙——本机没有，引擎连着查过也没有。
/// - [KeyState.unknown]：还没确认（引擎离线、本机也没有，引擎里
///   可能有旧钥匙，不冒充「没钥匙」吓人，也不假报已连）。
///
/// 同步由这里统一触发：自己订阅 [EngineStatus]，引擎一连上就把
/// 待同步的钥匙推过去，成了立刻通知横幅/模型页刷新。以前同步只
/// 藏在自动登录的收尾里且结果被吞掉，引擎连上的通知又赶在同步
/// 完成之前发，横幅按旧状态判完就再没人通知它，永远停在待同步。
enum KeyState { unknown, ok, pendingSync, missing }

class KeyStatus extends ChangeNotifier {
  static final KeyStatus I = KeyStatus._();
  KeyStatus._() {
    EngineStatus.I.addListener(_onEngine);
  }

  KeyState _state = KeyState.unknown;
  KeyState get state => _state;
  bool get isMissing => _state == KeyState.missing;
  bool get needsReminder =>
      _state == KeyState.missing || _state == KeyState.pendingSync;

  bool _syncing = false;

  /// 正在把待同步钥匙推到引擎。界面据此显示「同步中」而不是干等。
  bool get syncing => _syncing;

  String _syncError = '';

  /// 上次同步失败的人话原因；没失败过或已同步成功时为空。
  String get syncError => _syncError;

  /// 常驻提醒文案；不需要提醒时为空。引擎和钥匙哪儿不行写哪儿。
  String get reminderText => switch (_state) {
        KeyState.missing => _syncError.isNotEmpty
            ? '$_syncError——点这里重新填钥匙'
            : EngineStatus.I.isConnected
                ? '引擎已连上，但还没填钥匙——填了才能聊天、主动找你'
                : '还没填钥匙——填了才能聊天、主动找你',
        KeyState.pendingSync => _syncing
            ? '钥匙填好了，正在同步到引擎…'
            : _syncError.isNotEmpty
                ? '钥匙同步没成：$_syncError——点「重试同步」再试一次'
                : EngineStatus.I.isConnected
                    ? '钥匙填好了，还没同步到引擎——点「重试同步」'
                    : '钥匙填好了，还没同步到引擎——引擎连上会自动同步',
        _ => '',
      };

  int _revision = 0;

  /// 钥匙版本：同状态换了一把钥匙也 +1 并通知，账号/模型/横幅
  /// 不用靠返回页面重拉才知道换了。
  int get revision => _revision;
  int _fingerprint = 0;

  void _update(KeyState next,
      {bool? syncing, String? syncError, bool forceNotify = false}) {
    final s = syncing ?? _syncing;
    final e = syncError ?? _syncError;
    if (!forceNotify && next == _state && s == _syncing && e == _syncError) {
      return;
    }
    _state = next;
    _syncing = s;
    _syncError = e;
    _revision++;
    notifyListeners();
  }

  void _onEngine() {
    // 引擎刚连上：待同步的钥匙立刻推过去（refresh 里做），
    // 本机没钥匙也要去引擎里核一遍，才敢报「没钥匙」。
    if (EngineStatus.I.isConnected) refresh();
  }

  Future<void>? _inFlight;

  /// 重新确认钥匙状态；引擎连着且有待同步钥匙时顺手同步。
  /// 并发合并，页面随便调。手动重试也走这里。
  Future<void> refresh() {
    _inFlight ??= _refresh().whenComplete(() => _inFlight = null);
    return _inFlight!;
  }

  // 测试接缝：换掉本机读取/同步/引擎核查，不碰真存储和网络。
  @visibleForTesting
  Future<(ModelConfig, bool)?> Function()? debugLoader;
  @visibleForTesting
  Future<(bool, String)> Function()? debugSyncer;
  @visibleForTesting
  Future<bool> Function()? debugEngineHasKey;

  Future<(ModelConfig, bool)?> _loadLocal() =>
      debugLoader?.call() ?? LocalModelStore.load();

  Future<void> _refresh() async {
    final (ModelConfig, bool)? loaded;
    try {
      loaded = await _loadLocal();
    } on SecureConfigException catch (e) {
      // 加密配置读坏：横幅明说，不静默当「没填钥匙」
      _fingerprint = 0;
      _update(KeyState.missing,
          syncing: false, syncError: e.message, forceNotify: true);
      return;
    }
    final localKey = loaded?.$1.apiKey.trim() ?? '';
    final cfg = loaded?.$1;
    final fp = cfg == null
        ? 0
        : Object.hash(cfg.providerId, cfg.baseUrl, cfg.model, localKey);
    final keyChanged = fp != _fingerprint;
    _fingerprint = fp;
    if (localKey.isNotEmpty) {
      if (!loaded!.$2) {
        _update(KeyState.ok,
            syncing: false, syncError: '', forceNotify: keyChanged);
        return;
      }
      if (!EngineStatus.I.isConnected) {
        // 还没连上：安心等连上自动同步，不算失败。
        _update(KeyState.pendingSync, syncing: false, syncError: '');
        return;
      }
      _update(KeyState.pendingSync, syncing: true, syncError: '');
      (bool, String) result;
      try {
        result = await (debugSyncer?.call() ??
            LocalModelStore.syncToEngineDetailed());
      } catch (e) {
        result = (false, '同步引擎没成：$e');
      }
      if (result.$1) {
        // 回读验落盘：同步说好了但本机还记着待同步，不冒充已配置。
        final (ModelConfig, bool)? back;
        try {
          back = await _loadLocal();
        } on SecureConfigException catch (e) {
          _update(KeyState.missing,
              syncing: false, syncError: e.message, forceNotify: true);
          return;
        }
        if (back != null && back.$2) {
          _update(KeyState.pendingSync,
              syncing: false, syncError: '同步后本机状态没更新');
          return;
        }
        _update(KeyState.ok,
            syncing: false, syncError: '', forceNotify: keyChanged);
      } else {
        _update(KeyState.pendingSync, syncing: false, syncError: result.$2);
      }
      return;
    }
    if (!EngineStatus.I.isConnected) {
      // 本机没有、引擎又查不了：不下结论。
      _update(KeyState.unknown, syncing: false, syncError: '');
      return;
    }
    try {
      final anyKey = await (debugEngineHasKey?.call() ?? _engineHasKey());
      _update(anyKey ? KeyState.ok : KeyState.missing,
          syncing: false, syncError: '', forceNotify: keyChanged);
    } catch (_) {
      _update(KeyState.unknown, syncing: false, syncError: '');
    }
  }

  Future<bool> _engineHasKey() async {
    final j = await XiApi.I.channels();
    final channels =
        (j['channels'] as List? ?? const []).whereType<Map>().toList();
    return channels.any((c) => c['keyConfigured'] == true);
  }

  /// 模型页保存/删除钥匙后直接定性，不等下一次刷新。
  void reportSaved({required bool pendingSync}) =>
      _update(pendingSync ? KeyState.pendingSync : KeyState.ok,
          syncing: false,
          syncError: pendingSync ? _syncError : '',
          forceNotify: true);
  void reportCleared() => _update(KeyState.missing,
      syncing: false, syncError: '', forceNotify: true);

  @visibleForTesting
  void debugSet(KeyState s) => _update(s, syncing: false, syncError: '');

  @visibleForTesting
  void debugReset() {
    debugLoader = null;
    debugSyncer = null;
    debugEngineHasKey = null;
    _inFlight = null;
    _fingerprint = 0;
    _update(KeyState.unknown, syncing: false, syncError: '');
  }
}
