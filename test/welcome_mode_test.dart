import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/blind_read.dart';
import 'package:xi_chat/xi_paths.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-welcome-mode/$name.png'));
}

void main() {
  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_welcome_mode').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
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
    final candidates = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in candidates) {
      final f = File(path);
      if (!await f.exists()) continue;
      final icons = FontLoader('MaterialIcons');
      icons.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await icons.load();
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
      await AppPrefs.I.setSimpleMode(false);
      await AppPrefs.I.setProfessionalMode(false);
      await AppPrefs.I.setBlindMode(false);
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          builder: (context, child) => BlindReadOverlay(child: child!),
          home: const WelcomePage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('首次引导三步：选角色页可选模式并立即生效', (tester) async {
    await pump(tester);
    expect(find.text('第 1 步 · 选角色'), findsOneWidget);
    expect(find.textContaining('三步就能聊'), findsOneWidget);
    expect(find.text('标准模式'), findsOneWidget);
    expect(find.text('简单大字'), findsOneWidget);
    expect(find.text('专业模式'), findsOneWidget);
    expect(find.text('盲人模式'), findsOneWidget);
    await _shot(tester, 'welcome-mode');

    await tester.runAsync(() async {
      await tester.tap(find.text('简单大字'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.simpleMode, isTrue);
    expect(AppPrefs.I.professionalMode, isFalse);
    expect(AppPrefs.I.blindMode, isFalse);

    await tester.runAsync(() async {
      await tester.tap(find.text('专业模式'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.professionalMode, isTrue);
    expect(AppPrefs.I.simpleMode, isFalse);
    expect(AppPrefs.I.blindMode, isFalse);

    await tester.runAsync(() async {
      await tester.tap(find.text('盲人模式'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.blindMode, isTrue);
    expect(AppPrefs.I.simpleMode, isTrue);
    expect(AppPrefs.I.professionalMode, isFalse);
    expect(find.text('朗读这一页'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('下一步：填钥匙'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('第 2 步 · 填钥匙'), findsOneWidget);
    expect(find.textContaining('去拿钥匙'), findsOneWidget);
    await tester.runAsync(() async {
      await AppPrefs.I.setBlindMode(false);
      await AppPrefs.I.setSimpleMode(false);
    });
  });
}
