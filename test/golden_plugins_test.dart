// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/plugins_page.dart';
import 'package:xi_chat/plugins/plugins_cache.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_plugins').path;
    await PluginsCache.save(
      plugins: [
        {
          'name': 'xiaoxi-unify',
          'enabled': true,
          'installed': true,
          'official': true,
          'version': '1.0.0',
          'protectedCore': true
        },
        {
          'name': '天气助手',
          'enabled': true,
          'installed': true,
          'official': false,
          'version': '2.1',
          'protectedCore': false
        },
        {
          'name': '旧插件',
          'enabled': false,
          'installed': true,
          'official': false,
          'version': '',
          'protectedCore': false
        },
      ],
      skills: [
        {
          'name': '查资料',
          'description': '联网查最新信息',
          'whenToUse': '问到最近发生的事时'
        },
        {'name': '写总结', 'description': '把长文缩成要点', 'whenToUse': ''},
      ],
    );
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
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const PluginsPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('plugins offline shows cache, no spinner', (tester) async {
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('插件开着 2/3 · 技能 2 个'), findsOneWidget);
    expect(find.text('天气助手'), findsOneWidget);
    expect(find.text('查资料'), findsOneWidget);
    expect(find.textContaining('核心组件，不能关'), findsOneWidget);
    // 什么时候用只在详情里，列表不重复
    expect(find.textContaining('问到最近发生的事时'), findsNothing);
    // 离线开关压暗不可点
    for (final s in tester.widgetList<Switch>(find.byType(Switch))) {
      expect(s.onChanged, isNull);
    }
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/plugins-offline.png');
  });

  testWidgets('plugins online, skill dialog and toggle', (tester) async {
    HttpServer? server;
    var toggled = '';
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        final body = await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/plugins') {
          req.response.write(jsonEncode({
            'ok': true,
            'items': [
              {
                'name': 'xiaoxi-unify',
                'enabled': true,
                'installed': true,
                'official': true,
                'version': '1.0.0',
                'protectedCore': true
              },
              {
                'name': '天气助手',
                'enabled': true,
                'installed': true,
                'official': false,
                'version': '2.1',
                'protectedCore': false
              },
            ],
          }));
        } else if (req.uri.path == '/api/skills') {
          req.response.write(jsonEncode({
            'ok': true,
            'items': [
              {
                'name': '查资料',
                'description': '联网查最新信息',
                'whenToUse': '问到最近发生的事时'
              },
            ],
          }));
        } else if (req.uri.path == '/api/plugins/toggle') {
          toggled = body;
          req.response.write(jsonEncode({'ok': true}));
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

    await pump(tester);
    expect(find.text('已连接'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('查资料'));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('什么时候用：问到最近发生的事时'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/plugins-skill.png');
    await tester.tap(find.text('知道了'));
    await tester.pump(const Duration(milliseconds: 300));
    // 在线开关可点，关掉天气助手真发请求
    await tester.runAsync(() async {
      await tester.tap(find.byType(Switch).at(1));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(toggled, contains('天气助手'));
    expect(toggled, contains('false'));
  });
}
