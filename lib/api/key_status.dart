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

  // 自动修复（本机记着已同步、引擎里却没钥匙）每个连接代次每把
  // 钥匙最多自动试一次，失败留原因等手动重试，不循环锤引擎、
  // 也不反复把当前模型切回去。手动重试（manual）不受此限。
  int _autoRepairEpoch = -1;
  int _autoRepairFingerprint = 0;
  // 本连接代次已回读确认引擎有这把钥匙：同代次内各页刷新不重复
  // 拉清单；引擎重连代次变了必须重验（钥匙可能就是那时丢的）。
  int _verifiedEpoch = -1;
  int _verifiedFingerprint = 0;

  /// 重新确认钥匙状态；引擎连着时回读引擎清单核对本机钥匙，
  /// 引擎里真没有就自动重新同步并回读确认。并发合并，页面随便调。
  /// [manual] 是用户点了「重试同步」：自动修复失败过也再真试一次。
  Future<void> refresh({bool manual = false}) {
    final running = _inFlight;
    if (running != null) {
      if (manual) return running.then((_) => refresh(manual: true));
      return running;
    }
    _inFlight =
        _refresh(manual: manual).whenComplete(() => _inFlight = null);
    return _inFlight!;
  }

  // 测试接缝：换掉本机读取/同步/引擎核查，不碰真存储和网络。
  @visibleForTesting
  Future<(ModelConfig, bool)?> Function()? debugLoader;
  @visibleForTesting
  Future<(bool, String)> Function({bool force})? debugSyncer;
  @visibleForTesting
  Future<bool> Function()? debugEngineHasKey;
  @visibleForTesting
  Future<bool> Function(ModelConfig)? debugEngineHasLocalKey;

  Future<(ModelConfig, bool)?> _loadLocal() =>
      debugLoader?.call() ?? LocalModelStore.load();

  Future<void> _refresh({bool manual = false}) async {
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
      if (!EngineStatus.I.isConnected) {
        // 还没连上：待同步的安心等连上自动同步；记着已同步的
        // 这会儿查不了引擎，先按已配置显示、不假报待同步。
        _update(loaded!.$2 ? KeyState.pendingSync : KeyState.ok,
            syncing: false,
            syncError: '',
            forceNotify: keyChanged && !loaded.$2);
        return;
      }
      var force = false;
      if (!loaded!.$2) {
        // 本机记着已同步也不能直接信：引擎重启/凭据丢了之后标记
        // 还是「已同步」，以前就永远停在待同步等用户手动保存。
        // 连上先回读引擎清单，确认真有才报已配置。
        if (!manual &&
            _verifiedEpoch == EngineStatus.I.connectEpoch &&
            _verifiedFingerprint == fp &&
            _state == KeyState.ok) {
          _update(KeyState.ok,
              syncing: false, syncError: '', forceNotify: keyChanged);
          return;
        }
        bool engineHas;
        try {
          engineHas = await (debugEngineHasLocalKey?.call(cfg!) ??
              _engineHasLocalKey(cfg!));
        } catch (_) {
          // 清单没拉到：不下结论。原来已配置就先保持，免得网络
          // 抖一下横幅就冒出来；没定性过就明说没确认到可重试。
          if (_state == KeyState.ok) {
            _update(KeyState.ok,
                syncing: false, syncError: '', forceNotify: keyChanged);
          } else {
            _update(KeyState.pendingSync,
                syncing: false,
                syncError: '没确认到引擎里有没有这把钥匙（引擎忙或网络抖了一下）');
          }
          return;
        }
        if (engineHas) {
          _verifiedEpoch = EngineStatus.I.connectEpoch;
          _verifiedFingerprint = fp;
          _update(KeyState.ok,
              syncing: false, syncError: '', forceNotify: keyChanged);
          return;
        }
        // 引擎里真没有：自动重新同步。同一连接代次同一把钥匙
        // 自动只试一次，失败后等用户点「重试同步」（manual）。
        final epoch = EngineStatus.I.connectEpoch;
        if (!manual &&
            _autoRepairEpoch == epoch &&
            _autoRepairFingerprint == fp &&
            _syncError.isNotEmpty) {
          _update(KeyState.pendingSync, syncing: false);
          return;
        }
        _autoRepairEpoch = epoch;
        _autoRepairFingerprint = fp;
        force = true;
      }
      _update(KeyState.pendingSync, syncing: true, syncError: '');
      (bool, String) result;
      try {
        result = await (debugSyncer?.call(force: force) ??
            LocalModelStore.syncToEngineDetailed(force: force));
      } catch (e) {
        result = (false, '同步没成：$e');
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
        // 同步内部已回读确认引擎真有钥匙，本代次不用再验一遍。
        _verifiedEpoch = EngineStatus.I.connectEpoch;
        _verifiedFingerprint = fp;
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

  /// 回读引擎清单，确认本机这套配置的钥匙真在引擎里（force 真拉，
  /// 不吃 3 秒短缓存的旧清单）。
  Future<bool> _engineHasLocalKey(ModelConfig cfg) async {
    final j = await XiApi.I.channels(force: true);
    final channels = (j['channels'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return engineHasLocalKey(channels, cfg);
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
    debugEngineHasLocalKey = null;
    _inFlight = null;
    _fingerprint = 0;
    _autoRepairEpoch = -1;
    _autoRepairFingerprint = 0;
    _verifiedEpoch = -1;
    _verifiedFingerprint = 0;
    _update(KeyState.unknown, syncing: false, syncError: '');
  }
}
