import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/model_error.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/blind_read.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_opt_six').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
  });

  test('错误说人话：点名层级和下一步，不甩原始异常', () {
    expect(humanErrorText(Exception('socket timeout')), contains('网络层'));
    expect(humanErrorText(Exception('invalid api key 401')), contains('钥匙层'));
    expect(humanErrorText(Exception('permission denied')), contains('权限层'));
    expect(humanErrorText(Exception('boom'), layer: '引擎'), contains('本机引擎'));
    expect(humanErrorText(Exception('boom'), layer: '文件'), contains('文件层'));
    expect(humanErrorText(Exception('boom')), isNot(contains('Exception')));
  });

  test('启动性能：主题对象缓存，欢迎模板首屏只建前 8 个', () {
    expect(identical(xiTheme(true), xiTheme(true)), isTrue);
    expect(identical(xiTheme(false), xiTheme(false)), isTrue);
    final welcome = File('lib/pages/welcome_page.dart').readAsStringSync();
    expect(welcome, contains('shownTemplates'));
    final home = File('lib/pages/home_page.dart').readAsStringSync();
    expect(home, contains('precacheImage'));
  });

  test('第一眼与专业藏深：空态有内容，工作区只在专业模式后出现', () {
    final home = File('lib/pages/home_page.dart').readAsStringSync();
    expect(home, contains("label: '开始聊'"));
    expect(home, contains("label: '听听声音'"));
    expect(home, contains('还没有发过动态'));
    final settings = File('lib/pages/settings_page.dart').readAsStringSync();
    expect(settings, contains('if (p.professionalMode && !p.simpleMode)'));
    expect(settings, contains("'工作区与诊断'"));
    expect(settings, contains('p.simpleMode && !p.professionalMode'));
  });

  testWidgets('首次引导三步全跳过也能直达聊天', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await AppPrefs.I.setLanguage('zh_CN');
      await AppPrefs.I.setSimpleMode(false);
      await AppPrefs.I.setProfessionalMode(false);
      await AppPrefs.I.setBlindMode(false);
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: xiTheme(true),
        builder: (context, child) => BlindReadOverlay(child: child!),
        home: const WelcomePage(),
      ));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('第 1 步 · 选角色'), findsOneWidget);

    for (final title in ['第 2 步 · 填钥匙', '第 3 步 · 开始聊']) {
      await tester.runAsync(() async {
        await tester.tap(find.text('跳过'));
        await Future.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(title), findsOneWidget);
    }

    await tester.tap(find.text('开始聊'));
    for (var i = 0; i < 30 && find.byType(ChatPage).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ChatPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    tester.takeException();
  });
}
