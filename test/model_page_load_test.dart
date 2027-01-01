// 模型页加载：已连上跳 ensure、五段并行、本机配置即时显示、
// 单段失败分段明说不整页假死、EngineStatus/KeyStatus 边沿自刷。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

// 覆盖 flutter_test 的 mock HttpClient，走真本地假引擎。
class _RealHttpOverrides extends HttpOverrides {}

String? _localConfigJson;

const _sectionPaths = {
  '/api/models',
  '/api/model',
  '/api/channels',
  '/api/channels/auth/flows',
  '/api/account',
};

class _FakeEngine {
  HttpServer? server;
  final counts = <String, int>{};
  final failPaths = <String>{};
  Duration sectionDelay = Duration.zero;
  Duration loginDelay = Duration.zero;
  String currentModel = 'deepseek-flash';
  int _inFlightSections = 0;
  int maxConcurrentSections = 0;

  int count(String path) => counts[path] ?? 0;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_model_load').path;
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      final path = req.uri.path;
      counts[path] = count(path) + 1;
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      final isSection = _sectionPaths.contains(path) && req.method == 'GET';
      if (isSection) {
        _inFlightSections++;
        if (_inFlightSections > maxConcurrentSections) {
          maxConcurrentSections = _inFlightSections;
        }
      }
      try {
        if (path == '/api/login') {
          if (loginDelay > Duration.zero) await Future.delayed(loginDelay);
          req.response.headers.add('set-cookie', 'xi=test; Path=/');
          req.response.write(jsonEncode({'ok': true}));
          return;
        }
        if (isSection && sectionDelay > Duration.zero) {
          await Future.delayed(sectionDelay);
        }
        if (failPaths.contains(path)) {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': '这段坏了'}));
          return;
        }
        switch (path) {
          case '/api/models':
            req.response.write(jsonEncode({
              'groups': [
                {
                  'id': 'deepseek-official',
                  'name': 'DeepSeek',
                  'models': [
                    {
                      'id': 'deepseek-flash',
                      'name': 'DeepSeek V4.1 Flash',
                      'reasoning': {
                        'efforts': [
                          {'id': 'low'},
                          {'id': 'high'},
                          {'id': 'max'}
                        ],
                        'defaultEffort': 'high'
                      }
                    },
                    {'id': 'deepseek-pro', 'name': 'DeepSeek V4.1 Pro'}
                  ]
                }
              ]
            }));
          case '/api/model':
            req.response.write(jsonEncode({
              'selected': {
                'provider': 'deepseek-official',
                'model': currentModel,
                'reasoningEffort': 'high',
              }
            }));
          case '/api/channels':
            req.response.write(jsonEncode({
              'channels': [
                {
                  'id': 'deepseek-official',
                  'category': 'official',
                  'name': 'DeepSeek',
                  'keyConfigured': true,
                  'models': ['deepseek-flash']
                }
              ],
              'default': {
                'provider': 'deepseek-official',
                'model': 'deepseek-flash',
                'reasoningEffort': 'high',
                'rememberLastSelection': true
              }
            }));
          case '/api/channels/auth/flows':
            req.response.write(jsonEncode({
              'flows': [
                {
                  'key': 'openai-codex',
                  'label': 'ChatGPT',
                  'methods': [
                    {'id': 'oauth'}
                  ]
                }
              ]
            }));
          case '/api/account':
            req.response.write(jsonEncode({
              'state': {'status': 'signed-in'}
            }));
          default:
            req.response.write(jsonEncode({'ok': true}));
        }
      } finally {
        if (isSection) _inFlightSections--;
        await req.response.close();
      }
    });
  }

  Future<void> stop() async {
    XiApi.debugSetBaseForTest(null);
    XiPaths.dirOverride = null;
    KeyStatus.I.debugReset();
    await server?.close(force: true);
  }
}

void main() {
  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      if (call.method == 'getOwnPin') return '1234';
      if (call.method == 'secureConfigGet') return _localConfigJson;
      return null;
    });
  });

  setUp(() {
    _localConfigJson = jsonEncode({
      'providerId': 'deepseek',
      'baseUrl': 'https://api.deepseek.com',
      'model': 'deepseek-flash',
      'apiKey': 'user-own-key',
      'reasoningEffort': 'high',
      'channelId': 'deepseek-official',
      'pendingSync': false,
    });
    KeyStatus.I.debugReset();
  });

  Future<void> pumpPage(WidgetTester tester,
      {Duration wait = const Duration(seconds: 2)}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
          MaterialApp(theme: xiTheme(true), home: const ModelPage()));
      await Future.delayed(wait);
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settle(WidgetTester tester,
      [Duration wait = const Duration(seconds: 1)]) async {
    // 多轮 runAsync+pump：边沿在加载中到达时补拉排在收尾，
    // 本机配置的方法通道回复也要 pump 才送达，一轮不够跑完一整轮重拉。
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future.delayed(wait ~/ 4));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // 边沿触发的重拉在 fake zone 建了接口超时 Timer，刷掉再收尾。
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 20));
    }
    tester.takeException();
  }

  testWidgets('已连上跳 ensure，五段并行拉', (tester) async {
    final engine = _FakeEngine()
      ..sectionDelay = const Duration(milliseconds: 400);
    await tester.runAsync(engine.start);
    addTearDown(engine.stop);
    // 先真登录一次：已连上+已登录，进模型页不许再 ensure
    // （ensure 会推人设 /api/persona，计数为证）。
    await tester.runAsync(() => XiApi.I.login('1234'));
    expect(EngineStatus.I.isConnected, isTrue);
    engine.counts.clear();

    await pumpPage(tester, wait: const Duration(milliseconds: 1200));

    expect(engine.count('/api/login'), 0, reason: '已连上不该再走 ensure 登录');
    expect(engine.count('/api/persona'), 0, reason: '已连上不该再 ensure 推人设');
    for (final p in _sectionPaths) {
      expect(engine.count(p), 1, reason: '$p 应只拉一次');
    }
    expect(engine.maxConcurrentSections, greaterThanOrEqualTo(4),
        reason: '五段应并行在飞，不是串行');
    // 不测墙钟（机器负载会飘）：maxConcurrentSections 就是并行证据，
    // 串行时它恒为 1。
    final summary = find.byKey(const ValueKey('model-summary-card'));
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsWidgets);
    expect(find.descendant(of: summary, matching: find.text('沿用上次')),
        findsOneWidget);
    await finish(tester);
  });

  testWidgets('单段失败分段明说，其它照常；重试和引擎边沿自刷', (tester) async {
    final engine = _FakeEngine()..failPaths.add('/api/models');
    await tester.runAsync(engine.start);
    addTearDown(engine.stop);
    await pumpPage(tester);

    // models 坏了：明说哪段没拉到，但当前/默认/已配置照常确认到，
    // 不是整页「引擎还没连上」。
    expect(find.textContaining('可用模型没拉到'), findsWidgets);
    expect(find.textContaining('其它部分照常显示'), findsOneWidget);
    final summary = find.byKey(const ValueKey('model-summary-card'));
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsWidgets);
    expect(find.descendant(of: summary, matching: find.text('沿用上次')),
        findsOneWidget);
    expect(find.textContaining('引擎还没连上'), findsNothing);
    await tester.scrollUntilVisible(find.text('选一家配置'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已配置'), findsWidgets);

    // 修好后点重试：失败段补上，横幅消失，换模型可用。
    engine.failPaths.clear();
    await tester.scrollUntilVisible(find.text('重试'), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await tester.tap(find.text('重试'));
      await Future.delayed(const Duration(seconds: 1));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('可用模型没拉到'), findsNothing);
    expect(find.text('换现在用的模型'), findsOneWidget);

    // 再坏一次走引擎边沿：离线→连上（_error 为空、只有分段过期）
    // 也要自刷，不等退出重进。先等 GET 短缓存过期再改服务端状态，
    // 免得重拉命中 3 秒缓存看不出新值。
    engine.failPaths.add('/api/channels');
    await settle(tester, const Duration(seconds: 3));
    EngineStatus.I.debugSet(EngineConnection.offline);
    await tester.pump(const Duration(milliseconds: 100));
    EngineStatus.I.debugSet(EngineConnection.connected);
    await settle(tester, const Duration(seconds: 1));
    expect(find.textContaining('已配置的服务和默认模型没拉到'), findsOneWidget,
        reason: '边沿重拉后 channels 失败应分段明说');
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsWidgets,
        reason: 'channels 坏了当前模型仍照常显示');
    engine.failPaths.clear();
    EngineStatus.I.debugSet(EngineConnection.offline);
    await tester.pump(const Duration(milliseconds: 100));
    EngineStatus.I.debugSet(EngineConnection.connected);
    await settle(tester, const Duration(seconds: 1));
    expect(find.textContaining('没拉到'), findsNothing,
        reason: '引擎重新连上应自刷清掉过期分段错误');
    await finish(tester);
  });

  testWidgets('本机配置即时显示，钥匙边沿自刷', (tester) async {
    final engine = _FakeEngine()
      ..loginDelay = const Duration(milliseconds: 900)
      ..sectionDelay = const Duration(milliseconds: 900);
    await tester.runAsync(engine.start);
    addTearDown(engine.stop);

    // ensure 还在等登录、五段还没回：本机已同步配置先显示已配置。
    await pumpPage(tester, wait: const Duration(milliseconds: 350));
    await tester.scrollUntilVisible(find.text('选一家配置'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('已配置'), findsWidgets, reason: '本机配置应即时显示，不等 ensure 和五段');
    await settle(tester, const Duration(seconds: 2));
    await tester.scrollUntilVisible(find.text('现在用的模型'), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    final summary = find.byKey(const ValueKey('model-summary-card'));
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsWidgets);

    // 别处钥匙状态变了（KeyStatus 边沿）：本页自刷对齐新当前模型。
    // 等 GET 短缓存过期，免得重拉命中缓存。
    engine.currentModel = 'deepseek-pro';
    await settle(tester, const Duration(seconds: 3));
    KeyStatus.I.debugSet(KeyState.missing);
    await settle(tester, const Duration(seconds: 1));
    expect(
        find.descendant(of: summary, matching: find.text('DeepSeek V4.1 Pro')),
        findsOneWidget,
        reason: 'KeyStatus 边沿应触发自刷');
    await finish(tester);
  });
}
