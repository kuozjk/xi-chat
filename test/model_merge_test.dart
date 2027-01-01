// 模型三套合并：小白一步操作、无术语、沿用上次高亮/回滚、
// 换模型失败不报成功、选模型无假「不想思考」、DeepSeek 单一存储副标题。
// 设 MODEL_SCREENSHOT_DIR 时把真实渲染截图写到该目录。
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

bool _failDefault = false;
bool _failSetModel = false;
String? _localConfigJson;
// 捕获请求体：实证思考等级从顶部卡片到引擎的整条链
final _setModelBodies = <Map<String, dynamic>>[];
final _defaultBodies = <Map<String, dynamic>>[];
String _selProvider = 'deepseek-official';
String _selModel = 'deepseek-flash';
String _selEffort = '';
bool _remember = true;
bool _noSession = false;

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  final dir = Platform.environment['MODEL_SCREENSHOT_DIR'];
  if (dir == null || dir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    File('$dir/$name').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      if (call.method == 'getOwnPin') return '1234';
      if (call.method == 'secureConfigGet') return _localConfigJson;
      return null;
    });
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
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

  Future<HttpServer> startServer() async {
    _setModelBodies.clear();
    _defaultBodies.clear();
    _selProvider = 'deepseek-official';
    _selModel = 'deepseek-flash';
    _selEffort = '';
    _remember = true;
    _noSession = false;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_model_merge').path;
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      final path = req.uri.path;
      final rawBody = await utf8.decoder.bind(req).join();
      Map<String, dynamic> body = {};
      try {
        if (rawBody.isNotEmpty) {
          body = Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
        }
      } catch (_) {}
      if (path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi=test; Path=/');
        req.response.write(jsonEncode({'ok': true}));
      } else if (path == '/api/models') {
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
                      {'id': 'off', 'name': 'off'},
                      {'id': 'low', 'name': 'low'},
                      {'id': 'high', 'name': 'high'},
                      {'id': 'max', 'name': 'max'}
                    ],
                    'defaultEffort': 'high'
                  }
                }
              ]
            },
            {
              'id': 'custom-1',
              'name': '我的服务',
              'models': [
                {'id': 'm1', 'name': '我的模型'}
              ]
            }
          ]
        }));
      } else if (path == '/api/model' && req.method == 'GET') {
        req.response.write(jsonEncode({
          'selected': {
            'provider': _selProvider,
            'model': _selModel,
            if (_selEffort.isNotEmpty) 'reasoningEffort': _selEffort,
          },
          'source': _noSession ? 'default' : 'session',
          'noSession': _noSession,
        }));
      } else if (path == '/api/model') {
        _setModelBodies.add(body);
        if (_failSetModel) {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': '换不了'}));
        } else {
          _selProvider = (body['provider'] ?? _selProvider).toString();
          _selModel = (body['model'] ?? _selModel).toString();
          _selEffort = (body['reasoningEffort'] ?? '').toString();
          req.response.write(jsonEncode({'ok': true}));
        }
      } else if (path == '/api/channels') {
        req.response.write(jsonEncode({
          'channels': [
            {
              'id': 'deepseek-official',
              'category': 'official',
              'name': 'DeepSeek',
              'keyConfigured': true,
              'models': ['deepseek-flash']
            },
            {
              'id': 'custom-1',
              'category': 'custom',
              'name': '我的服务',
              'api': 'openai-completions',
              'baseURL': 'https://example.com/v1',
              'keyConfigured': true,
              'models': ['m1']
            }
          ],
          'default': {
            'provider': 'custom-1',
            'model': 'm1',
            'reasoningEffort': _selEffort,
            'rememberLastSelection': _remember
          }
        }));
      } else if (path == '/api/channels/default') {
        _defaultBodies.add(body);
        if (_failDefault) {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': '存不上'}));
        } else {
          if (body['rememberLastSelection'] is bool) {
            _remember = body['rememberLastSelection'] as bool;
          }
          req.response.write(jsonEncode({'ok': true}));
        }
      } else if (path == '/api/channels/auth/flows') {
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
      } else {
        req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });
    return server;
  }

  Future<GlobalKey> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final shotKey = GlobalKey();
    final theme = xiTheme(true);
    await tester.runAsync(() async {
      await tester.pumpWidget(RepaintBoundary(
          key: shotKey,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme.copyWith(
                  appBarTheme: theme.appBarTheme.copyWith(
                      titleTextStyle: theme.appBarTheme.titleTextStyle
                          ?.copyWith(fontFamily: 'NotoSansCJK')),
                  textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
              home: const ModelPage())));
      await Future.delayed(const Duration(seconds: 3));
    });
    await tester.pump(const Duration(milliseconds: 300));
    return shotKey;
  }

  testWidgets('小白一步：无术语、沿用上次高亮、真实名不冒充', (tester) async {
    _failDefault = false;
    _failSetModel = false;
    _localConfigJson = jsonEncode({
      'providerId': 'deepseek',
      'baseUrl': 'https://api.deepseek.com',
      'model': 'deepseek-flash',
      'apiKey': 'user-own-key',
      'reasoningEffort': '', // 旧数据没存过等级 -> 默认高
      'channelId': 'deepseek-official',
      'pendingSync': false,
    });
    HttpServer? server;
    await tester.runAsync(() async => server = await startServer());
    addTearDown(() {
      XiApi.debugSetBaseForTest(null);
      XiPaths.dirOverride = null;
      server?.close(force: true);
    });
    final shotKey = await pumpPage(tester);
    final summary = find.byKey(const ValueKey('model-summary-card'));

    // 顶部汇总卡：当前模型 + 思考等级默认高 + 沿用上次 + 固定默认是哪个，
    // 内部 id 不露、汇总卡无双箭头
    expect(find.text('现在用的模型'), findsOneWidget);
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsOneWidget);
    expect(find.descendant(of: summary, matching: find.text('高（还没存过）')),
        findsOneWidget);
    expect(find.descendant(of: summary, matching: find.text('沿用上次')),
        findsOneWidget);
    expect(find.descendant(of: summary, matching: find.text('我的模型')),
        findsOneWidget);
    expect(find.textContaining('custom-'), findsNothing);
    expect(
        find.descendant(
            of: summary, matching: find.byIcon(Icons.chevron_right)),
        findsNothing);
    for (final term in ['渠道', 'API', '接口地址', 'Base URL']) {
      expect(find.textContaining(term), findsNothing, reason: '日常界面不露「$term」');
    }
    await _shot(tester, shotKey, 'model-summary.png');

    // 思考等级实证：点每一档，捕获 /api/model 与 /api/channels/default 请求体，
    // 证明发出的 reasoningEffort 与选择一致（不思考=off、低=low、高=high、
    // 最高=max、跟随默认=auto）
    Future<void> tapEffort(String label, String expected) async {
      _setModelBodies.clear();
      _defaultBodies.clear();
      await tester.runAsync(() async {
        await tester
            .tap(find.descendant(of: summary, matching: find.text(label)).last);
        await Future.delayed(const Duration(milliseconds: 900));
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(_setModelBodies, isNotEmpty, reason: '点「$label」应保存到当前会话');
      expect(_setModelBodies.last['provider'], 'deepseek-official');
      expect(_setModelBodies.last['model'], 'deepseek-flash');
      expect(_setModelBodies.last['reasoningEffort'], expected,
          reason: '点「$label」发出的等级应是 $expected');
      expect(_defaultBodies.last['reasoningEffort'], expected,
          reason: '点「$label」应存住等级');
      ScaffoldMessenger.of(tester.element(find.byType(ModelPage)))
          .clearSnackBars();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await tapEffort('低', 'low');
    expect(
        find.descendant(of: summary, matching: find.text('低')), findsWidgets);
    await tapEffort('最高', 'max');
    await tapEffort('不思考', 'off');
    await tapEffort('高', 'high');
    await tapEffort('跟随默认（高）', 'auto');
    await tapEffort('高', 'high');
    await _shot(tester, shotKey, 'model-effort.png');

    // 沿用上次选中态明确（分段卡里高亮）
    final seg = find.byKey(const ValueKey('model-remember-fixed'));
    final remember = tester
        .widget<Text>(find.descendant(of: seg, matching: find.text('沿用上次')));
    final fixed = tester
        .widget<Text>(find.descendant(of: seg, matching: find.text('固定默认')));
    expect(remember.style?.fontWeight, FontWeight.w600);
    expect(fixed.style?.fontWeight, FontWeight.w400);

    // 服务列表状态：DeepSeek 已配置、通义千问未配置
    await tester.scrollUntilVisible(find.text('通义千问'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已配置'), findsWidgets);
    expect(find.text('未配置'), findsWidgets);
    await _shot(tester, shotKey, 'model-list.png');

    // 点进 DeepSeek 单独设置页：只配钥匙，不设思考等级
    await tester.scrollUntilVisible(find.text('选一家配置'), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('DeepSeek').last);
    await tester.pumpAndSettle();
    expect(find.text('配钥匙'), findsOneWidget);
    expect(find.text('你自己的钥匙'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.textContaining('去拿钥匙'), findsOneWidget);
    expect(find.textContaining('思考等级不在这里调'), findsOneWidget);
    expect(find.text('高'), findsNothing, reason: '设置页不设思考等级');
    expect(find.text('低'), findsNothing, reason: '设置页不设思考等级');
    expect(find.text('最高'), findsNothing, reason: '设置页不设思考等级');
    await _shot(tester, shotKey, 'model-service-detail.png');
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();

    // 换模型弹窗只选模型、无等级档位；换到不支持调等级的模型明说
    await tester.scrollUntilVisible(find.text('换现在用的模型'), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('换现在用的模型'));
    await tester.pumpAndSettle();
    expect(find.textContaining('这里只换模型'), findsOneWidget);
    final sheet = find.byType(BottomSheet);
    expect(find.descendant(of: sheet, matching: find.text('高')), findsNothing,
        reason: '选模型弹窗不设思考等级');
    expect(find.descendant(of: sheet, matching: find.text('最高')), findsNothing,
        reason: '选模型弹窗不设思考等级');
    await tester.tap(find.descendant(of: sheet, matching: find.text('我的服务')));
    await tester.pumpAndSettle();
    expect(find.text('不支持调思考等级'), findsOneWidget);
    await _shot(tester, shotKey, 'model-pick.png');
    _setModelBodies.clear();
    await tester.tap(find.text('换成这个模型'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 10 && _setModelBodies.isEmpty; i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_setModelBodies.last['provider'], 'custom-1');
    expect(_setModelBodies.last['model'], 'm1');
    // 目标模型不支持调等级：带 auto（跟随默认），不假装高生效
    expect(_setModelBodies.last['reasoningEffort'], 'auto');
    for (var i = 0;
        i < 10 &&
            find
                .descendant(of: summary, matching: find.textContaining('不支持调'))
                .evaluate()
                .isEmpty;
        i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 600));
    }
    await tester.scrollUntilVisible(find.text('现在用的模型'), -300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: summary, matching: find.textContaining('不支持调')),
        findsWidgets);
    ScaffoldMessenger.of(tester.element(find.byType(ModelPage)))
        .clearSnackBars();
    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 20));
    }
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('沿用上次改失败回滚、换模型失败不报成功', (tester) async {
    _localConfigJson = null;
    HttpServer? server;
    await tester.runAsync(() async => server = await startServer());
    addTearDown(() {
      _failDefault = false;
      _failSetModel = false;
      XiApi.debugSetBaseForTest(null);
      XiPaths.dirOverride = null;
      server?.close(force: true);
    });
    await pumpPage(tester);
    await tester.pump(const Duration(milliseconds: 300));
    final seg = find.byKey(const ValueKey('model-remember-fixed'));

    // 当前是沿用上次，切固定默认失败 → 回滚高亮 + 明说没改成
    _failDefault = true;
    await tester.runAsync(() async {
      await tester.tap(find.descendant(of: seg, matching: find.text('固定默认')));
      await Future.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没改成，还是原来的'), findsOneWidget);
    final remember = tester
        .widget<Text>(find.descendant(of: seg, matching: find.text('沿用上次')));
    expect(remember.style?.fontWeight, FontWeight.w600);
    _failDefault = false;

    // 换模型失败 → 不报「换好了」（先等上一条提示过期，免得排队）
    ScaffoldMessenger.of(tester.element(find.byType(ModelPage)))
        .clearSnackBars();
    await tester.pump(const Duration(seconds: 5));
    _failSetModel = true;
    await tester.tap(find.text('换现在用的模型'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('换成这个模型'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('换成这个模型'));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    for (var i = 0;
        i < 10 &&
            find
                .textContaining('没换成，还用原来的', skipOffstage: false)
                .evaluate()
                .isEmpty;
        i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
        find.textContaining('没换成，还用原来的', skipOffstage: false), findsOneWidget);
    expect(find.text('换好了'), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('还没建聊天：汇总卡显示固定默认，不报没确认到', (tester) async {
    _localConfigJson = jsonEncode({
      'providerId': 'deepseek',
      'baseUrl': 'https://api.deepseek.com',
      'model': 'deepseek-flash',
      'apiKey': 'user-own-key',
      'reasoningEffort': 'high',
      'channelId': 'deepseek-official',
      'pendingSync': false,
    });
    HttpServer? server;
    await tester.runAsync(() async => server = await startServer());
    _noSession = true;
    addTearDown(() {
      _noSession = false;
      XiApi.debugSetBaseForTest(null);
      XiPaths.dirOverride = null;
      server?.close(force: true);
    });
    await pumpPage(tester);
    final summary = find.byKey(const ValueKey('model-summary-card'));
    expect(find.descendant(of: summary, matching: find.text('新对话会用')),
        findsOneWidget);
    expect(
        find.descendant(
            of: summary, matching: find.text('DeepSeek V4.1 Flash')),
        findsOneWidget);
    expect(find.textContaining('没确认到现在用的'), findsNothing);
    expect(find.textContaining('还没有可用会话'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
