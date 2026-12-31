import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/professional_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/xi_paths.dart';

/// 全应用入口规整：一个功能一个家，不在多处重复摆入口。
/// 模型/生图生视频归设置常用区；文件/插件/任务归专业模式；
/// 本机引擎归设置「引擎与后台」；人设/记忆归「我的」。
void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      if (c.method == 'getEngineStatus') return '已就绪';
      return null;
    });
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_entries').path;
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
        textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'));
  }

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: home));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('设置：生图生视频归常用，文件插件任务不在数据区重复',
      (tester) async {
    await pump(tester, const SettingsPage());
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('账号'), findsOneWidget);
    expect(find.text('生图生视频'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-entry-organized/settings.png');
    await tester.scrollUntilVisible(find.text('数据与工具'), 300);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('浏览器'), findsOneWidget);
    expect(find.text('导出备份'), findsOneWidget);
    expect(find.text('文件、插件与任务'), findsNothing);
    expect(find.text('插件与技能'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-entry-organized/settings-data.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('专业模式：文件插件任务在这里，本机引擎不重复', (tester) async {
    await pump(
        tester, const ProfessionalPage(initialLog: 'engine ready\nchat ok'));
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('插件与技能'), findsOneWidget);
    expect(find.text('定时任务'), findsOneWidget);
    expect(find.text('本机引擎'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-entry-organized/professional.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('我的：角色与记忆在这里，模型不重复', (tester) async {
    await pump(tester, const HomePage());
    await tester.tap(find.text('我的').last);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('全部角色'), findsOneWidget);
    expect(find.text('人设'), findsOneWidget);
    expect(find.text('记忆'), findsWidgets);
    expect(find.text('我们的日子'), findsOneWidget);
    expect(find.text('模型'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-entry-organized/mine.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
