import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/accessibility_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/blind_read.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-blind-mode。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-blind-mode/$name.png'));
}

void main() {
  final calls = <MethodCall>[];
  var ttsOk = true;

  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_blind').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      calls.add(call);
      if (call.method == 'ttsSpeak') return ttsOk;
      return null;
    });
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

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await AppPrefs.I.setLanguage('zh_CN');
      await AppPrefs.I.setBlindMode(false);
      await AppPrefs.I.setSimpleMode(false);
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const AccessibilityPage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('打开盲人模式当场读确认并显示已打开状态', (tester) async {
    calls.clear();
    ttsOk = true;
    await pump(tester);
    expect(find.text('试听一下'), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byType(XiSwitch).first);
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.blindMode, isTrue);
    final speak = calls.where((c) => c.method == 'ttsSpeak').toList();
    expect(speak, hasLength(1));
    expect((speak.single.arguments as Map)['text'],
        contains('盲人模式已打开'));
    expect(find.textContaining('已打开：每页底部'), findsOneWidget);
    expect(find.text('试听一下'), findsOneWidget);
    await _shot(tester, 'blind-mode-on');
    // 试听再读一次
    await tester.runAsync(() async {
      await tester.tap(find.text('试听一下'));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls.where((c) => c.method == 'ttsSpeak'), hasLength(2));
    // 关掉停朗读
    await tester.runAsync(() async {
      await tester.tap(find.byType(XiSwitch).first);
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.blindMode, isFalse);
    expect(calls.any((c) => c.method == 'ttsStop'), isTrue);
    expect(find.text('试听一下'), findsNothing);
  });

  testWidgets('手机朗读失败时如实提示，不假装已读', (tester) async {
    calls.clear();
    ttsOk = false;
    await pump(tester);
    await tester.runAsync(() async {
      await tester.tap(find.byType(XiSwitch).first);
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.blindMode, isTrue);
    expect(find.textContaining('手机朗读没成'), findsOneWidget);
    await tester.runAsync(() => AppPrefs.I.setBlindMode(false));
  });

  testWidgets('每页底部大按钮朗读当前页，再点停', (tester) async {
    calls.clear();
    ttsOk = true;
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await AppPrefs.I.setLanguage('zh_CN');
      await AppPrefs.I.setBlindMode(true);
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          builder: (context, child) => BlindReadOverlay(child: child!),
          home: const AccessibilityPage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('朗读这一页'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('朗读这一页'));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    final speak = calls.where((c) => c.method == 'ttsSpeak').toList();
    expect(speak, isNotEmpty);
    final text = (speak.last.arguments as Map)['text'] as String;
    expect(text, contains('无障碍'));
    expect(text, contains('盲人模式'));
    // 同一句不读两遍
    expect('盲人模式'.allMatches(text).length, lessThanOrEqualTo(2));
    await _shot(tester, 'blind-mode-big-button');
    await tester.runAsync(() => AppPrefs.I.setBlindMode(false));
  });

  testWidgets('朗读收集：图标按钮/输入框/开关/滑杆/语义标签，隐藏页不读',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
        theme: theme(),
        home: Scaffold(
            body: KeyedSubtree(
                key: key,
                child: Column(children: [
                  const Text('页面标题'),
                  IconButton(
                      tooltip: '刷新',
                      onPressed: () {},
                      icon: const Icon(Icons.refresh)),
                  TextField(
                      controller: TextEditingController(text: '秘密'),
                      obscureText: true,
                      decoration: const InputDecoration(labelText: '钥匙')),
                  Switch(value: true, onChanged: (_) {}),
                  Slider(value: 0.5, onChanged: (_) {}),
                  Semantics(label: '头像图片', child: const SizedBox()),
                  const Offstage(offstage: true, child: Text('旧页面文字')),
                  const Visibility(visible: false, child: Text('隐藏面板')),
                ])))));
    final text = collectBlindPageText(key.currentContext);
    expect(text, contains('页面标题'));
    expect(text, contains('刷新'));
    expect(text, contains('输入框：钥匙，内容已隐藏'));
    expect(text, isNot(contains('秘密')));
    expect(text, contains('开关开着'));
    expect(text, contains('滑杆 50%'));
    expect(text, contains('头像图片'));
    expect(text, isNot(contains('旧页面文字')));
    expect(text, isNot(contains('隐藏面板')));
  });
}
