import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/audio/xi_notify.dart';
import 'package:xi_chat/xi_paths.dart';

// 底层全查（2027-01-02）回归：
// 1. 同一文件并发 writeVerified 共用一个 .tmp 会交错截断/改名落空。
// 2. 未读并发增减各读旧 map 再发布，后写的盖掉先写的计数。
void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_bottom_audit');
    XiPaths.dirOverride = dir.path;
    XiNotify.debugResetUnread();
  });

  tearDown(() async {
    XiNotify.debugResetUnread();
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('同一文件并发保存串行落盘，最后一份完整', () async {
    final results = await Future.wait([
      for (var i = 0; i < 20; i++)
        XiPaths.writeVerified('draft.txt', '内容$i-${'x' * 200}'),
    ]);
    expect(results, everyElement(isTrue));
    expect(await XiPaths.file('draft.txt').readAsString(),
        '内容19-${'x' * 200}');
  });

  test('未读并发计数不丢，清与记串行不复活', () async {
    await Future.wait([
      for (var i = 0; i < 10; i++)
        XiNotify.markUnread('chat-a', messageId: 'a$i'),
      for (var i = 0; i < 5; i++)
        XiNotify.markUnread('chat-b', messageId: 'b$i'),
    ]);
    expect(XiNotify.unreadFor('chat-a'), 10);
    expect(XiNotify.unreadFor('chat-b'), 5);
    expect(XiNotify.unread.value, 15);

    // 清 chat-a 与给 chat-b 记一条同时发生，两边都不能丢。
    await Future.wait([
      XiNotify.clearUnread('chat-a'),
      XiNotify.markUnread('chat-b', messageId: 'b5'),
    ]);
    expect(XiNotify.unreadFor('chat-a'), 0);
    expect(XiNotify.unreadFor('chat-b'), 6);

    XiNotify.debugResetUnread();
    await XiNotify.loadUnread();
    expect(XiNotify.unreadFor('chat-a'), 0, reason: '清掉的重启不复活');
    expect(XiNotify.unreadFor('chat-b'), 6);
  });
}
