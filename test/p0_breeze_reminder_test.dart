// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

/// P0 两项：Breeze 无服务不假报可用；生活提醒总开关/免打扰真同步到原生闹钟。
void main() {
  final gateCalls = <Map<String, dynamic>>[];

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_p0').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      switch (c.method) {
        case 'reminderGate':
          gateCalls.add(Map<String, dynamic>.from(c.arguments as Map));
          return true;
        case 'reminderList':
          return [
            {'id': 'water', 'title': '喝水', 'hour': 9, 'minute': 0, 'repeat': true},
            {'id': 'med', 'title': '吃药', 'hour': 21, 'minute': 30, 'repeat': false},
          ];
        case 'getOwnPin':
          return '1234';
        case 'isAccessibilityEnabled':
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
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('fresh install defaults to system voice, not unavailable breeze', () {
    // 本文件第一个测试，AppPrefs 还没 load/改过 = 新鲜安装状态
    expect(AppPrefs.I.ttsMode, 'system');
    expect(AppPrefs.I.systemTts, isTrue);
    expect(AppPrefs.I.lifeReminders, isFalse);
  });

  test('master switch and DND really sync to native alarm gate', () async {
    gateCalls.clear();
    await AppPrefs.I.setLifeReminders(true);
    expect(gateCalls.last['masterOn'], isTrue);
    await AppPrefs.I.setLifeReminders(false);
    expect(gateCalls.last['masterOn'], isFalse,
        reason: '关总开关必须通知原生取消闹钟，不能只存偏好');
    await AppPrefs.I.setDndOn(true);
    await AppPrefs.I.setDndStart(22);
    await AppPrefs.I.setDndEnd(7);
    expect(gateCalls.last['dndOn'], isTrue);
    expect(gateCalls.last['dndStart'], 22);
    expect(gateCalls.last['dndEnd'], 7);
    await AppPrefs.I.setNotifyRemind(false);
    expect(gateCalls.last['notifyRemind'], isFalse);
    // 复位，别影响后面的页面测试
    await AppPrefs.I.setNotifyRemind(true);
    await AppPrefs.I.setDndOn(false);
  });

  testWidgets('voice page: breeze configured but service down, not available',
      (tester) async {
    HttpServer? server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/login') {
          await req.drain<void>();
          req.response.headers
              .add('set-cookie', 'xiaoxi_auth=test; Path=/');
          req.response.write(jsonEncode({'ok': true}));
        } else if (req.uri.path == '/api/voice') {
          // 新鲜安装种子：地址填了，服务没跑（探活 unreachable）
          req.response.write(jsonEncode({
            'ok': true,
            'tts': {'provider': 'breeze', 'baseURL': '', 'model': '', 'voice': ''},
            'asr': {'provider': 'auto', 'baseURL': '', 'model': '', 'voice': ''},
            'breezeConfigured': true,
            'breezeAvailable': false,
            'breezeStatus': 'unreachable',
          }));
        } else {
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'ok': false, 'error': 'not found'}));
        }
        await req.response.close();
      });
    });
    addTearDown(() {
      XiApi.debugSetBaseForTest(null);
      server?.close(force: true);
    });

    // 先真登录好再进页，避免并行跑时自动登录超时被判离线
    await tester.runAsync(() => XiApi.I.login('1234'));
    await pump(tester, const VoicePage());
    // 并行跑时登录/探活可能慢，等状态落定再断言
    for (var i = 0;
        i < 30 && find.text('还没准备好，现在用不了').evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 500)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('自然声音'), findsOneWidget);
    expect(find.text('还没准备好，现在用不了'), findsOneWidget);
    expect(find.textContaining('更自然'), findsNothing);
    // 点它也不能选中假可用
    await tester.tap(find.text('自然声音'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(AppPrefs.I.ttsMode, isNot('breeze'));
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-voice-breeze-down.png');
  });

  testWidgets('life reminders off: says will not ring, toggle syncs gate',
      (tester) async {
    await tester.runAsync(() async {
      await AppPrefs.I.setLifeReminders(false);
      await AppPrefs.I.setDndOn(false);
    });
    gateCalls.clear();
    await pump(tester, const LifeAssistantPage());
    expect(find.text('关着，不会响，提醒还留着'), findsOneWidget);
    expect(find.textContaining('到点响铃'), findsNothing);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-life-reminders-off.png');

    // 打开总开关 -> 原生闸门收到 masterOn=true，清单出现
    await tester.runAsync(() async {
      await tester.tap(find.byType(Switch).first);
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(gateCalls.any((g) => g['masterOn'] == true), isTrue, reason: 'gateCalls=$gateCalls life=${AppPrefs.I.lifeReminders}');
    expect(find.textContaining('共 2 个提醒'), findsOneWidget);

    // 免打扰开着时明说时段内不响
    await tester.runAsync(() => AppPrefs.I.setDndOn(true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('免打扰时段不响'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/p0-life-reminders-dnd.png');
    await tester.runAsync(() async {
      await AppPrefs.I.setDndOn(false);
      await AppPrefs.I.setLifeReminders(false);
    });
  });
}
