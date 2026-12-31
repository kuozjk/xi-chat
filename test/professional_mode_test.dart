import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/professional_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

import 'golden_helper.dart';

void main() {
  setUpAll(() async {
    XiPaths.dirOverride = Directory.systemTemp.createTempSync().path;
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

  test('诊断脱敏不露钥匙令牌密码', () {
    const raw =
        'api_key=sk-1234567890abcdef token: abcdefghijklmnop password=hunter2 '
        'Bearer abcdefghijklmnop 0123456789abcdef0123456789abcdef';
    final safe = redactDiagnosticText(raw);
    expect(safe, isNot(contains('1234567890abcdef')));
    expect(safe, isNot(contains('hunter2')));
    expect(safe, contains('[已隐藏]'));
  });

  testWidgets('专业模式页工作区与日志诊断', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => AppPrefs.I.setProfessionalMode(true));
    await tester.pumpWidget(MaterialApp(
      theme: theme(),
      home: const ProfessionalPage(
          initialLog: 'engine ready\napi_key=sk-1234567890abcdef\nchat ok'),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('专业模式'), findsOneWidget);
    expect(find.text('工作区'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('插件与技能'), findsOneWidget);
    expect(find.text('日志与诊断'), findsOneWidget);
    expect(find.textContaining('sk-1234'), findsNothing);
    expect(find.textContaining('[已隐藏]'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('复制诊断'), findsOneWidget);
    expect(find.text('导出诊断'), findsOneWidget);
    await expectGoldenFile(
        find.byType(ProfessionalPage), 'goldens/professional-mode.png');
  });

  testWidgets('简单模式下专业模式开着仍能看见并关掉', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async => true);
    await tester.runAsync(() => AppPrefs.I.setSimpleMode(true));
    await tester.runAsync(() => AppPrefs.I.setProfessionalMode(true));
    await tester
        .pumpWidget(MaterialApp(theme: theme(), home: const SettingsPage()));
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 6 && find.text('关于 XiCore').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 200));
    }
    // 专业模式还开着：开关必须露出来能关掉；工作区入口简单模式下不露
    expect(find.text('专业模式'), findsWidgets);
    expect(find.textContaining('专业模式还开着'), findsOneWidget);
    expect(find.text('工作区与诊断'), findsNothing);
    await tester.runAsync(() => AppPrefs.I.setSimpleMode(false));
    await tester.runAsync(() => AppPrefs.I.setProfessionalMode(false));
  });
}
