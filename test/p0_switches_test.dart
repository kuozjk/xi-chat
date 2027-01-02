import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/xi_paths.dart';

/// P0 三项开关修复回归：
/// 1) 通知摘要/手机操控关了要同步原生停采集（原生侧闸门另行编译验证）；
/// 2) 欢迎页关新消息提醒要落盘且不请求系统通知权限；
/// 3) 密码本不再有「允许角色记密码」假开关。
void main() {
  final calls = <(String, Object?)>[];

  bool calledWith(String method, bool on) => calls
      .any((c) => c.$1 == method && c.$2 is Map && (c.$2 as Map)['on'] == on);

  setUpAll(() async {
    XiPaths.dirOverride = Directory.systemTemp.createTempSync('xicore_p0').path;
    CharacterStore.I.resetForTest([CharacterProfile.initial()], '');
    await LocalMemoryStore.load();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      calls.add((c.method, c.arguments));
      switch (c.method) {
        case 'verifyDevice':
          return true;
        case 'vaultList':
          return [
            {'id': 'a', 'site': '邮箱', 'username': 'demo@example.com'},
          ];
        case 'reminderList':
          return const [];
        case 'usageGranted':
        case 'notifAccessGranted':
        case 'isAccessibilityEnabled':
        case 'requestNotifyPermission':
        case 'setNotifyDigest':
        case 'setPhoneControl':
        case 'setPhoneBlocklist':
          return true;
        case 'usageToday':
          return const [];
        case 'notifRecent':
          return '[]';
        case 'consumeOpenChat':
          return false;
        default:
          return null;
      }
    });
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
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder switchInRow(String title) {
    final row =
        find.ancestor(of: find.text(title), matching: find.byType(Row)).first;
    return find.descendant(of: row, matching: find.byType(XiSwitch));
  }

  // 开关回调里有真文件 IO：真异步与假时钟交替推进才跑得完
  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('密码本没有允许角色记密码假开关', (tester) async {
    await pumpPage(tester, const PasswordVaultPage());
    expect(find.textContaining('记密码'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('邮箱'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-password-vault.png');
  });

  testWidgets('通知摘要/手机操控关了同步原生停采集', (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setLifeReminders(false);
      await AppPrefs.I.setUsageStats(false);
      await AppPrefs.I.setNotifyDigest(true);
      await AppPrefs.I.setPhoneControl(true);
    });
    calls.clear();
    await pumpPage(tester, const LifeAssistantPage());
    // 进页面就把开关状态同步给原生（开着也要对齐）
    expect(calledWith('setNotifyDigest', true), isTrue);
    expect(calledWith('setPhoneControl', true), isTrue);

    await tester.scrollUntilVisible(find.text('通知摘要'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-life-sense-on.png');

    calls.clear();
    await tester.tap(switchInRow('通知摘要'));
    await settleIo(tester);
    expect(AppPrefs.I.notifyDigest, isFalse);
    expect(calledWith('setNotifyDigest', false), isTrue,
        reason: '关通知摘要必须通知原生停采集');
    expect(calls.map((c) => c.$1), isNot(contains('notifRecent')),
        reason: '关了之后不再读通知记录');

    await tester.scrollUntilVisible(find.text('允许看屏幕和操作'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    calls.clear();
    await tester.tap(switchInRow('允许看屏幕和操作'));
    await settleIo(tester);
    expect(AppPrefs.I.phoneControl, isFalse);
    expect(calledWith('setPhoneControl', false), isTrue,
        reason: '关手机操控必须通知原生停无障碍采集');
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-life-phone-off.png');
  });

  testWidgets('欢迎页关新消息提醒真关：落盘且不请求权限', (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setNotifyNew(true);
    });
    calls.clear();
    await pumpPage(tester, const WelcomePage());
    await tester.tap(find.text('下一步：填钥匙'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('下一步：开始聊'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('新消息提醒'), findsOneWidget);
    await tester.ensureVisible(find.text('新消息提醒'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(XiSwitch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-welcome-notify-off.png');

    await tester.tap(find.text('开始聊'));
    await settleIo(tester);

    expect(AppPrefs.I.notifyNew, isFalse);
    final prefs =
        jsonDecode(File('${XiPaths.dir}/xi_prefs.json').readAsStringSync())
            as Map;
    expect(prefs['notifyNew'], isFalse, reason: '关了要落盘，重启也关');
    expect(prefs.containsKey('allowPasswords'), isFalse);
    expect(calls.map((c) => c.$1), isNot(contains('requestNotifyPermission')),
        reason: '欢迎页关了，进主页也不许再弹系统通知权限');

    // 卸掉主页，停掉其定时器
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 300));
  });
}
