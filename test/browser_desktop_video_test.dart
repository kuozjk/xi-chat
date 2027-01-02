import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/browser/web_reader.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/media_attachments.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的
/// screenshots-browser-desktop-video（渲染图，非真机）。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-browser-desktop-video/$name.png'));
}

Widget _app(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK', fontFamilyFallback: ['DejaVuSans'])),
      home: child,
    );

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('xicore_browser2_');
    XiPaths.dirOverride = dir.path;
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
    final dejavu = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
    if (await dejavu.exists()) {
      final l = FontLoader('DejaVuSans');
      l.addFont(
          Future.value(ByteData.sublistView(await dejavu.readAsBytes())));
      await l.load();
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

  test('视频时间标签', () {
    expect(videoTimeLabel(0), '0:00');
    expect(videoTimeLabel(65000), '1:05');
    expect(videoTimeLabel(600000), '10:00');
  });

  testWidgets('浏览器：多标签切换不丢、菜单有电脑版和查找', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(BrowserPage(
      webViewEnabled: false,
      searcher: (q) async => [
        WebSearchResult(
            title: '$q 的结果', url: 'https://example.com/$q', snippet: '摘要'),
      ],
      reader: (uri) async =>
          WebPageText(title: '页面', url: uri.toString(), text: '正文内容在这里。'),
    )));
    await tester.pumpAndSettle();
    expect(find.text('新标签页'), findsWidgets);
    expect(find.text('查资料、看网页'), findsOneWidget);

    // 第一个标签搜英语
    await tester.enterText(find.byType(TextField).first, '英语');
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('英语 的结果'), findsOneWidget);

    // 新开标签搜飞行，第一个标签还在
    await tester.tap(find.byTooltip('新标签页').first);
    await tester.pumpAndSettle();
    expect(find.text('查资料、看网页'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '飞行');
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('飞行 的结果'), findsOneWidget);
    await _shot(tester, 'browser-tabs');

    // 切回第一个标签，结果没丢
    await tester.tap(find.text('搜索：英语'));
    await tester.pumpAndSettle();
    expect(find.text('英语 的结果'), findsOneWidget);

    // 先打开一个结果页（没网页时电脑版/查找/缩放禁用，不假装生效）
    await tester.tap(find.text('英语 的结果'));
    await tester.pumpAndSettle();
    // 菜单：电脑版网页 / 页内查找 / 缩放
    await tester.tap(find.byTooltip('浏览器菜单'));
    await tester.pumpAndSettle();
    expect(find.text('电脑版网页'), findsOneWidget);
    expect(find.text('页内查找'), findsOneWidget);
    expect(find.textContaining('放大'), findsOneWidget);
    await _shot(tester, 'browser-menu');
    await tester.tap(find.text('页内查找'));
    await tester.pumpAndSettle();
    expect(find.text('在这一页里找'), findsOneWidget);
    expect(find.text('0 处'), findsOneWidget);
  });

  testWidgets('动态：图片直接看、视频内嵌播放不是文件卡', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(Scaffold(
      backgroundColor: const Color(0xFF071826),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            Text('动态',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: Colors.white)),
            SizedBox(height: 12),
            Text('今天去海边了，风好大。',
                style: TextStyle(color: Colors.white, fontSize: 15)),
            MediaAttachments(attachments: [
              {
                'id': 'v1',
                'name': '海边.mp4',
                'mime': 'video/mp4',
                'kind': 'video',
                'dur': 65,
                'size': 5242880,
              },
            ]),
            SizedBox(height: 16),
            Text('还有一张照片。',
                style: TextStyle(color: Colors.white, fontSize: 15)),
            MediaAttachments(attachments: [
              {
                'id': 'i1',
                'name': '海.jpg',
                'mime': 'image/jpeg',
                'kind': 'image',
              },
            ]),
          ],
        ),
      ),
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(InlineVideo), findsOneWidget);
    expect(find.textContaining('下载后看'), findsNothing);
    expect(find.text('海边.mp4'), findsNothing);
    expect(find.text('0:00 / 1:05'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
    await _shot(tester, 'moments-inline-video');
  });
}
