import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/theme_controller.dart';
import 'package:xi_chat/pages/appearance_page.dart';
import 'package:xi_chat/pages/accessibility_page.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_appearance').path;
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
    );
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> resetPrefs(WidgetTester tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setLanguage('zh_CN');
      await AppPrefs.I.setTextScale(1.0);
      await AppPrefs.I.setReduceMotion(false);
      await AppPrefs.I.setSimpleMode(false);
      await AppPrefs.I.setBlindMode(false);
      await ThemeController.I.set(ThemeMode.dark);
    });
  }

  testWidgets('appearance preview + capsule rows, no duplicates',
      (tester) async {
    await resetPrefs(tester);
    await pump(tester, const AppearancePage());
    // 预览 + 四组各一份
    expect(find.text('预览'), findsOneWidget);
    expect(find.text('这样看起来舒服吗？'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('对话字号'), findsOneWidget);
    expect(find.text('减少动画'), findsOneWidget);
    // 旧六行同图标列表没了：每项只出现一次
    expect(find.text('简体中文'), findsOneWidget);
    expect(find.text('深色科技'), findsNWidgets(2)); // 预览标签 + 胶囊
    // 点特大：字号生效，预览标签跟着变
    await tester.tap(find.text('特大'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.textScale, 1.3);
    expect(find.text('字号 · 特大'), findsOneWidget);
    await tester.runAsync(() => AppPrefs.I.setTextScale(1.0));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/appearance.png'));
  });

  testWidgets('language pick applies without snackbar', (tester) async {
    await resetPrefs(tester);
    await pump(tester, const AppearancePage());
    await tester.tap(find.text('English'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.language, 'en');
    expect(find.text('语言改好了'), findsNothing);
    await tester.runAsync(() => AppPrefs.I.setLanguage('zh_CN'));
  });

  testWidgets('simple mode hint shows under font size', (tester) async {
    await resetPrefs(tester);
    await tester.runAsync(() => AppPrefs.I.setSimpleMode(true));
    await pump(tester, const AppearancePage());
    expect(find.textContaining('简单模式开着'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/appearance-simple.png'));
    await tester.runAsync(() => AppPrefs.I.setSimpleMode(false));
  });

  testWidgets('accessibility one card two switches', (tester) async {
    await resetPrefs(tester);
    await pump(tester, const AccessibilityPage());
    expect(find.text('盲人模式'), findsOneWidget);
    expect(find.text('简单模式'), findsOneWidget);
    // 旧的分组标题和两段长说明已删
    expect(find.text('读屏'), findsNothing);
    expect(find.text('看得清'), findsNothing);
    expect(find.textContaining('关掉就和平时一样'), findsNothing);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/accessibility.png'));
  });
}
