// ignore_for_file: unnecessary_overrides
// 真机反馈两项的回归：
// 1) 主动找你开不了：单个接口慢/503 不误报引擎没连上，失败给重试，
//    引擎回「正在生效」时如实提示并对齐开关。
// 2) 权限档位不持久：选完退出重进仍显示当前档；引擎回空值不冲本机记录；
//    保存没确认不报「改好了」。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/permission/permission_cache.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void _json(HttpRequest req, Object body, {int status = 200}) {
  req.response.statusCode = status;
  req.response.headers.contentType = ContentType.json;
  req.response.write(jsonEncode(body));
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_proactive_perm').path;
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
    KeyStatus.I.debugSet(KeyState.unknown);
  });

  Future<HttpServer> serve(
      Future<void> Function(HttpRequest req, String body) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
        _json(req, {'ok': true});
        await req.response.close();
        return;
      }
      await handler(req, body);
      await req.response.close();
    });
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
    addTearDown(() => server.close(force: true));
    return server;
  }

  test('权限本机记录存得上、读得回（持久化）', () async {
    final ok = await PermissionCache.save(
        current: 'danger-full-access',
        defaultPreset: 'workspace-write',
        log: const []);
    expect(ok, isTrue);
    final loaded = await PermissionCache.load();
    expect(loaded.current, 'danger-full-access');
    expect(loaded.defaultPreset, 'workspace-write');
  });

  test('单个接口 503（定时服务没准备好）不误报引擎离线', () async {
    await serve((req, body) async {
      if (req.uri.path == '/api/proactive') {
        _json(req, {'ok': false, 'error': '定时任务服务还没准备好，主动找你暂时打不开'},
            status: 503);
      } else {
        _json(req, {'ok': true});
      }
    });
    expect(await XiApi.I.login('1234'), isTrue);
    expect(EngineStatus.I.isConnected, isTrue);
    await expectLater(XiApi.I.proactive(), throwsA(isA<XiApiException>()));
    expect(EngineStatus.I.isConnected, isTrue,
        reason: '引擎亲自答了 503，聊天连着，不能报引擎没连上');
  });

  testWidgets('权限选放手干后退出重进仍显示当前（引擎回空也不冲记录）', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    // 先清掉上一条测试的本机记录
    await tester.runAsync(() async {
      await PermissionCache.save(current: '', defaultPreset: '', log: const []);
      await serve((req, body) async {
        switch (req.uri.path) {
          case '/api/permission':
            if (req.method == 'POST') {
              _json(req, {'ok': true, 'current': 'danger-full-access'});
            } else {
              // 模拟旧引擎投影读不回：GET 回空
              _json(req, {'ok': true, 'current': null, 'defaultPreset': null});
            }
          case '/api/approvals':
            _json(req, {'ok': true, 'log': []});
          case '/api/channels':
            _json(req, {
              'ok': true,
              'channels': [
                {'keyConfigured': true}
              ]
            });
          default:
            _json(req, {'ok': true});
        }
      });
      await XiApi.I.login('1234');
      await tester.pumpWidget(MaterialApp(
          theme: xiTheme(true), home: const PermissionPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('放手干'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('放手干'));
      await tester.pump(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('确认切换'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('确认切换'));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('改好了，引擎还没读回确认'), findsOneWidget);
    expect(find.text('当前'), findsOneWidget);

    // 退出重进：新页面，引擎 GET 仍回空，本机记录必须顶上
    await tester.runAsync(() async {
      await tester.pumpWidget(
          MaterialApp(theme: xiTheme(true), home: const SizedBox()));
      await tester.pumpWidget(MaterialApp(
          theme: xiTheme(true), home: const PermissionPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('当前'), findsOneWidget, reason: '重进后当前标记不能消失');
    expect(find.textContaining('还不知道现在是哪一档'), findsNothing);
  });

  testWidgets('主动找你：引擎回正在生效时如实提示，开关对齐为开', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var on = false;
    await tester.runAsync(() async {
      await serve((req, body) async {
        switch (req.uri.path) {
          case '/api/proactive':
            if (req.method == 'POST') {
              on = true;
              _json(req, {
                'ok': true,
                'proactive': {'on': true, 'applying': true, 'tasksKnown': false}
              });
            } else {
              _json(req, {
                'ok': true,
                'proactive': {'on': on, 'tasksKnown': on, 'tasks': on ? 2 : 0}
              });
            }
          case '/api/channels':
            _json(req, {
              'ok': true,
              'channels': [
                {'keyConfigured': true}
              ]
            });
          default:
            _json(req, {'ok': true});
        }
      });
      await XiApi.I.login('1234');
      KeyStatus.I.debugSet(KeyState.ok);
      await tester.pumpWidget(MaterialApp(
          theme: xiTheme(true), home: const ChatSettingsPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('主动找你'), findsWidgets);

    await tester.runAsync(() async {
      await tester.tap(find.text('主动找你').last);
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('正在打开'), findsOneWidget);
    expect(EngineStatus.I.isConnected, isTrue);
  });

  testWidgets('主动找你失败：说是这一步没改成并给重试，不说引擎没连上', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await serve((req, body) async {
        switch (req.uri.path) {
          case '/api/proactive':
            if (req.method == 'POST') {
              _json(req, {'ok': false, 'error': '定时任务服务没回话，主动找你开启失败'},
                  status: 503);
            } else {
              _json(req, {
                'ok': true,
                'proactive': {'on': false, 'tasksKnown': true, 'tasks': 0}
              });
            }
          case '/api/channels':
            _json(req, {
              'ok': true,
              'channels': [
                {'keyConfigured': true}
              ]
            });
          default:
            _json(req, {'ok': true});
        }
      });
      await XiApi.I.login('1234');
      KeyStatus.I.debugSet(KeyState.ok);
      await tester.pumpWidget(MaterialApp(
          theme: xiTheme(true), home: const ChatSettingsPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    await tester.runAsync(() async {
      await tester.tap(find.text('主动找你').last);
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('聊天是连着的，只是这一步没改成'), findsOneWidget);
    expect(find.textContaining('引擎还没连上'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    expect(EngineStatus.I.isConnected, isTrue);
  });
}
