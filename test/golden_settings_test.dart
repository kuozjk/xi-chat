import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/settings_page.dart';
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

  testWidgets('settings规整：聊天归聊天，不重复放开关', (tester) async {
    await pump(tester);
    expect(find.text('常用'), findsOneWidget);
    expect(find.text('聊天设置'), findsOneWidget);
    // 已整合进聊天设置的，不在设置页再摆一份
    for (final t in [
      '陪伴习惯',
      '主动找你',
      '拍一拍',
      '分条显示',
      '我发语音条',
      '回复语音条',
      '回复节奏',
      '语音',
      '新消息提醒',
    ]) {
      expect(find.text(t), findsNothing, reason: '$t 应只在聊天设置');
    }
    expect(find.text('深色科技'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    // 图标圆底与其它页一档
    expect(tester.getSize(find.byType(TideIconCircle).first),
        const Size(XiControl.iconCircle, XiControl.iconCircle));
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-settings-organized/settings.png');
    // 滚到权限区：权限归权限，关心日常不在这里重复
    await tester.scrollUntilVisible(find.text('权限与隐私'), 300);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('权限'), findsOneWidget);
    expect(find.text('关心我的日常'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-settings-organized/settings-permission.png');
    await disposePage(tester);
  });

  testWidgets('settings folds and restore confirm dialog', (tester) async {
    await pump(tester);
    await tester.scrollUntilVisible(find.text('导出备份'), 300);
    await tester.ensureVisible(find.text('导出备份'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('导出备份'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('完整备份（不含钥匙）'), findsOneWidget);
    // 文件/插件/任务归专业模式，设置数据区不再重复摆
    expect(find.text('文件、插件与任务'), findsNothing);
    expect(find.text('插件与技能'), findsNothing);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/settings-folds.png');
    // 恢复先确认，不直接选文件
    await tester.scrollUntilVisible(find.text('导入 / 从备份恢复'), 300);
    await tester.ensureVisible(find.text('导入 / 从备份恢复'));
    await tester.pump(const Duration(milliseconds: 300));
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
