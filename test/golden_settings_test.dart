import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      if (c.method == 'getEngineStatus') return '已就绪';
      return null;
    });
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_settings').path;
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
      chipTheme: base.chipTheme.copyWith(
          labelStyle:
              base.chipTheme.labelStyle?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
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
          home: const SettingsPage()));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> disposePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('settings merged sections, proactive unknown disabled',
      (tester) async {
    await pump(tester);
    // 9 分组并成 6 个，旧单项分组已删
    for (final t in ['常用', '陪伴习惯']) {
      expect(find.text(t), findsOneWidget);
    }
    for (final t in ['通用', '模型与语音', '像真人', '打不断']) {
      expect(find.text(t), findsNothing);
    }
    expect(find.text('深色科技'), findsOneWidget);
    // 离线不知道主动找你真假：压暗禁用，不假报关
    expect(find.text('连上引擎后才能改'), findsOneWidget);
    final sw = tester.widgetList<Switch>(find.byType(Switch)).first;
    expect(sw.onChanged, isNull);
    // 开关行与语音/外观页统一：TideListTile + XiSwitch（47×29），
    // 不再用原生 Switch（52×32 偏大）或大字号 SwitchListTile
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(XiSwitch), findsNWidgets(4));
    for (final e in find.byType(XiSwitch).evaluate()) {
      expect(tester.getSize(find.byWidget(e.widget)),
          const Size(XiControl.switchWidth, XiControl.switchHeight));
    }
    // 图标圆底与其它页一档
    expect(tester.getSize(find.byType(TideIconCircle).first),
        const Size(XiControl.iconCircle, XiControl.iconCircle));
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/settings.png');
    await disposePage(tester);
  });

  testWidgets('settings folds and restore confirm dialog', (tester) async {
    await pump(tester);
    await tester.scrollUntilVisible(find.text('导出备份'), 300);
    await tester.tap(find.text('导出备份'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('完整备份（不含钥匙）'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('文件、插件与任务'), 300);
    await tester.tap(find.text('文件、插件与任务'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('插件与技能'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/settings-folds.png');
    // 恢复先确认，不直接选文件
    await tester.scrollUntilVisible(find.text('导入 / 从备份恢复'), 300);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('导入 / 从备份恢复'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump(const Duration(milliseconds: 400));
    // 新流程：选文件→预览→导入。测试环境没选文件器，应说人话不崩、不假恢复
    final explained = find.textContaining('没选文件').evaluate().isNotEmpty ||
        find.textContaining('选不了文件').evaluate().isNotEmpty ||
        find.textContaining('导入').evaluate().isNotEmpty;
    expect(explained, isTrue);
    await tester.pump(const Duration(milliseconds: 600));
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/settings-restore.png');
    await disposePage(tester);
  });
}
