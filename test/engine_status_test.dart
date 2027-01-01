// 引擎状态单一来源：各页只认 EngineStatus，不再各判各的。
// 覆盖真机问题：动态离线/权限离线、我的/日子已连接、设置运行中对不上。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/api/xi_auto_login.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

Future<HttpServer> _serve(
    Future<void> Function(HttpRequest req) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(handler);
  XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
  return server;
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
        Directory.systemTemp.createTempSync('xicore_engine_status').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => call.method == 'getOwnPin' ? '1234' : null);
  });

  tearDown(() {
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
  });

  group('EngineStatus 本体', () {
    test('没确认过是确认中，不先报离线也不假报已连接', () {
      EngineStatus.I.reset();
      expect(EngineStatus.I.isChecking, isTrue);
      expect(EngineStatus.I.label(), '确认中');
      EngineStatus.I.reportOffline('连不上');
      expect(EngineStatus.I.label(offlineSuffix: '本机动态'), '离线 · 本机动态');
      EngineStatus.I.reportConnected();
      expect(EngineStatus.I.label(), '已连接');
    });

    test('旧请求失败不把刚连上的状态打回离线', () {
      EngineStatus.I.reset();
      final startedAt = DateTime.now().subtract(const Duration(seconds: 5));
      EngineStatus.I.reportConnected();
      // 这次失败的请求是在连上之前发出的（引擎飞行途中起来了）
      EngineStatus.I.reportOffline('连不上', requestStartedAt: startedAt);
      expect(EngineStatus.I.isConnected, isTrue);
      // 刚连上 12 秒内的单次失败不抖动打回离线
      EngineStatus.I.reportOffline('连不上',
          requestStartedAt: DateTime.now().add(const Duration(seconds: 1)));
      expect(EngineStatus.I.isConnected, isTrue);
      // 真停/真重启 force 立即定性
      EngineStatus.I.reportOffline('本机引擎已停止', force: true);
      expect(EngineStatus.I.isOffline, isTrue);
    });
  });

  group('XiApi 喂状态', () {
    test('单个接口 500 是引擎答话了，不误报离线', () async {
      final server = await _serve((req) async {
        await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/login') {
          req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
          _json(req, {'ok': true});
        } else {
          _json(req, {'ok': false, 'error': '动态生成出错'}, status: 500);
        }
        await req.response.close();
      });
      addTearDown(() => server.close(force: true));
      expect(await XiApi.I.login('1234'), isTrue);
      await expectLater(XiApi.I.moments(), throwsA(isA<XiApiException>()));
      expect(EngineStatus.I.isConnected, isTrue,
          reason: '接口报错≠引擎离线，那一页标注本机记录即可');
    });

    test('单个接口 404 是引擎答话了，不误报离线', () async {
      final server = await _serve((req) async {
        await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/login') {
          req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
          _json(req, {'ok': true});
        } else {
          _json(req, {'ok': false, 'error': 'not found'}, status: 404);
        }
        await req.response.close();
      });
      addTearDown(() => server.close(force: true));
      expect(await XiApi.I.login('1234'), isTrue);
      await expectLater(XiApi.I.moments(), throwsA(isA<XiApiException>()));
      expect(EngineStatus.I.isConnected, isTrue,
          reason: '登录后附带请求 404 不能把已连接打回离线');
    });

    test('401 是未连接，成功请求翻回已连接', () async {
      var authed = false;
      final server = await _serve((req) async {
        if (!authed) {
          _json(req, {'ok': false, 'error': 'unauthorized'}, status: 401);
        } else {
          _json(req, {'ok': true, 'current': 'workspace-write'});
        }
        await req.response.close();
      });
      addTearDown(() => server.close(force: true));
      await expectLater(XiApi.I.permission(), throwsA(isA<XiApiException>()));
      expect(EngineStatus.I.isOffline, isTrue);
      authed = true;
      await XiApi.I.permission();
      expect(EngineStatus.I.isConnected, isTrue);
    });

    test('并发 ensure 只登录一次，不互相清 cookie', () async {
      var logins = 0;
      final server = await _serve((req) async {
        await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/login') {
          logins++;
          req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
          _json(req, {'ok': true});
        } else {
          _json(req, {'ok': true});
        }
        await req.response.close();
      });
      addTearDown(() => server.close(force: true));
      await Future.wait([
        XiAutoLogin.ensure(),
        XiAutoLogin.ensure(),
        XiAutoLogin.ensure(),
        XiAutoLogin.ensure(),
      ]);
      expect(logins, 1);
      expect(XiApi.I.loggedIn, isTrue);
      expect(EngineStatus.I.isConnected, isTrue);
    });
  });

  testWidgets('权限页和日子页订阅同一状态，一起离线一起已连接', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    HttpServer? server;
    addTearDown(() => server?.close(force: true));

    await tester.runAsync(() async {
      // 先离线：默认本机引擎地址没人听，两页都该是离线·本机数据
      XiApi.debugSetBaseForTest(null);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: xiTheme(true),
        home: const Column(children: [
          Expanded(child: PermissionPage()),
          Expanded(child: OurDaysPage()),
        ]),
      ));
      await Future.delayed(const Duration(milliseconds: 1200));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('离线 · 本机回忆'), findsOneWidget);
    expect(find.text('已连接'), findsNothing);

    await tester.runAsync(() async {
      // 引擎起来了：任意一页/任意请求成功，状态翻已连接，
      // 两页靠订阅自动刷新，不用各自手动重试。
      server = await _serve((req) async {
        switch (req.uri.path) {
          case '/api/permission':
            _json(req, {
              'ok': true,
              'current': 'workspace-write',
              'defaultPreset': 'workspace-write'
            });
          case '/api/approvals':
            _json(req, {'ok': true, 'log': []});
          case '/api/memory':
            _json(req, {'ok': true, 'items': []});
          default:
            _json(req, {'ok': true});
        }
        await req.response.close();
      });
      await XiApi.I.permission();
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('已连接'), findsNWidgets(2));
    expect(find.textContaining('离线'), findsNothing);
  });
}
