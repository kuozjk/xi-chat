// ignore_for_file: unnecessary_overrides
// 状态同步审计回归：
// 1) stale 自动重试每个连接代次最多一次（在途失败不永久 stale、
//    接口持续报错不无限锤引擎）。
// 2) 主动找你进门即时显示本机缓存，后台对齐（不再干等两段串行请求）。
// 3) 技能缓存保留 enabled/toggleable/path，离线重进不假报开着/内置。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/life/proactive_cache.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/plugins/plugins_cache.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_state_sync').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => switch (call.method) {
                  'getOwnPin' => '1234',
                  'deviceTimeZone' => 'Asia/Shanghai',
                  _ => null,
                });
  });

  tearDown(() {
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
  });

  test('StaleRetry 每代只抢一次，重连后可再抢', () {
    EngineStatus.I.reset();
    final retry = StaleRetry();
    expect(retry.claim(), isFalse, reason: '没连上不重试');
    EngineStatus.I.reportConnected();
    expect(retry.claim(), isTrue);
    expect(retry.claim(), isFalse, reason: '同一代不无限重试');
    EngineStatus.I.reportConnected();
    expect(retry.claim(), isFalse, reason: '重复 reportConnected 不算新代');
    EngineStatus.I.reportOffline('断了', force: true); // 防抖下真断开 force 定性
    EngineStatus.I.reportConnected();
    expect(retry.claim(), isTrue, reason: '真重连是新代，可再自动重试一次');
  });

  test('主动配置缓存存得上读得回', () async {
    final ok = await ProactiveCache.save(
        {'on': true, 'careLevel': 'high', 'dailyMax': 3, 'tasks': 3});
    expect(ok, isTrue);
    final loaded = await ProactiveCache.load();
    expect(loaded?['on'], isTrue);
    expect(loaded?['careLevel'], 'high');
    expect(loaded?['dailyMax'], 3);
  });

  test('技能缓存保留开关状态，离线不假报', () async {
    final ok = await PluginsCache.save(plugins: const [], skills: [
      {
        'name': '查资料',
        'description': '上网查',
        'whenToUse': '需要时',
        'enabled': false,
        'toggleable': true,
        'path': '/skills/search',
      },
    ]);
    expect(ok, isTrue);
    final loaded = await PluginsCache.load();
    expect(loaded.skills.single['enabled'], isFalse);
    expect(loaded.skills.single['toggleable'], isTrue);
    expect(loaded.skills.single['path'], '/skills/search');
  });

  testWidgets('主动找你进门即时显示本机状态，不等引擎请求', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    HttpServer? server;
    addTearDown(() => server?.close(force: true));
    await tester.runAsync(() async {
      await AppPrefs.I.load();
      await ProactiveCache.save({
        'on': true,
        'careLevel': 'normal',
        'dailyMax': 2,
        'tasks': 2,
        'taskLabels': ['中午', '晚上'],
        'timeZone': 'Asia/Shanghai',
      });
      // 引擎 proactive 接口故意慢 3 秒：界面应先显示本机状态
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server!.listen((req) async {
        await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/login') {
          req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
          req.response.write(jsonEncode({'ok': true}));
        } else if (req.uri.path == '/api/proactive') {
          await Future<void>.delayed(const Duration(seconds: 3));
          req.response.write(jsonEncode({
            'ok': true,
            'proactive': {
              'on': true,
              'careLevel': 'normal',
              'dailyMax': 2,
              'tasks': 2,
              'taskLabels': ['中午', '晚上'],
              'timeZone': 'Asia/Shanghai',
            }
          }));
        } else {
          req.response.write(jsonEncode({'ok': true, 'channels': []}));
        }
        await req.response.close();
      });
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: xiTheme(true),
        home: const ChatSettingsPage(),
      ));
      // 只等本机缓存读完（远小于引擎 3 秒延迟）
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump();
    expect(find.text('这是本机上次的状态，正在和引擎对齐'), findsOneWidget,
        reason: '引擎还没回话就应显示本机状态，而不是干等/未知');
  });
}
