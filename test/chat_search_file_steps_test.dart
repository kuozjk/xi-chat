import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-next-batch，
/// 平时跳过像素对比（同 golden_helper 的约定）。
Future<void> shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-next-batch/$name.png'));
}

ThemeData testTheme() {
  final theme = xiTheme(true);
  return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
}

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_search').path;
    await SessionCache.save(CharacterStore.I.profile.id, [
      {
        'sessionId': 's1',
        'title': '晚自习后聊聊',
        'preview': '今天复习得怎么样？',
        'updatedAt': DateTime(2026, 12, 30, 20, 18).millisecondsSinceEpoch
      },
      {
        'sessionId': 's2',
        'title': '周末计划',
        'preview': '想去看海吗',
        'updatedAt':
            DateTime(2026, 12, 30, 20, 18).millisecondsSinceEpoch - 3600000
      },
    ]);
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(
          Future.value(ByteData.sublistView(await f.readAsBytes())));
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

  group('搜索匹配（名字 + 最近说的话）', () {
    final item = {'title': '周末计划', 'preview': '想去看海吗'};
    test('搜名字能中', () => expect(chatSearchMatches(item, '周末'), isTrue));
    test('搜最近说的话能中（不只标题）',
        () => expect(chatSearchMatches(item, '看海'), isTrue));
    test('lastText 字段也能中', () {
      expect(chatSearchMatches({'title': 'a', 'lastText': 'Hello'}, 'hello'),
          isTrue);
    });
    test('没中就是没中', () => expect(chatSearchMatches(item, '爬山'), isFalse));
    test('空词全显示', () => expect(chatSearchMatches(item, '  '), isTrue));
  });

  group('工具步骤状态不假报完成', () {
    Map<String, dynamic> step(bool done, bool ok) =>
        {'name': 'x', 'done': done, 'ok': ok};
    test('全成功才写已完成', () {
      final s = toolStepsSummary([step(true, true), step(true, true)],
          active: false);
      expect(s.title, '处理完了');
      expect(s.sub, contains('已完成'));
    });
    test('有失败不写已完成', () {
      final s = toolStepsSummary([step(true, true), step(true, false)],
          active: false);
      expect(s.title, contains('没成'));
      expect(s.sub, isNot(contains('已完成')));
      expect(s.failed, 1);
    });
    test('没跑完不写已完成', () {
      final s = toolStepsSummary([step(true, true), step(false, true)],
          active: false);
      expect(s.title, '处理停下了');
      expect(s.sub, contains('没跑完'));
      expect(s.sub, isNot(contains('已完成')));
    });
    test('进行中写第几步', () {
      final s = toolStepsSummary([step(true, true), step(false, true)],
          active: true, currentLabel: '查资料');
      expect(s.title, '正在帮你处理');
      expect(s.sub, contains('第 2/2 步'));
    });
  });

  group('文件能不能直接看', () {
    test('文本类可预览', () {
      expect(isPreviewableTextFile('计划.md', 'text/markdown'), isTrue);
      expect(isPreviewableTextFile('a.txt', ''), isTrue);
      expect(isPreviewableTextFile('data', 'application/json'), isTrue);
    });
    test('压缩包/文档不可预览', () {
      expect(isPreviewableTextFile('a.zip', 'application/zip'), isFalse);
      expect(isPreviewableTextFile('a.pdf', 'application/pdf'), isFalse);
    });
    test('大小说法', () {
      expect(fileSizeLabel(512), '512 B');
      expect(fileSizeLabel(2048), '2.0 KB');
      expect(fileSizeLabel(null), '');
    });
  });

  testWidgets('搜索：按最近说的话过滤，取消后恢复全部', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: testTheme(),
          home: const HomePage()));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('晚自习后聊聊'), findsOneWidget);
    expect(find.text('周末计划'), findsOneWidget);

    await tester.tap(find.text('搜聊天名字或最近说的话…'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('能搜聊天名字和最近说的一句话'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '看海');
    await tester.pump(const Duration(milliseconds: 300));
    // 标题里没有「看海」，是最近说的话命中的
    expect(find.text('周末计划'), findsOneWidget);
    expect(find.text('晚自习后聊聊'), findsNothing);
    await shot(tester, 'search-by-recent-message');

    await tester.tap(find.text('取消'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('晚自习后聊聊'), findsOneWidget);
    expect(find.text('周末计划'), findsOneWidget);
    expect(find.text('能搜聊天名字和最近说的一句话'), findsNothing);

    // 搜不到有明确说法，也能一键看全部
    await tester.tap(find.text('搜聊天名字或最近说的话…'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, '不存在的词xyz');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('没搜到「不存在的词xyz」'), findsOneWidget);
    await tester.tap(find.text('取消搜索，看全部'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('周末计划'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('步骤卡：失败如实写，只有一个入口', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: GlassRoot(
          child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              ToolStepsCard(
                steps: [
                  {'name': 'a', 'done': true, 'ok': true},
                  {'name': 'b', 'done': true, 'ok': false},
                ],
                active: false,
                onTap: () => taps++,
              ),
              ToolStepsCard(
                steps: [
                  {'name': 'a', 'done': true, 'ok': true},
                  {'name': 'b', 'done': false, 'ok': true},
                ],
                active: false,
                onTap: () => taps++,
              ),
              ToolStepsCard(
                steps: [
                  {'name': 'a', 'done': true, 'ok': true},
                ],
                active: false,
                onTap: () => taps++,
              ),
            ],
          ),
        ),
      )),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('处理完了，有 1 步没成'), findsOneWidget);
    expect(find.text('处理停下了'), findsOneWidget);
    expect(find.text('共 2 步 · 已完成'), findsNothing);
    // 展开/看过程已去重：卡片上不再有第二个入口文案
    expect(find.text('看过程'), findsNothing);
    await shot(tester, 'tool-steps-failed');
    await tester.tap(find.text('处理完了，有 1 步没成'));
    expect(taps, 1);
  });

  testWidgets('文件点开：文本直接看，还能下载', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    String? savedName;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: ChatFilePreviewPage(
        attachment: const {
          'id': 'f1',
          'name': '复习计划.md',
          'mime': 'text/markdown',
          'size': 2048,
        },
        loader: (id) async => utf8.encode('复习计划\n\n第一天：英语单词\n第二天：数学错题'),
        saver: (name, mime, bytes) async {
          savedName = name;
          return true;
        },
      ),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('第一天：英语单词'), findsOneWidget);
    expect(find.text('下载到手机'), findsOneWidget);
    await shot(tester, 'file-preview-text');
    await tester.tap(find.text('下载到手机'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(savedName, '复习计划.md');
    expect(find.text('存好了：复习计划.md'), findsOneWidget);
  });

  testWidgets('文件点开：不能直接看的说清原因，不露术语', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: ChatFilePreviewPage(
        attachment: const {
          'id': 'f2',
          'name': '资料包.zip',
          'mime': 'application/zip',
        },
        loader: (id) async => throw StateError('不该在预览时下载'),
        saver: (name, mime, bytes) async => true,
      ),
    ));
    for (var i = 0; i < 40 && find.text('用其他应用打开').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text('这个文件没法在应用里直接看，点下面用其他应用打开，或下载到手机。'), findsOneWidget);
    expect(find.text('用其他应用打开'), findsOneWidget);
    expect(find.textContaining('application/zip'), findsNothing);
    expect(find.text('下载到手机'), findsOneWidget);
    await shot(tester, 'file-download-only');
  });

  testWidgets('文件点开：太旧的文件说清打不开', (tester) async {
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: const ChatFilePreviewPage(
        attachment: {'name': '旧文件.txt', 'mime': 'text/plain'},
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('这个文件太旧了，现在打不开，也下载不了。'), findsOneWidget);
    expect(find.text('下载到手机'), findsNothing);
  });
}
