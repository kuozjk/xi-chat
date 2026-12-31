import 'package:flutter/foundation.dart';
import 'engine_status.dart';
import 'local_model_store.dart';
import 'xi_api.dart';

/// 模型钥匙状态的唯一来源，和 [EngineStatus] 分开判。
///
/// 引擎连上 ≠ 能聊天：没填钥匙时引擎照样答话，但角色回不了话、
/// 主动找你也发不出来。以前各页把这两种情况混成「引擎未连上」，
/// 用户明明看着引擎已连接，却被告知没连上。
///
/// - [KeyState.ok]：本机存了钥匙且已同步，或引擎里有填好的服务。
/// - [KeyState.pendingSync]：钥匙填了、还没同步到引擎（引擎离线时）。
/// - [KeyState.missing]：确认没钥匙——本机没有，引擎连着查过也没有。
/// - [KeyState.unknown]：还没确认（引擎离线、本机也没有，引擎里
///   可能有旧钥匙，不冒充「没钥匙」吓人，也不假报已连）。
enum KeyState { unknown, ok, pendingSync, missing }

class KeyStatus extends ChangeNotifier {
  static final KeyStatus I = KeyStatus._();
  KeyStatus._();

  KeyState _state = KeyState.unknown;
  KeyState get state => _state;
  bool get isMissing => _state == KeyState.missing;
  bool get needsReminder =>
      _state == KeyState.missing || _state == KeyState.pendingSync;

  /// 常驻提醒文案；不需要提醒时为空。引擎和钥匙哪儿不行写哪儿。
  String get reminderText => switch (_state) {
        KeyState.missing => EngineStatus.I.isConnected
            ? '引擎已连上，但还没填钥匙——填了才能聊天、主动找你'
            : '还没填钥匙——填了才能聊天、主动找你',
        KeyState.pendingSync => '钥匙填好了，还没同步到引擎——引擎连上会自动同步',
        _ => '',
      };

  void _set(KeyState next) {
    if (next == _state) return;
    _state = next;
    notifyListeners();
  }

  Future<void>? _inFlight;

  /// 重新确认钥匙状态。并发合并，页面随便调。
  Future<void> refresh() {
    _inFlight ??= _refresh().whenComplete(() => _inFlight = null);
    return _inFlight!;
  }

  Future<void> _refresh() async {
    final loaded = await LocalModelStore.load();
    final localKey = loaded?.$1.apiKey.trim() ?? '';
    if (localKey.isNotEmpty) {
      _set(loaded!.$2 ? KeyState.pendingSync : KeyState.ok);
      return;
    }
    if (!EngineStatus.I.isConnected) {
      // 本机没有、引擎又查不了：不下结论。
      _set(KeyState.unknown);
      return;
    }
    try {
      final j = await XiApi.I.channels();
      final channels = (j['channels'] as List? ?? const [])
          .whereType<Map>()
          .toList();
      final anyKey = channels.any((c) => c['keyConfigured'] == true);
      _set(anyKey ? KeyState.ok : KeyState.missing);
    } catch (_) {
      _set(KeyState.unknown);
    }
  }

  /// 模型页保存/删除钥匙后直接定性，不等下一次刷新。
  void reportSaved({required bool pendingSync}) =>
      _set(pendingSync ? KeyState.pendingSync : KeyState.ok);
  void reportCleared() => _set(KeyState.missing);

  @visibleForTesting
  void debugSet(KeyState s) => _set(s);
}
