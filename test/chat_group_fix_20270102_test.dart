import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/audio/xi_notify.dart';
import 'package:xi_chat/chat/message_split.dart';
import 'package:xi_chat/pages/chat_page.dart' show displayChatText;
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/key_banner.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  group('time 标记不外露', () {
    test('开头/中间/多处/残缺标记都剥掉', () {
      expect(stripHiddenTimeMarkers('[[time:2027-01-02 周六 13:00]]\n你好'), '你好');
      expect(stripHiddenTimeMarkers('你好 [[time:2027-01-02]] 世界'), '你好 世界');
      expect(stripHiddenTimeMarkers('[[time:a]]一[[time:b]]二'), '一二');
      expect(stripHiddenTimeMarkers('说到一半 [[time:2027-01'), '说到一半 ');
      expect(stripHiddenTimeMarkers('普通文字'), '普通文字');
    });

    test('气泡显示文本同样剥标记', () {
      expect(displayChatText('[[time:x]]\n在不'), '在不');
      expect(displayChatText('回你 [[time:x]] 了'), '回你 了');
    });
  });

  group('通知红点', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('xicore_badge');
      XiPaths.dirOverride = dir.path;
      XiNotify.debugResetUnread();
    });
    tearDown(() async {
      XiNotify.debugResetUnread();
      XiPaths.dirOverride = null;
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('聊天页已打开但会话未解析时不误计未读', () async {
      XiNotify.chatPageOpened();
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isFalse);
      expect(XiNotify.unread.value, 0);
      XiNotify.chatPageClosed();
      expect(await XiNotify.markUnread('chat-a', messageId: 'm2'), isTrue);
      expect(XiNotify.unread.value, 1);
    });

    testWidgets('红点挂在 Stack 下能正常显示（Positioned 层级）', (tester) async {
      await tester.runAsync(() async {
        await XiNotify.markUnread('chat-a', messageId: 'm1');
        await XiNotify.markUnread('chat-a', messageId: 'm2');
      });
      await tester.pumpWidget(MaterialApp(
        theme: xiTheme(true),
        home: Scaffold(
          body: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(Icons.chat_bubble_outline, size: 20),
              Positioned(
                right: -6,
                top: -3,
                child: ValueListenableBuilder<int>(
                  valueListenable: XiNotify.unread,
                  builder: (_, n, __) => UnreadBadge(count: n),
                ),
              ),
            ],
          ),
        ),
      ));
      expect(find.text('2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('顶部新消息横幅可手动收起', (tester) async {
    var closed = false;
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(
        body: Stack(children: [
          HomeMessageBanner(
            text: '汐：新消息来了',
            onTap: () {},
            onClose: () => closed = true,
          ),
        ]),
      ),
    ));
    await tester.tap(find.byIcon(Icons.close_rounded));
    expect(closed, isTrue);
  });

  testWidgets('钥匙横幅可收起成胶囊、点胶囊展开', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    await tester.pumpWidget(MaterialApp(
        theme: xiTheme(true),
        home: const Scaffold(
            body: SafeArea(
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: KeyReminderBanner())))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('还没填钥匙'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded));
    await tester.pump();
    expect(find.textContaining('钥匙还没连上 · 展开'), findsOneWidget);
    await tester.tap(find.textContaining('钥匙还没连上 · 展开'));
    await tester.pump();
    expect(find.textContaining('还没填钥匙'), findsOneWidget);
    KeyStatus.I.debugSet(KeyState.unknown);
    EngineStatus.I.debugSet(EngineConnection.checking);
  });
}
