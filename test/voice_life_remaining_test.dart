import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/life/sense_context.dart';
import 'package:xi_chat/life/sensitive_apps.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/notification_page.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

// 演示假数据：不含真实密码/通知
bool _deviceSecure = true;
bool _notifyPerm = false;
final _calls = <String>[];

void main() {
  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_voice_life').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      _calls.add(call.method);
      switch (call.method) {
        case 'deviceSecure':
          return _deviceSecure;
        case 'verifyDevice':
          return true;
        case 'vaultList':
          return [
            {'id': 'a', 'site': '邮箱', 'username': 'demo@example.com'},
          ];
        case 'vaultExport':
          return 'sealed-demo';
        case 'saveText':
          return true;
        case 'checkNotifyPermission':
          return _notifyPerm;
        case 'requestNotifyPermission':
          return _notifyPerm;
        case 'usageGranted':
          return true;
        case 'usageToday':
          return [
            {'app': '学习应用', 'minutes': 42},
            {'app': '视频应用', 'minutes': 15},
          ];
        case 'notifAccessGranted':
          return true;
        case 'notifRecent':
          return jsonEncode([
            {'app': '日历', 'title': '明天有课', 'text': '早上八点'},
          ]);
        case 'isAccessibilityEnabled':
          return false;
        case 'reminderList':
          return [];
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
    // 审批缓存演示记录（离线展示 + 详情）
    final cache = XiPaths.file('permission_cache.json');
    await cache.parent.create(recursive: true);
    await cache.writeAsString(jsonEncode({
      'current': 'workspace-write',
      'defaultPreset': 'workspace-write',
      'log': [
        {
          'toolName': '打开应用',
          'decision': 'allowed-once',
          'at': DateTime.now().millisecondsSinceEpoch,
          'auto': false,
          'reason': '',
          'displayReason': '想帮你打开学习应用看课表',
        }
      ],
    }));
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('sensitive defaults locked, custom stripped and validated', () {
    expect(
        customSensitiveApps(
            'com.android.settings,com.example.bank,COM.EXAMPLE.BANK, com.tencent.mm'),
        ['com.example.bank']);
    expect(isPackageName('com.example.bank'), isTrue);
    expect(isPackageName('微信'), isFalse);
    expect(isPackageName('bank'), isFalse);
  });

  test('sense context feeds character only when switches on', () async {
    await AppPrefs.I.setUsageStats(true);
    await AppPrefs.I.setNotifyDigest(true);
    SenseContext.invalidate();
    final text = await SenseContext.promptText(force: true);
    expect(text, contains('学习应用 42分钟'));
    expect(text, contains('明天有课'));
    await AppPrefs.I.setUsageStats(false);
    await AppPrefs.I.setNotifyDigest(false);
    expect(await SenseContext.promptText(), isEmpty);
  });

  testWidgets('voice-call renamed, mute toggle present', (tester) async {
    await pump(tester, const VoiceCallPage());
    expect(find.text('结束'), findsOneWidget);
    expect(find.text('挂断'), findsNothing);
    expect(find.textContaining('通话中'), findsNothing);
    await tester.tap(find.text('朗读开'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已静音'), findsOneWidget);
    expect(_calls, contains('stop'));
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-call-renamed.png');
  });

  testWidgets('voice page custom ASR switch always visible', (tester) async {
    await pump(tester, const VoicePage());
    await tester.scrollUntilVisible(find.text('自定义识别'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('自定义识别'), findsOneWidget);
    expect(find.textContaining('连上引擎后可配'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-asr-switch.png');
  });

  testWidgets('notification denied offers system settings', (tester) async {
    _notifyPerm = false;
    await pump(tester, const NotificationPage());
    expect(find.text('去开启'), findsOneWidget);
    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();
    expect(find.text('通知没允许'), findsOneWidget);
    expect(find.text('去系统设置'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-notify-denied.png');
    await tester.tap(find.text('去系统设置'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_calls, contains('openAppSettings'));
  });

  testWidgets('life page sense + phone screenshot truthful', (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setUsageStats(true);
      await AppPrefs.I.setNotifyDigest(true);
    });
    await pump(tester, const LifeAssistantPage());
    await tester.scrollUntilVisible(find.text('应用使用时长'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('会告诉角色'), findsWidgets);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-life-sense.png');
    await tester.scrollUntilVisible(find.text('敏感 App 名单'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('截图'), findsWidgets);
    expect(find.textContaining('只读屏幕文字，不截图'), findsNothing);
    await tester.tap(find.text('敏感 App 名单'));
    await tester.pumpAndSettle();
    expect(find.textContaining('默认就拦'), findsOneWidget);
    expect(find.text('系统设置'), findsOneWidget);
    expect(find.text('com.android.settings'), findsNothing,
        reason: '包名藏在高级里，默认只显应用名');
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-sensitive-list.png');
  });

  testWidgets('approval log opens detail with reason', (tester) async {
    await pump(tester, const PermissionPage());
    await tester.scrollUntilVisible(find.text('打开应用'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('打开应用'));
    await tester.pumpAndSettle();
    expect(find.text('审批详情'), findsOneWidget);
    expect(find.textContaining('想帮你打开学习应用看课表'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-approval-detail.png');
  });

  testWidgets('vault no lock screen: explained, add locked', (tester) async {
    _deviceSecure = false;
    await pump(tester, const PasswordVaultPage());
    expect(find.textContaining('还没设锁屏'), findsOneWidget);
    expect(find.text('去设锁屏'), findsOneWidget);
    expect(find.text('设好了，重试'), findsOneWidget);
    await tester.tap(find.text('新增'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('记一条密码'), findsNothing);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-vault-nolock.png');
    _deviceSecure = true;
  });

  testWidgets('vault export entry works after verify', (tester) async {
    _deviceSecure = true;
    _calls.clear();
    await pump(tester, const PasswordVaultPage());
    expect(find.text('共 1 条'), findsOneWidget);
    expect(find.text('加密导出'), findsOneWidget);
    expect(find.text('导入'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-vault-export.png');
    await tester.tap(find.text('加密导出'));
    await tester.pumpAndSettle();
    expect(find.text('给导出文件设个口令'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), 'demo-pass-123');
    await tester.enterText(find.byType(TextField).at(2), 'demo-pass-123');
    await tester.tap(find.text('好'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(_calls, contains('vaultExport'));
    expect(_calls, contains('saveText'));
    // 让口令弹窗的延迟释放和提示条计时走完
    await tester.pump(const Duration(seconds: 5));
  });
}
