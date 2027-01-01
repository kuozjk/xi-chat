import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/pages/appearance_page.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/pages/files_page.dart';
import 'package:xi_chat/pages/plugins_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';
import 'golden_helper.dart';

const _out = 'goldens/sys-';

void main() {
  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_sys').path;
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
    if (root != null) {
      final f = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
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

  Future<void> shot(WidgetTester tester, Widget page, String name) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(theme: theme(), home: page));
      await Future<void>.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await expectGoldenFile(find.byWidget(page), '$_out$name.png');
  }

  test('更新比版本：同版/旧版不算新版', () {
    // 传显式当前版本，避免升版本时这条用例跟着失效
    expect(isNewerVersion('v0.5.0', '0.5.0+208'), isFalse);
    expect(isNewerVersion('v0.4.9', '0.5.0+208'), isFalse);
    expect(isNewerVersion('v0.5.1', '0.5.0+208'), isTrue);
    expect(isNewerVersion('0.5.0+209', '0.5.0+208'), isTrue);
    expect(isNewerVersion('0.6.0+1', '0.5.0+208'), isTrue);
    expect(isNewerVersion(''), isFalse);
    expect(isNewerVersion('乱写的'), isFalse);
  });

  testWidgets('sys 引擎：真状态时间 + 运行环境包入口', (tester) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'),
        (call) async =>
            call.method == 'getEngineStatus' ? '已就绪\n$ts' : true);
    await shot(tester, const EnginePage(), 'engine');
    expect(find.text('运行环境包'), findsOneWidget);
    expect(find.textContaining('状态更新于'), findsOneWidget);
    expect(find.textContaining('刚刚更新'), findsNothing);
  });

  testWidgets('sys 文件：离线本机记录', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async => null);
    await shot(tester, const FilesPage(), 'files');
    expect(find.text('文件'), findsWidgets);
  });

  testWidgets('sys 插件与技能：离线本机记录', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async => null);
    await shot(tester, const PluginsPage(), 'plugins');
    expect(find.text('插件与技能'), findsOneWidget);
  });

  testWidgets('sys 设置：后台保活真状态', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async {
      if (call.method == 'getBatteryStatus') return false;
      if (call.method == 'getEngineStatus') return '已就绪';
      return null;
    });
    await shot(tester, const SettingsPage(), 'settings');
    await tester.scrollUntilVisible(find.text('后台保活设置'), 200);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('还没放行'), findsOneWidget);
    expect(find.text('未放行'), findsOneWidget);
  });

  testWidgets('sys 关于', (tester) async {
    await shot(tester, const AboutPage(), 'about');
    expect(find.text('检查更新'), findsOneWidget);
  });

  testWidgets('sys 外观 English 标注', (tester) async {
    await tester.runAsync(() => AppPrefs.I.setLanguage('en'));
    addTearDown(() async {
      await tester.runAsync(() => AppPrefs.I.setLanguage('zh_CN'));
    });
    await shot(tester, const AppearancePage(), 'appearance-en');
    expect(find.textContaining('still being completed'), findsOneWidget);
  });
}
