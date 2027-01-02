// ignore_for_file: unnecessary_overrides
// 启动慢 + 欢迎页 DeepSeek 登录第一下没反应的回归：
// 引擎明明在跑时，启动链不许串行等登录/登录后同步；
// 账号状态还没回来时登录按钮也要在、第一下就有反馈。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_bootstrap.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/api/xi_auto_login.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  final channelCalls = <String>[];

  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_startup_login').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      channelCalls.add(call.method);
      return call.method == 'getOwnPin' ? '1234' : null;
    });
  });

  setUp(() {
    channelCalls.clear();
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
    AccountPage.debugClearLastState();
    for (final name in [
      'xi_base.txt',
      'xi_pending_permission',
      'xi_account_last.json',
    ]) {
      final f = XiPaths.file(name);
      if (f.existsSync()) f.deleteSync();
    }
  });

  tearDown(() {
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
  });

  test('ensureConnected 连上就返回，不等登录后人设同步', () async {
    final personaGate = Completer<void>();
    var personaStarted = false;
    var personaDone = false;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
      }
      if (req.uri.path == '/api/persona') {
        personaStarted = true;
        await personaGate.future; // 同步故意挂住，模拟引擎忙
        personaDone = true;
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'ok': true}));
      await req.response.close();
    });
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');

    // 引擎已连上就该放行；旧版 ensure 要等 persona 同步完才返回。
    await XiAutoLogin.ensureConnected().timeout(const Duration(seconds: 3));
    expect(EngineStatus.I.isConnected, isTrue);
    expect(XiApi.I.loggedIn, isTrue);
    // 同步确实在后台跑着、还没完，但不堵启动。
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(personaStarted, isTrue);
    expect(personaDone, isFalse);

    // 真依赖同步的调用方走 ensure()，会等它落地。
    personaGate.complete();
    await XiAutoLogin.ensure().timeout(const Duration(seconds: 3));
    expect(personaDone, isTrue);
  });

  test('拉本机引擎前只读地址，不先拿存下的暗号登录一遍', () async {
    var loginHits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      if (req.uri.path == '/api/login') loginHits++;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'ok': true}));
      await req.response.close();
    });
    // 存的是远程引擎（非本机地址）+ 存过暗号：
    // 旧版 restore() 会先对它登录一次才判断要不要拉本机服务。
    // 0.0.0.0 不是本机引擎地址、但连得上本机假服务，好数登录次数。
    XiPaths.file('xi_base.txt')
        .writeAsStringSync('http://0.0.0.0:${server.port}');
    XiPaths.file('xi_auth_${server.port}.json')
        .writeAsStringSync(jsonEncode({'pin': '1234'}));

    await EngineBootstrap.startOwnEngineIfLocal()
        .timeout(const Duration(seconds: 3));
    expect(loginHits, 0, reason: '拉引擎前不许先登录');
    expect(channelCalls, isNot(contains('startOwnEngine')),
        reason: '远程引擎不拉本机服务');

    // 本机引擎：读完地址立刻拉服务，同样不先登录。
    XiApi.debugSetBaseForTest(null);
    XiPaths.file('xi_base.txt').writeAsStringSync('http://127.0.0.1:3083');
    await EngineBootstrap.startOwnEngineIfLocal()
        .timeout(const Duration(seconds: 3));
    expect(channelCalls, contains('startOwnEngine'));
    expect(loginHits, 0);
  });

  testWidgets('账号状态还没回来，登录按钮就在且第一下有反馈', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final never = Completer<Map<String, dynamic>>();
    // 假引擎一律 401 快速失败，只有要登录地址这一步挂住：
    // 「正在打开」状态稳定可测，不靠猜毫秒；放行后走失败复位。
    final loginGate = Completer<void>();
    late HttpServer server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/account/login') await loginGate.future;
        req.response.statusCode = 401;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': false, 'error': 'unauthorized'}));
        await req.response.close();
      });
    });
    addTearDown(() => server.close(force: true));
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: AccountPage(accountLoader: () => never.future),
    ));
    await tester.pump();

    // 骨架状态（状态确认中）也给登录入口，不用等拉完再点。
    expect(find.text('登录 DeepSeek 账号'), findsOneWidget);

    // 真异步里点：登录链是真文件/真 HTTP，假时钟泵不动它。
    await tester.runAsync(() async {
      await tester.tap(find.text('登录 DeepSeek 账号'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    // 第一下立刻变状态，不等接口回话才有反应（登录地址还挂着）。
    expect(find.text('正在打开登录页…'), findsOneWidget);

    // 引擎打回时这一下会失败并复位、明说，不锁死按钮。
    loginGate.complete();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pump();
    expect(find.text('登录 DeepSeek 账号'), findsOneWidget);
    expect(find.textContaining('登录没成'), findsOneWidget);
  });
}
