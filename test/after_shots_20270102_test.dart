import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/pages/backup_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/permission/sensitive_apps_page.dart';
import 'package:xi_chat/life/sensitive_apps.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/xi_paths.dart';

/// 改后实际截图（2027-01-02 批1+批2）：真页面渲染存 goals/改后对照。
/// 只在 UPDATE_GOLDENS=1 时生成；种子数据为示例，不用真实钥匙。
/// golden 图在仓库外（goals/files/改后对照），CI 里没有该目录，
/// 故非本地出图时整组跳过，避免构建因缺图失败。
void main() {
  final skipShots = Platform.environment['UPDATE_GOLDENS'] != '1';
  setUpAll(() async {
    if (skipShots) return;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_after').path;
    final cid = CharacterStore.I.profile.id;
    await SessionCache.save(cid, [
      {
        'sessionId': 's1',
        'title': '晚自习后聊聊',
        'preview': '今天复习得怎么样？',
        'updatedAt': DateTime(2026, 12, 30, 20, 18).millisecondsSinceEpoch
      },
    ]);
    for (final family in ['NotoSansCJK', 'Noto Sans CJK SC']) {
      final loader = FontLoader(family);
      var has = false;
      for (final path in [
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
      ]) {
        final f = File(path);
        if (!await f.exists()) continue;
        has = true;
        loader.addFont(
            Future.value(ByteData.sublistView(await f.readAsBytes())));
      }
      if (has) await loader.load();
    }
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

  Future<void> shot(WidgetTester tester, String name, Widget page,
      {String? tapText}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = xiTheme(true);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      appBarTheme: base.appBarTheme.copyWith(
          titleTextStyle: base.appBarTheme.titleTextStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
          labelTextStyle: const WidgetStatePropertyAll(
              TextStyle(fontFamily: 'NotoSansCJK'))),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme, home: page));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
    }
    await tester.pump(const Duration(milliseconds: 300));
    if (tapText != null) {
      final f = find.text(tapText).last;
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 700));
      }
    }
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 2500)));
    await tester.pump(const Duration(milliseconds: 200));
    final ex = tester.takeException();
    if (ex != null) debugPrint('AFTER-EXCEPTION $name: $ex');
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../../files/改后对照/$name.png'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }

  testWidgets('消息', (t) => shot(t, '消息', const HomePage()), skip: skipShots);
  testWidgets('动态', (t) => shot(t, '动态', const HomePage(), tapText: '动态'),
      skip: skipShots);
  testWidgets('我的', (t) => shot(t, '我的', const HomePage(), tapText: '我的'),
      skip: skipShots);
  testWidgets('聊天', (t) => shot(t, '聊天', const ChatPage()), skip: skipShots);
  testWidgets('设置', (t) => shot(t, '设置', const SettingsPage()),
      skip: skipShots);
  testWidgets('备份与恢复', (t) => shot(t, '备份与恢复', const BackupPage()),
      skip: skipShots);
  testWidgets('权限', (t) => shot(t, '权限', const PermissionPage()),
      skip: skipShots);
  testWidgets(
      '敏感应用点选',
      (t) => shot(
          t,
          '敏感应用点选',
          SensitiveAppsPage(
            initial: '',
            loader: () async => const [
              InstalledAppInfo(name: '相册', packageName: 'com.example.photos'),
              InstalledAppInfo(name: '银行', packageName: 'com.example.bank'),
              InstalledAppInfo(name: '微信', packageName: 'com.tencent.mm'),
            ],
            saver: (_) async => true,
          )),
      skip: skipShots);
}
