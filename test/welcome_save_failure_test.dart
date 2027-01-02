import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/blind_read.dart';
import 'package:xi_chat/xi_paths.dart';

/// 欢迎保存失败回归：以前 setter/writeVerified 的 false 没人看，
/// 模式没存上也播报「已选好」、草稿没存上也不说。
void main() {
  late Directory dir;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('xicore_welcome_fail');
    XiPaths.dirOverride = dir.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
      await AppPrefs.I.setUsageModes(
          simple: false, professional: false, blind: false);
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          builder: (context, child) => BlindReadOverlay(child: child!),
          home: const WelcomePage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('选模式没存上：明说+可重试，选中态退回，不假报已选好',
      (tester) async {
    await pump(tester);
    expect(find.text('第 1 步 · 选角色'), findsOneWidget);

    // 占住临时文件路径，偏好写盘必失败。
    Directory('${dir.path}/xi_prefs.json.tmp').createSync();
    addTearDown(() {
      final d = Directory('${dir.path}/xi_prefs.json.tmp');
      if (d.existsSync()) d.deleteSync();
    });

    await tester.runAsync(() async {
      await tester.tap(find.text('简单大字'));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.simpleMode, isFalse, reason: '没落盘不能留在内存里');
    expect(find.text('用法模式没存上，还是原来的'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    // 修好写盘后点重试，真存上才算选好。
    Directory('${dir.path}/xi_prefs.json.tmp').deleteSync();
    await tester.pump(const Duration(milliseconds: 600)); // 等提示条滑到位再点
    await tester.runAsync(() async {
      await tester.tap(find.byType(SnackBarAction));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.simpleMode, isTrue);
    expect(AppPrefs.I.professionalMode, isFalse);
    expect(AppPrefs.I.blindMode, isFalse);
  });

  testWidgets('草稿没存上：明说退出可能要重选，带重试', (tester) async {
    await pump(tester);
    // 占住草稿临时文件，草稿写盘必失败（writeVerifiedSync 回 false）。
    Directory('${dir.path}/xi_welcome_draft.json.tmp').createSync();
    addTearDown(() {
      final d = Directory('${dir.path}/xi_welcome_draft.json.tmp');
      if (d.existsSync()) d.deleteSync();
    });

    await tester.runAsync(() async {
      await tester.tap(find.text('下一步：填钥匙'));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('刚才的选择没存上，退出去可能要重选'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
