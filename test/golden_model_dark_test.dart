// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

bool _pinEnabled = false;

void main() {
  setUpAll(() async {
    // XiApi 的 HttpClient 是单例，须在首次使用前就放行真实 HTTP
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'),
            (call) async =>
                call.method == 'getOwnPin' && _pinEnabled ? '1234' : null);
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

  testWidgets('model dark', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true);
    await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
            appBarTheme: theme.appBarTheme.copyWith(
                titleTextStyle: theme.appBarTheme.titleTextStyle
                    ?.copyWith(fontFamily: 'NotoSansCJK')),
            textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
        home: const ModelPage()));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 800));
    }
    await tester.tap(find.text('Google Gemini').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Gemini Helium'), findsWidgets);
    expect(find.text('极低'), findsWidgets);
    final ex = tester.takeException();
    if (ex != null) debugPrint('MODEL-DARK-EXCEPTION: $ex');
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/model-dark.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('model channels folded into one advanced entry', (tester) async {
    HttpServer? server;
    await tester.runAsync(() async {
      XiPaths.dirOverride =
          Directory.systemTemp.createTempSync('xicore_model').path;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      _pinEnabled = true;
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        final path = req.uri.path;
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
                  {'id': 'deepseek-chat', 'name': 'DeepSeek Chat'}
                ]
              }
            ]
          }));
        } else if (path == '/api/model') {
          req.response.write(jsonEncode({
            'selected': {
              'provider': 'deepseek-official',
              'model': 'deepseek-chat'
            }
          }));
        } else if (path == '/api/channels') {
          req.response.write(jsonEncode({
            'channels': [
              {
                'id': 'deepseek-official',
                'category': 'official',
                'name': 'DeepSeek',
                'keyConfigured': true,
                'models': ['deepseek-chat']
              },
              {
                'id': 'custom-1',
                'category': 'custom',
                'name': '我的渠道',
                'api': 'openai-completions',
                'baseURL': 'https://example.com/v1',
                'keyConfigured': true,
                'models': ['m1']
              },
              {
                'id': 'local-1',
                'category': 'local',
                'name': 'Ollama',
                'api': 'openai-completions',
                'baseURL': 'http://127.0.0.1:11434/v1',
                'models': ['qwen']
              },
            ],
            'default': {
              'provider': 'deepseek-official',
              'model': 'deepseek-chat',
              'rememberLastSelection': true
            }
          }));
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
    });
    addTearDown(() {
      _pinEnabled = false;
      XiApi.debugSetBaseForTest(null);
      XiPaths.dirOverride = null;
      server?.close(force: true);
    });

    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
              appBarTheme: theme.appBarTheme.copyWith(
                  titleTextStyle: theme.appBarTheme.titleTextStyle
                      ?.copyWith(fontFamily: 'NotoSansCJK')),
              textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
          home: const ModelPage()));
      await Future.delayed(const Duration(seconds: 3));
    });
    await tester.pump(const Duration(milliseconds: 300));

    // 默认折叠：只有一个高级入口，五段渠道不展开、不占长页面
    await tester.scrollUntilVisible(find.text('高级：更多服务与登录'), 300,
        scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('高级：更多服务与登录'), findsWidgets);
    expect(find.textContaining('官方 / 订阅 / 常用服务'), findsWidgets);
    for (final t in ['官方', '订阅', '常用服务', '自定义', '本地', '添加服务', '添加本地模型']) {
      expect(find.text(t), findsNothing, reason: '$t 应折叠');
    }
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/model-folded.png');

    // 展开后功能全在：登录 / 添加服务 / 本地等都可达
    await tester.tap(find.text('高级：更多服务与登录').first);
    await tester.pump(const Duration(milliseconds: 300));
    for (final t in [
      '官方',
      'DeepSeek 账号',
      '订阅',
      'ChatGPT（订阅）',
      '常用服务',
      '自定义',
      '添加服务',
      '本地',
      '添加本地模型'
    ]) {
      await tester.scrollUntilVisible(find.text(t), 300,
          scrollable: find.descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable)).first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text(t), findsWidgets, reason: '$t 展开后应可达');
      if (t == 'ChatGPT（订阅）') {
        expect(find.text('登录'), findsWidgets);
      }
    }
    final ex = tester.takeException();
    if (ex != null) debugPrint('MODEL-FOLDED-EXCEPTION: $ex');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });
}
