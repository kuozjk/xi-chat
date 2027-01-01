import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/key_banner.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-key-reminder/$name.png'));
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

  testWidgets('引擎已连上没钥匙：常驻提醒写明差钥匙，填好自动消失', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    await tester.pumpWidget(MaterialApp(
        theme: theme(),
        home: const Scaffold(
            body: SafeArea(
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: KeyReminderBanner())))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('引擎已连上，但还没填钥匙'), findsOneWidget);
    expect(find.text('去填钥匙'), findsOneWidget);
    await _shot(tester, 'key-reminder-banner');
    KeyStatus.I.debugSet(KeyState.ok);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('还没填钥匙'), findsNothing);
  });

  testWidgets('主动找你：引擎已连没钥匙时写明差钥匙，不说引擎未连', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    await tester.pumpWidget(
        MaterialApp(theme: theme(), home: const ChatSettingsPage()));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('还没填钥匙'), findsWidgets);
    expect(find.textContaining('还没连上引擎'), findsNothing);
    await _shot(tester, 'chat-settings-key-missing');
    KeyStatus.I.debugSet(KeyState.unknown);
    EngineStatus.I.debugSet(EngineConnection.checking);
  });

  group('待同步钥匙自动同步', () {
    var pending = true;
    var syncCalls = 0;
    var syncOk = true;

    setUp(() {
      pending = true;
      syncCalls = 0;
      syncOk = true;
      KeyStatus.I.debugReset();
      EngineStatus.I.reset();
      KeyStatus.I.debugLoader = () async => (
            ModelConfig(
                providerId: 'deepseek',
                baseUrl: 'https://api.deepseek.com',
                model: 'deepseek-flash',
                apiKey: 'sk-test'),
            pending
          );
      KeyStatus.I.debugSyncer = () async {
        syncCalls++;
        if (syncOk) pending = false;
        return syncOk ? (true, '保存好了，也同步到引擎了') : (false, '同步引擎没成：引擎忙');
      };
    });
    tearDown(() {
      KeyStatus.I.debugReset();
      EngineStatus.I.reset();
    });

    test('引擎离线先待同步，连上一刻自动同步变已配置', () async {
      EngineStatus.I.debugSet(EngineConnection.offline);
      await KeyStatus.I.refresh();
      expect(KeyStatus.I.state, KeyState.pendingSync);
      expect(syncCalls, 0);
      expect(KeyStatus.I.reminderText, contains('引擎连上会自动同步'));

      // 没人再手动 refresh：靠 KeyStatus 自己听引擎连接触发。
      EngineStatus.I.debugSet(EngineConnection.connected);
      await KeyStatus.I.refresh(); // 并入正在跑的那份同步
      expect(syncCalls, 1);
      expect(KeyStatus.I.state, KeyState.ok);
      expect(KeyStatus.I.needsReminder, isFalse);
      expect(KeyStatus.I.reminderText, isEmpty);
    });

    test('同步失败说清原因可重试，重试成功清掉错误', () async {
      syncOk = false;
      EngineStatus.I.debugSet(EngineConnection.connected);
      await KeyStatus.I.refresh();
      expect(KeyStatus.I.state, KeyState.pendingSync);
      expect(KeyStatus.I.syncError, contains('引擎忙'));
      expect(KeyStatus.I.reminderText, contains('重试同步'));

      syncOk = true;
      await KeyStatus.I.refresh();
      expect(KeyStatus.I.state, KeyState.ok);
      expect(KeyStatus.I.syncError, isEmpty);
    });

    testWidgets('横幅同步失败显示重试同步，点完成功横幅消失', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      syncOk = false;
      EngineStatus.I.debugSet(EngineConnection.connected);
      await tester.pumpWidget(MaterialApp(
          theme: theme(),
          home: const Scaffold(
              body: SafeArea(
                  child: Padding(
                      padding: EdgeInsets.all(16),
                      child: KeyReminderBanner())))));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('钥匙同步没成'), findsOneWidget);
      expect(find.text('重试同步'), findsOneWidget);

      syncOk = true;
      await tester.tap(find.text('重试同步'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(KeyStatus.I.state, KeyState.ok);
      expect(find.textContaining('钥匙同步没成'), findsNothing);
      expect(find.text('重试同步'), findsNothing);
    });
  });
}
