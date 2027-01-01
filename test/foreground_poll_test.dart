import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/widgets/foreground_poll.dart';

/// 后台轮询收敛回归：切后台/不可见暂停，回前台/重新可见
/// 立刻补一拍；以前各页裸 Timer.periodic 后台照样跑。
void main() {
  testWidgets('前台按周期跑，后台暂停，回前台立刻补一拍', (tester) async {
    var ticks = 0;
    final poller = ForegroundPoller(
        interval: const Duration(seconds: 1), onTick: () => ticks++);
    addTearDown(poller.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    poller.start();

    await tester.pump(const Duration(seconds: 3));
    expect(ticks, 3);
    expect(poller.isActive, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(poller.isActive, isFalse);
    await tester.pump(const Duration(seconds: 10));
    expect(ticks, 3, reason: '后台不许继续轮询');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(ticks, 4, reason: '回前台立刻补一拍，不等下一个周期');
    await tester.pump(const Duration(seconds: 2));
    expect(ticks, 6);
    poller.dispose();
  });

  testWidgets('不可见暂停，重新可见立刻补一拍', (tester) async {
    var ticks = 0;
    final poller = ForegroundPoller(
        interval: const Duration(seconds: 1), onTick: () => ticks++);
    addTearDown(poller.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    poller.start();
    await tester.pump(const Duration(seconds: 2));
    expect(ticks, 2);

    poller.setVisible(false);
    await tester.pump(const Duration(seconds: 5));
    expect(ticks, 2, reason: '非当前 tab/被盖住时不轮询');

    poller.setVisible(true);
    expect(ticks, 3, reason: '重新可见立刻补一拍');
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, 4);
    poller.dispose();
  });

  testWidgets('后台降频：backgroundInterval 内只跑慢周期', (tester) async {
    var ticks = 0;
    final poller = ForegroundPoller(
      interval: const Duration(seconds: 1),
      backgroundInterval: const Duration(seconds: 10),
      onTick: () => ticks++,
    );
    addTearDown(poller.dispose);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    poller.start();
    await tester.pump(const Duration(seconds: 2));
    expect(ticks, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 25));
    expect(ticks, 4, reason: '后台 10 秒一拍，25 秒只跑 2 拍');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(ticks, 5, reason: '回前台立刻补一拍');
    poller.dispose();
  });

  testWidgets('dispose 后不再跑', (tester) async {
    var ticks = 0;
    final poller = ForegroundPoller(
        interval: const Duration(seconds: 1), onTick: () => ticks++);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    poller.start();
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, 1);
    poller.dispose();
    await tester.pump(const Duration(seconds: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 5));
    expect(ticks, 1);
  });
}
