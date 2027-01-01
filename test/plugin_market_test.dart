// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/plugin_market_page.dart';
import 'package:xi_chat/pages/plugins_page.dart';
import 'package:xi_chat/plugins/plugins_cache.dart';
import 'package:xi_chat/plugins/plugin_catalog.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

Map<String, dynamic> _bundle(String name,
        {bool installed = false,
        bool enabled = false,
        bool official = false,
        bool core = false,
        bool removable = false,
        String version = '',
        String description = '',
        String category = '',
        String author = '',
        double? rating,
        int? downloads,
        List<String> tags = const []}) =>
    {
      'name': name,
      'installed': installed,
      'enabled': enabled,
      'official': official,
      'protectedCore': core,
      'removable': removable,
      'version': version,
      'description': description,
      'category': category,
      'author': author,
      'rating': rating,
      'downloads': downloads,
      'tags': tags,
    };

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    PluginCatalog.debugFetcher = (_) async => [
          {
            'name': '翻译官',
            'title': '翻译官',
            'description': '中英互译',
            'category': '效率',
            'rating': 4.6,
            'downloads': 8000,
            'source': 'npm · GitHub',
            'stars': 128,
            'installSpec': '翻译官@1.0',
            'installed': false,
            'enabled': false,
            'official': true,
            'removable': false,
          },
          {
            'name': '记账本',
            'title': '记账本',
            'description': '随手记一笔',
            'category': '生活',
            'rating': 4.8,
            'downloads': 12000,
            'source': 'npm',
            'installSpec': '记账本@1.0',
            'installed': false,
            'enabled': false,
            'official': false,
            'removable': false,
          },
        ];
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_market').path;
    await PluginsCache.save(plugins: [
      _bundle('xiaoxi-unify',
          installed: true, enabled: true, official: true, core: true),
      _bundle('天气助手',
          installed: true, enabled: true, removable: true, version: '2.1'),
      _bundle('记账本',
          version: '1.0',
          description: '随手记一笔',
          category: '生活',
          author: '测试作者',
          rating: 4.8,
          downloads: 12000,
          tags: ['记账']),
    ], skills: const []);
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
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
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

  testWidgets('market offline shows cache, install disabled', (tester) async {
    await pump(tester, const PluginMarketPage());
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('插件市场'), findsOneWidget);
    expect(find.text('可安装 2 · 已安装 2'), findsOneWidget);
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('记账本'), findsWidgets);
    expect(find.textContaining('随手记一笔'), findsWidgets);
    // 离线安装按钮压暗不可点（TidePillButton onTap 为 null）
    final installBtn =
        find.ancestor(of: find.text('安装'), matching: find.byType(Opacity));
    expect(installBtn, findsWidgets);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/plugin-market-offline.png');
    // 筛选：可安装只剩记账本
    await tester.tap(find.text('可安装 2'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('天气助手'), findsNothing);
    expect(find.text('记账本'), findsWidgets);
    // 搜索无结果给下一步
    await tester.enterText(find.byType(TextField), '不存在的');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没找到'), findsOneWidget);
  });

  testWidgets('market online install flips state, entry from plugins page',
      (tester) async {
    HttpServer? server;
    var installed = false;
    var installBody = '';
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
              _bundle('xiaoxi-unify',
                  installed: true, enabled: true, official: true, core: true),
              _bundle('记账本',
                  installed: installed,
                  enabled: installed,
                  removable: installed,
                  version: '1.0',
                  description: '随手记一笔',
                  category: '生活',
                  rating: 4.8,
                  downloads: 12000),
              _bundle('翻译官',
                  official: true,
                  description: '中英互译',
                  category: '效率',
                  rating: 4.6,
                  downloads: 8000),
            ],
          }));
        } else if (req.uri.path == '/api/plugins/recovery') {
          req.response.write(jsonEncode({'ok': true, 'pending': null}));
        } else if (req.uri.path == '/api/skills') {
          req.response.write(jsonEncode({'ok': true, 'items': []}));
        } else if (req.uri.path == '/api/plugins/install') {
          installBody = body;
          installed = true;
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

    // 从插件页入口进市场
    await pump(tester, const PluginsPage());
    expect(find.text('插件市场'), findsOneWidget);
    expect(find.textContaining('有 2 个可以安装'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/plugins-with-market.png');
    await tester.runAsync(() async {
      await tester.tap(find.text('插件市场'));
      await Future.delayed(const Duration(milliseconds: 1400));
    });
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('可安装 2 · 已安装 1'), findsOneWidget);
    expect(find.text('翻译官'), findsWidgets);
    expect(find.text('为你推荐'), findsOneWidget);
    expect(find.textContaining('生活'), findsWidgets);
    expect(find.textContaining('4.8'), findsWidgets);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/plugin-market.png');

    // 点记账本的安装 -> 确认 -> 真发请求 -> 状态翻成已安装
    await tester.runAsync(() async {
      await tester.ensureVisible(find.text('安装').at(1));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('安装').at(1)); // 记账本（翻译官在前）
      await Future.delayed(const Duration(milliseconds: 500));
    });
    for (var i = 0; i < 40 && find.text('安装「记账本」？先看清风险').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('安装「记账本」？先看清风险'), findsOneWidget);
    expect(find.textContaining('能读到你的全部数据'), findsOneWidget);
    // 没勾知情项时确认安装点不动
    await tester.tap(find.text('确认安装'));
    for (var i = 0; i < 40 && find.text('安装「记账本」？先看清风险').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('安装「记账本」？先看清风险'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await tester.tap(find.text('确认安装'));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    for (var i = 0; i < 40 && !installBody.contains('记账本'); i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(installBody, contains('记账本'));
    for (var i = 0; i < 40 && find.text('可安装 1 · 已安装 2').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.drag(find.byType(ListView).first, const Offset(0, 1200), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('可安装 1 · 已安装 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
  });

  test('catalog merge keeps npm install spec and github stars', () {
    final merged = PluginCatalog.merge([
      {
        'name': 'demo-plugin',
        'repository': 'https://github.com/acme/demo-plugin.git',
        'installSpec': 'demo-plugin@1.2.3',
        'source': 'npm',
      }
    ], [
      {
        'name': 'demo-plugin',
        'repository': 'https://github.com/acme/demo-plugin',
        'stars': 42,
        'source': 'GitHub',
      },
      {
        'name': 'gh-only',
        'repository': 'https://github.com/acme/gh-only',
        'stars': 7
      },
    ]);
    expect(merged.length, 2);
    expect(merged.first['installSpec'], 'demo-plugin@1.2.3');
    expect(merged.first['stars'], 42);
    expect(PluginCatalog.categoryOf('voice tts plugin'), '媒体与语音');
  });
}
