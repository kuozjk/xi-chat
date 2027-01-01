import 'dart:async';
import 'package:flutter/foundation.dart';

/// 引擎连接状态的唯一来源。
///
/// 以前各页各判各的：动态页看有没有登录 cookie、我的页看任意一个接口
/// 成功、设置页看本机引擎进程写的状态文件、权限/日子页看自己那次请求
/// 成没成。引擎刚起来时各页加载时机不同，就会出现「动态离线、我的
/// 已连接、设置运行中」这种对不上的情况。
///
/// 现在只认这一份状态，由 XiApi 的真实请求结果喂养：
/// - 已认证请求成功（或登录成功）→ [EngineConnection.connected]
/// - 连不上 / 超时 / 引擎未就绪 / 未登录（401）→ [EngineConnection.offline]
/// - 单个接口业务报错（500/402/429 等，引擎明明答话了）不算离线，
///   仍是已连接；那一页自己标注「本机记录」说明数据没拉到最新。
/// - 还没确认过 → [EngineConnection.checking]，界面显示「确认中」，
///   不先报离线也不假报已连接。
///
/// 各页订阅本对象（addListener / AnimatedBuilder），状态一变全部页面
/// 同步刷新；离线时显示的缓存数据必须标注本机数据。
enum EngineConnection { checking, connected, offline }

class EngineStatus extends ChangeNotifier {
  static final EngineStatus I = EngineStatus._();
  EngineStatus._();

  EngineConnection _connection = EngineConnection.checking;
  String _reason = '';

  /// 连接代次：每次从非已连接进入已连接 +1（reset 也 +1 作废旧代）。
  /// 各页靠它判断「这次连上我自动重试过没有」，避免在途请求失败后
  /// 没有新边沿通知、stale 永远清不掉，也避免无限重试锤引擎。
  int _connectEpoch = 0;
  int get connectEpoch => _connectEpoch;
  DateTime? _updatedAt;
  DateTime? _lastSuccessAt;

  EngineConnection get connection => _connection;
  bool get isConnected => _connection == EngineConnection.connected;
  bool get isOffline => _connection == EngineConnection.offline;

  /// 还没确认过（启动/换引擎地址后），界面应显示「确认中」。
  bool get isChecking => _connection == EngineConnection.checking;

  /// 至少确认过一次（已连接或离线），不再是「确认中」。
  bool get isChecked => !isChecking;

  /// 离线时的人话原因（连不上/还没登录…），已连接时为空。
  String get reason => _reason;
  DateTime? get updatedAt => _updatedAt;
  DateTime? get lastSuccessAt => _lastSuccessAt;

  /// 统一状态文案。各页只换离线时的数据后缀（本机动态/本机记录…），
  /// 连接判断本身不许再各写一套。
  String label({String offlineSuffix = '本机数据'}) => switch (_connection) {
        EngineConnection.checking => '确认中',
        EngineConnection.connected => '已连接',
        EngineConnection.offline => '离线 · $offlineSuffix',
      };

  void _set(EngineConnection next, String reason) {
    if (next == EngineConnection.connected &&
        _connection != EngineConnection.connected) {
      _connectEpoch++;
    }
    final changed = next != _connection || reason != _reason;
    _connection = next;
    _reason = reason;
    _updatedAt = DateTime.now();
    if (changed) notifyListeners();
  }

  /// 一次已认证请求（或登录）成功：引擎真连上了。
  void reportConnected() {
    _lastSuccessAt = DateTime.now();
    _set(EngineConnection.connected, '');
  }

  /// 一次请求确认连不上。[requestStartedAt] 是这次请求发出的时刻：
  /// 请求发出后已经有别的请求成功过（引擎在它飞行途中起来了），
  /// 这次旧失败不许把状态打回离线——那正是各页对不上的竞态来源。
  void reportOffline(String reason,
      {DateTime? requestStartedAt, bool force = false}) {
    final ok = _lastSuccessAt;
    if (requestStartedAt != null &&
        ok != null &&
        ok.isAfter(requestStartedAt)) {
      return;
    }
    // 防抖：刚成功过 12 秒内的单次失败（事件流断开重连、并发
    // 401/超时）不把整机打成离线，否则界面重试横幅一会有
    // 一会没有。真停/真重启走 force 立即定性；持续失败超过
    // 窗口后下一次失败照常判离线。
    if (!force &&
        _connection == EngineConnection.connected &&
        ok != null &&
        DateTime.now().difference(ok) < const Duration(seconds: 12)) {
      return;
    }
    _set(EngineConnection.offline, reason.trim());
  }

  /// 换了引擎地址 / 测试重置：回到「确认中」，等下一次真实请求定性。
  void reset() {
    _connectEpoch++;
    _lastSuccessAt = null;
    _set(EngineConnection.checking, '');
  }

  /// 仅测试用：直接摆一个状态，验各页订阅同一来源。
  @visibleForTesting
  void debugSet(EngineConnection connection, {String reason = ''}) {
    if (connection == EngineConnection.connected) {
      _lastSuccessAt = DateTime.now();
    }
    _set(connection, reason);
  }
}

/// stale 数据的有界自动重试：每个连接代次最多自动重试一次。
///
/// 根因：页面加载在途时引擎连上（边沿通知被 _busy/_fetching 挡掉），
/// 随后这次旧请求失败把页面标 stale；此时状态已是已连接、
/// reportConnected 不再通知，没有任何人再触发刷新，页面就一直
/// 显示「已连接 · 本机记录」等用户手动点重试。各页在加载结束时
/// 若仍 stale 且已连接，用 claim() 抢一次自动重试；接口持续
/// 报错时每代只多打一次，不会无限循环，手动重试不受影响。
/// 页面加载闸门：加载中又来刷新/边沿通知不吞掉，排队补拉一次；
/// 每次排队代次+1，旧请求结果作废不写界面。await 的人等补拉结果。
class LoadGate {
  bool busy = false;
  int gen = 0;
  bool isCurrent(int g) => g == gen;
  Future<void>? _tail;
  Future<dynamic>? _queued;
  bool _queuedForce = false;

  Future<T?> run<T>(Future<T> Function(int gen, bool force) task,
      {bool force = false}) {
    if (busy) {
      gen++; // 旧在途结果作废，补拉的才算数
      if (_queued != null) {
        _queuedForce = _queuedForce || force;
        return _queued as Future<T?>;
      }
    }
    final prev = _tail;
    late final Future<T?> result;
    result = () async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      busy = true;
      final g = ++gen;
      final f = force || _queuedForce;
      _queued = null;
      _queuedForce = false;
      try {
        return await task(g, f);
      } finally {
        busy = false;
      }
    }();
    _tail = result.then((_) {}, onError: (_) {});
    if (prev != null) _queued = result;
    return result;
  }
}

class StaleRetry {
  int _claimedEpoch = -1;

  /// 本代还没自动重试过且现在已连接 → 抢到，返回 true。
  bool claim() {
    if (!EngineStatus.I.isConnected) return false;
    final epoch = EngineStatus.I.connectEpoch;
    if (epoch == _claimedEpoch) return false;
    _claimedEpoch = epoch;
    return true;
  }
}
