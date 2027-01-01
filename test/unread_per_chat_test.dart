import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/audio/xi_notify.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_unread');
    XiPaths.dirOverride = dir.path;
    XiNotify.debugResetUnread();
  });

  tearDown(() async {
    XiNotify.debugResetUnread();
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('未读按聊天计', () {
    test('每个聊天各计各的，底栏总数是各行之和', () async {
      await XiNotify.markUnread('chat-a', messageId: 'm1');
      await XiNotify.markUnread('chat-a', messageId: 'm2');
      await XiNotify.markUnread('chat-b', messageId: 'm3');
      expect(XiNotify.unreadFor('chat-a'), 2);
      expect(XiNotify.unreadFor('chat-b'), 1);
      expect(XiNotify.unreadFor('chat-c'), 0);
      expect(XiNotify.unread.value, 3);
    });

    test('正打开看的聊天来新消息不计未读，别的聊天照计', () async {
      await XiNotify.setOpenChat('chat-a');
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isFalse);
      expect(await XiNotify.markUnread('chat-b', messageId: 'm2'), isTrue);
      expect(XiNotify.unreadFor('chat-a'), 0);
      expect(XiNotify.unreadFor('chat-b'), 1);
      expect(XiNotify.unread.value, 1);
    });

    test('点进看完只清这个聊天，总数扣减，别的保留', () async {
      await XiNotify.markUnread('chat-a', messageId: 'm1');
      await XiNotify.markUnread('chat-a', messageId: 'm2');
      await XiNotify.markUnread('chat-b', messageId: 'm3');
      await XiNotify.setOpenChat('chat-a');
      expect(XiNotify.unreadFor('chat-a'), 0);
      expect(XiNotify.unreadFor('chat-b'), 1);
      expect(XiNotify.unread.value, 1);
    });

    test('同一条消息重复送达只计一次；归不到聊天的不计', () async {
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isTrue);
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isFalse);
      expect(await XiNotify.markUnread('', messageId: 'm2'), isFalse);
      expect(XiNotify.unread.value, 1);
    });

    test('持久化：重启读回未读，清掉的重启不复活', () async {
      await XiNotify.markUnread('chat-a', messageId: 'm1');
      await XiNotify.markUnread('chat-b', messageId: 'm2');
      await XiNotify.markUnread('chat-b', messageId: 'm3');
      await XiNotify.clearUnread('chat-a');

      // 模拟重启：内存清掉，只靠落盘文件读回。
      XiNotify.debugResetUnread();
      await XiNotify.loadUnread();
      expect(XiNotify.unreadFor('chat-a'), 0, reason: '清掉的不能复活');
      expect(XiNotify.unreadFor('chat-b'), 2);
      expect(XiNotify.unread.value, 2);
    });

    test('事件归属：自带 sessionId 优先，没有就归绑定会话', () {
      expect(
          unreadChatIdForEvent({
            'sessionId': 's1',
            'message': {'sessionId': 's2'}
          }, 's3'),
          's1');
      expect(
          unreadChatIdForEvent({
            'message': {'sessionId': 's2'}
          }, 's3'),
          's2');
      expect(unreadChatIdForEvent({'message': {}}, 's3'), 's3');
      expect(unreadChatIdForEvent({}, ''), '');
    });
  });

  testWidgets('未读红点：0 不显示，数字照显，超 99 显示 99+', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: const Scaffold(
        body: Row(children: [
          UnreadBadge(count: 0),
          UnreadBadge(count: 3),
          UnreadBadge(count: 120),
        ]),
      ),
    ));
    expect(find.text('0'), findsNothing);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('99+'), findsOneWidget);
  });
}
