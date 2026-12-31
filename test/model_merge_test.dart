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
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_model_merge').path;
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      final path = req.uri.path;
      await req.drain<void>();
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
                      {'id': 'low', 'name': 'low'},
                      {'id': 'high', 'name': 'high'}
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
            'provider': 'deepseek-official',
            'model': 'deepseek-flash'
          }
        }));
      } else if (path == '/api/model') {
        if (_failSetModel) {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': '换不了'}));
        } else {
          req.response.write(jsonEncode({'ok': true}));
        }
      } else if (path == '/api/channels') {
        req.response.write(jsonEncode({
          'channels': [
            {
              'id': 'deepseek-official',
              'category': 'official',
              'name': 'DeepSeek',
              'keyConfigured': false,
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
            'rememberLastSelection': true
          }
        }));
      } else if (path == '/api/channels/default') {
        if (_failDefault) {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({'error': '存不上'}));
        } else {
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
      'reasoningEffort': 'high',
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

    // 日常一步：选家 → 填钥匙 → 保存，地址收在高级设置里
    expect(find.text('选模型'), findsOneWidget);
    expect(find.text('你自己的钥匙'), findsOneWidget);
    expect(find.text('保存'), findsWidgets);
    expect(find.text('服务地址'), findsNothing);
    for (final term in ['渠道', 'API', '接口地址', 'Base URL']) {
      expect(find.textContaining(term), findsNothing, reason: '日常界面不露「$term」');
    }
    await _shot(tester, shotKey, 'model-merge-main.png');

    // 沿用上次：高亮在「沿用上次」，顶部卡显示当前真实名而非默认 m1
    await tester.scrollUntilVisible(find.text('沿用上次'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    final remember = tester.widget<Text>(find.text('沿用上次'));
    final fixed = tester.widget<Text>(find.text('固定默认'));
    expect(remember.style?.fontWeight, FontWeight.w600);
    expect(fixed.style?.fontWeight, FontWeight.w400);
    expect(find.textContaining('当前聊天在用 · DeepSeek'), findsOneWidget);
    expect(find.text('我的模型'), findsNothing);
    await _shot(tester, shotKey, 'model-merge-remember.png');

    // 选模型弹窗：无假「不想思考」，档位只认引擎给的
    await tester.tap(find.textContaining('当前聊天在用'));
    await tester.pumpAndSettle();
    expect(find.text('选择模型'), findsOneWidget);
    expect(find.textContaining('不想思考'), findsNothing);
    expect(find.textContaining('跟随默认'), findsWidgets);
    await tester.ensureVisible(find.text('保存').last);
    await tester.pumpAndSettle();
    await _shot(tester, shotKey, 'model-merge-pick.png');
    await tester.runAsync(() async {
      await tester.tap(find.text('保存').last);
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('换好了', skipOffstage: false), findsOneWidget);

    // 高级区：DeepSeek 单一存储副标题，常用服务单一清单
    await tester.scrollUntilVisible(find.text('高级：更多服务与登录'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('高级：更多服务与登录'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('已填好（在上方选模型里）'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已填好（在上方选模型里）'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('常用服务'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('OpenRouter'), findsWidgets);
    for (final term in ['渠道', 'API Key']) {
      expect(find.textContaining(term), findsNothing, reason: '高级区不露「$term」');
    }
    ScaffoldMessenger.of(tester.element(find.byType(ModelPage)))
        .clearSnackBars();
    await tester.pump(const Duration(seconds: 5));
    await _shot(tester, shotKey, 'model-merge-advanced.png');
    // 保存后的后台重载可能在假时钟里留 15 秒请求超时，推几轮让它落定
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
    await tester.scrollUntilVisible(find.text('固定默认'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));

    // 当前是沿用上次，切固定默认失败 → 回滚高亮 + 明说没改成
    _failDefault = true;
    await tester.runAsync(() async {
      await tester.tap(find.text('固定默认'));
      await Future.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没改成，还是原来的'), findsOneWidget);
    final remember = tester.widget<Text>(find.text('沿用上次'));
    expect(remember.style?.fontWeight, FontWeight.w600);
    _failDefault = false;

    // 换模型失败 → 不报「换好了」（先等上一条提示过期，免得排队）
    ScaffoldMessenger.of(tester.element(find.byType(ModelPage)))
        .clearSnackBars();
    await tester.pump(const Duration(seconds: 5));
    _failSetModel = true;
    await tester.tap(find.textContaining('当前聊天在用'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存').last);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('保存').last);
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
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('没换成，还用原来的', skipOffstage: false), findsOneWidget);
    expect(find.text('换好了'), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
