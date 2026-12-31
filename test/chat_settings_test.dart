import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/theme/tokens.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-chat-settings/$name.png'));
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  ThemeData theme() => xiTheme(true).copyWith(
      textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK'));

  testWidgets('聊天设置页全面且主动找你点得了有反馈', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        MaterialApp(theme: theme(), home: const ChatSettingsPage()));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('聊天设置'), findsOneWidget);
    expect(find.text('主动找你'), findsWidgets);
    expect(find.text('关心我的日常'), findsOneWidget);
    expect(find.text('我发语音条'), findsOneWidget);
    expect(find.text('拍一拍'), findsOneWidget);
    await _shot(tester, 'chat-settings');
    // 离线未知状态点一下必须有反馈，不装没反应
    await tester.tap(find.text('主动找你').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('重试'), findsWidgets);
    await tester.pump(const Duration(seconds: 5));
    // 滚到底看回复/提醒；权限记忆不在聊天设置
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('回复语音条'), findsOneWidget);
    expect(find.text('提醒与勿扰'), findsWidgets);
    // 规整：权限归权限、记忆归角色，聊天设置不重复放
    expect(find.text('干活权限'), findsNothing);
    expect(find.text('记忆'), findsNothing);
    await _shot(tester, 'chat-settings-bottom');
  });

  testWidgets('引擎页重启按钮变小', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'),
        (call) async => call.method == 'getEngineStatus' ? '已就绪' : true);
    await tester
        .pumpWidget(MaterialApp(theme: theme(), home: const EnginePage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('重启引擎'), findsOneWidget);
    expect(find.text('重启'), findsOneWidget);
    await _shot(tester, 'engine-restart-small');
  });
}
