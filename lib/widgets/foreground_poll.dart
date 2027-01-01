import 'dart:async';

import 'package:flutter/widgets.dart';

/// 前台轮询：只在应用在前台、且页面可见时按 [interval] 跑；
/// 切后台/锁屏/页面被盖住（[setVisible] false）就暂停
/// （或降到 [backgroundInterval]），回前台/重新可见时先立刻
/// 补一拍再恢复节奏，不等下一个周期才回过神。
///
/// 以前各页都是裸 Timer.periodic：设置页 3 秒、引擎页 1 秒、
/// 首页「我的」30 秒等在后台照样拉接口/读状态文件，费电也
/// 抢引擎。事件流（SSE）不在此列——它要收新消息通知。
class ForegroundPoller with WidgetsBindingObserver {
  ForegroundPoller({
    required this.interval,
    required this.onTick,
    this.backgroundInterval,
    this.tickOnResume = true,
  });

  /// 前台周期。
  final Duration interval;

  /// 后台/不可见周期；null = 完全暂停（默认）。
  final Duration? backgroundInterval;

  /// 回到前台/重新可见时是否立刻补一拍。
  final bool tickOnResume;

  final void Function() onTick;

  Timer? _timer;
  bool _started = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _visible = true;

  /// 当前是否在按前台节奏跑（前台且可见）。
  bool get isActive => _started && _foreground && _visible;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    // 启动时应用可能已经在后台（比如后台被拉起），别先按前台跑。
    _foreground =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
            WidgetsBinding.instance.lifecycleState == null;
    WidgetsBinding.instance.addObserver(this);
    _restart();
  }

  /// 页面可见性（IndexedStack 非当前 tab、被别的页盖住等）。
  /// 变可见时和回前台一样立刻补一拍。
  void setVisible(bool visible) {
    if (_disposed || _visible == visible) return;
    final wasActive = isActive;
    _visible = visible;
    if (!_started) return;
    _restart();
    if (!wasActive && isActive && tickOnResume) onTick();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    final wasActive = isActive;
    // inactive 只是暂时被打断（通知栏、权限弹窗），也先停：
    // 回来 resumed 会立刻补一拍，不会漏。
    _foreground = state == AppLifecycleState.resumed;
    if (!_started) return;
    _restart();
    if (!wasActive && isActive && tickOnResume) onTick();
  }

  void _restart() {
    _timer?.cancel();
    _timer = null;
    if (!_started || _disposed) return;
    final period = isActive ? interval : backgroundInterval;
    if (period == null) return;
    _timer = Timer.periodic(period, (_) => onTick());
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }
}
