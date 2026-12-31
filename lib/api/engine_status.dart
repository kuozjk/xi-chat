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
  void reportOffline(String reason, {DateTime? requestStartedAt}) {
    final ok = _lastSuccessAt;
    if (requestStartedAt != null &&
        ok != null &&
        ok.isAfter(requestStartedAt)) {
      return;
    }
    _set(EngineConnection.offline, reason.trim());
  }

  /// 换了引擎地址 / 测试重置：回到「确认中」，等下一次真实请求定性。
  void reset() {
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
