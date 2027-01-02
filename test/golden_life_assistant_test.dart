import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  final calls = <String>[];

  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_life').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      calls.add(c.method);
      switch (c.method) {
        case 'reminderList':
          return [
            {'id': 'sleep', 'title': '早点睡', 'hour': 22, 'minute': 30, 'repeat': true},
            {'id': 'water', 'title': '喝水', 'hour': 9, 'minute': 0, 'repeat': true},
            {'id': 'water', 'title': '喝水重复', 'hour': 9, 'minute': 0, 'repeat': true},
          ];
        case 'usageGranted':
          return true;
        case 'usageToday':
          return [
            {'app': '微信', 'minutes': 42},
            {'app': '微信', 'minutes': 40},
            {'app': '哔哩哔哩', 'minutes': 18},
          ];
        case 'notifAccessGranted':
          return true;
        case 'notifRecent':
          return jsonEncode([
            {'app': '微信', 'title': '新消息', 'text': '在吗'},
            {'app': '微信', 'title': '新消息', 'text': '在吗'},
          ]);
        case 'installedApps':
          return [
            {'name': '微信', 'package': 'com.tencent.mm', 'icon': null},
            {'name': '示例银行', 'package': 'com.example.bank', 'icon': null},
            {'name': '示例游戏', 'package': 'com.example.game', 'icon': null},
          ];
        case 'isAccessibilityEnabled':
          return false;
        default:
          return null;
      }
    });
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      final f = File(
          '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (await f.exists()) {
        final i = FontLoader('MaterialIcons');
        i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
        await i.load();
      }
    }
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const LifeAssistantPage()));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('life assistant sections independent, deduped', (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setLifeReminders(true);
      await AppPrefs.I.setUsageStats(true);
      await AppPrefs.I.setNotifyDigest(true);
      await AppPrefs.I.setPhoneControl(false);
    });
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('开了 3 项关心'), findsOneWidget);
    expect(find.text('共 2 个提醒'), findsOneWidget);
    expect(find.text('喝水重复'), findsNothing);
    expect(find.text('主动关心'), findsOneWidget);
    // 主动状态拉不到：不假装关着，给重试
    expect(find.textContaining('主动状态没拉到'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/life-assistant.png');

    // 加提醒子页：空标题先校验不关弹窗
    await tester.tap(find.text('加一个提醒'));
    await tester.pumpAndSettle();
    expect(find.text('加一个生活提醒'), findsOneWidget);
    await tester.tap(find.text('加上'));
    await tester.pumpAndSettle();
    expect(find.text('先写提醒什么'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/life-add-reminder.png');
    await tester.tap(find.text('算了'));
    await tester.pumpAndSettle();

    // 滚到底：感知去重、手机操控独立存在，敏感名单子页能开
    await tester.scrollUntilVisible(find.text('敏感 App 名单'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('42 分钟'), findsOneWidget);
    expect(find.text('40 分钟'), findsNothing);
    expect(find.text('手机操控'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/life-assistant-bottom.png');
    await tester.tap(find.text('敏感 App 名单'));
    await tester.pumpAndSettle();
    expect(find.text('敏感 App 名单'), findsWidgets);
    expect(find.textContaining('默认就拦'), findsOneWidget);
    expect(find.text('示例银行'), findsOneWidget);
    expect(find.text('com.example.bank'), findsNothing,
        reason: '包名藏在高级里，默认只显应用名');
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/life-blocklist.png');
  });

  testWidgets('phone section not hidden by reminder switch', (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setLifeReminders(false);
      await AppPrefs.I.setUsageStats(false);
      await AppPrefs.I.setNotifyDigest(false);
    });
    await pump(tester);
    expect(find.text('都关着，不打扰你'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('手机操控'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('允许看屏幕和操作'), findsOneWidget);
    expect(calls, contains('reminderList'));
  });
}
