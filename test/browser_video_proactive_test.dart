import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/browser/web_reader.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的
/// screenshots-browser-video-proactive（渲染图，非真机）。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-browser-video-proactive/$name.png'));
}

Widget _app(Widget child) => MaterialApp(
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true)
              .textTheme
              .apply(fontFamily: 'DejaVuSans', fontFamilyFallback: ['NotoSansCJK'])),
      home: child,
    );

void main() {
  late Directory dir;

  setUpAll(() async {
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
    // 数字/网址/引号也要有字形，不然截图成方框
    for (final name in ['DejaVuSans', 'sans-serif']) {
      final f = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
      if (await f.exists()) {
        final l = FontLoader(name);
        l.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
        await l.load();
      }
    }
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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_browser_');
    XiPaths.dirOverride = dir.path;
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('网址/搜索词分清，危险协议不放行', () {
    expect(normalizeWebInput('example.com/a')?.toString(),
        'https://example.com/a');
    expect(normalizeWebInput('https://a.b/c')?.host, 'a.b');
    expect(normalizeWebInput('怎么学英语'), isNull);
    expect(isSearchInput('怎么学英语'), isTrue);
    expect(normalizeWebInput('file:///etc/passwd'), isNull);
    expect(isSearchInput(''), isFalse);
  });

  test('搜索结果解析：标题/链接/摘要，跳转链接还原', () {
    const html = '''
      <div class="result">
        <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Flearn&amp;rut=x">学英语的方法</a>
        <a class="result__snippet" href="#">每天听读二十分钟，坚持最重要。</a>
      </div>
      <div class="result">
        <a class="result__a" href="https://news.example.org/a">另一条</a>
        <a class="result__snippet" href="#">摘要二</a>
      </div>''';
    final r = parseSearchResults(html);
    expect(r.length, 2);
    expect(r.first.title, '学英语的方法');
    expect(r.first.url, 'https://example.com/learn');
    expect(r.first.snippet, contains('坚持'));
    expect(parseSearchResults('<p>没有结果</p>'), isEmpty);
  });

  test('正文提取：优先 article，去脚本，带出处分享', () {
    const html = '''
      <html><head><title>标题页</title><script>evil()</script></head>
      <body><nav>导航很多字导航很多字</nav>
      <article><h1>正文标题</h1><p>第一段内容，讲清楚一件事。</p>
      <p>第二段内容，继续说明细节和例子，让正文足够长足够长足够长。</p></article>
      </body></html>''';
    final page = extractReadable(html, 'https://example.com/a');
    expect(page.title, '标题页');
    expect(page.text, contains('第一段内容'));
    expect(page.text, isNot(contains('evil')));
    expect(page.toShareText(), contains('https://example.com/a'));
    expect(page.toShareText(), contains('帮我看看这个网页'));
  });

  testWidgets('浏览器：搜索→结果→阅读模式→发给角色回填', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? sent;
    await tester.pumpWidget(_app(BrowserPage(
      webViewEnabled: false,
      searcher: (q) async => const [
        WebSearchResult(
            title: '学英语的方法',
            url: 'https://example.com/learn',
            snippet: '每天听读二十分钟，坚持最重要。'),
        WebSearchResult(
            title: '英语听力练习',
            url: 'https://example.com/listen',
            snippet: '从慢速材料开始，逐步提速。'),
      ],
      reader: (uri) async => WebPageText(
        title: '学英语的方法',
        url: uri.toString(),
        text: '每天听读二十分钟。\n先听懂大意，再跟读模仿，最后复述。坚持一个月就能感到变化。',
      ),
      onSendToCharacter: (t) => sent = t,
    )));
    await tester.pumpAndSettle();
    expect(find.text('查资料、看网页'), findsOneWidget);
    await _shot(tester, 'browser-home');

    await tester.enterText(find.byType(TextField), '怎么学英语');
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('学英语的方法'), findsOneWidget);
    expect(find.text('找到 2 条，点一条打开'), findsOneWidget);
    await _shot(tester, 'browser-search');

    await tester.tap(find.text('学英语的方法'));
    await tester.pumpAndSettle();
    expect(find.text('阅读模式'), findsOneWidget);
    expect(find.textContaining('每天听读二十分钟'), findsWidgets);
    await _shot(tester, 'browser-reader');

    await tester.tap(find.text('发给角色看'));
    await tester.pumpAndSettle();
    expect(sent, isNotNull);
    expect(sent, contains('https://example.com/learn'));
    expect(sent, contains('每天听读二十分钟'));
  });

  testWidgets('长期主动：陪跑/学习/陪看开关都在关心页', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async => null);
    await tester.pumpWidget(_app(const LifeAssistantPage()));
    await tester.pump(const Duration(milliseconds: 300));
    // 滚到主动关心区
    for (var i = 0; i < 6 && find.text('长期陪跑').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('长期主动'), findsOneWidget);
    expect(find.text('长期陪跑'), findsOneWidget);
    expect(find.text('自主学习'), findsOneWidget);
    expect(find.text('陪看提建议'), findsOneWidget);
    await _shot(tester, 'long-term-proactive');
  });

  testWidgets('浏览器：搜不到如实报错，可重试', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(BrowserPage(
      webViewEnabled: false,
      searcher: (q) async => throw const FormatException('没搜到结果，换个说法试试'),
    )));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '不存在的东西');
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('没搜到结果，换个说法试试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
