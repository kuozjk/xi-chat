// ignore_for_file: unnecessary_overrides
// 假项批次第3路渲染截图：UPDATE_GOLDENS=1 flutter test --update-goldens 本文件
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-fake-fix-20261231/$name.png'));
}

ThemeData _theme() {
  final base = xiTheme(true);
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
    dialogTheme: base.dialogTheme.copyWith(
      titleTextStyle:
          base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
      contentTextStyle: base.dialogTheme.contentTextStyle
          ?.copyWith(fontFamily: 'NotoSansCJK'),
    ),
  );
}

void main() {
  HttpServer? server;
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_fakefix_shot').path;
    CharacterStore.I.resetForTest([
      CharacterProfile(
        id: 'char-a',
        templateId: 'gentle',
        name: '阿澜',
        callUser: '哥',
        selfCall: '我',
        personaText: '定位：温柔陪伴，像熟悉的朋友一样自然相处\n说话：简短自然，先接住情绪',
        voiceId: 'deepseek',
        sessionIds: const ['sess-1'],
        activeSessionId: 'sess-1',
      ),
    ], 'char-a');
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('第一次一起把页面一张张看完，子页也不能落下。',
        characterId: 'char-a');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      final path = req.uri.path;
      await utf8.decoder.bind(req).join();
      void json(Object data) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(data));
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      switch (path) {
        case '/api/login':
          req.response.headers.set('set-cookie', 'xi=test; Path=/');
          json({'ok': true});
        case '/api/session':
          json({'ok': true, 'sessionId': 'sess-1'});
        case '/api/history':
          json({
            'ok': true,
            'sessionId': 'sess-1',
            'hasMore': true,
            'nextBefore': now - 86400000,
            'messages': [
              {'id': 'h1', 'role': 'user', 'text': '明天想喝咖啡提提神', 'time': now - 7200000},
              {'id': 'h2', 'role': 'assistant', 'text': '好呀，热美式还是拿铁？我陪你慢慢喝。', 'time': now - 7100000},
              {'id': 'h3', 'role': 'user', 'text': '先把英语单词背完再说', 'time': now - 3600000},
              {'id': 'h4', 'role': 'assistant', 'text': '咖啡先欠着，背完我提醒你。', 'time': now - 3500000},
            ],
          });
        case '/api/events':
          req.response.headers.contentType =
              ContentType('text', 'event-stream');
          req.response.write(': hi\n\n');
          await req.response.flush();
          return;
        case '/api/goal':
          json({'ok': true, 'goal': null, 'available': false});
        case '/api/approvals':
          json({'ok': true, 'items': const [], 'autoAllow': false});
        case '/api/queue':
          json({'ok': true, 'items': const []});
        case '/api/plan':
          json({'ok': true, 'active': false});
        case '/api/permission':
          json({'ok': true, 'current': ''});
        case '/api/memory':
          json({'ok': true, 'items': const []});
        case '/api/moments':
          req.response.statusCode = 404;
          json({'ok': false, 'error': 'not found'});
        default:
          json({'ok': true});
      }
      await req.response.close();
    });
    await XiApi.I.login('1234');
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
  tearDownAll(() async {
    XiApi.debugSetBaseForTest(null);
    await server?.close(force: true);
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: _theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('moments-delete screenshot', (tester) async {
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    await tester.runAsync(() => MomentsCache.save('char-a', [
      {
        'id': 'm1',
        'by': 'me',
        'text': '晚自习后想吃热乎的面，顺便把错题整理完。',
        'time': DateTime.now().millisecondsSinceEpoch - 3600000,
        'characterId': 'char-a',
        'comments': [
          {'id': 'mc1', 'by': 'xi', 'text': '那我陪你一起整理', 'time': 2}
        ],
      },
      {
        'id': 'm2',
        'by': 'xi',
        'text': '今天去看了海，风把头发吹得乱七八糟。',
        'time': DateTime.now().millisecondsSinceEpoch - 7200000,
        'characterId': 'char-a',
        'comments': <dynamic>[],
      },
    ]));
    await pumpPage(tester, const HomePage());
    await tester.tap(find.text('动态').last);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('这条动态的操作'), findsWidgets);
    await tester.tap(find.byTooltip('这条动态的操作').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('删掉这条动态'), findsOneWidget);
    await tester.tap(find.text('删掉这条动态'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('删掉这条动态？'), findsOneWidget);
    await _shot(tester, 'moments-delete');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('chat-search screenshot', (tester) async {
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    await tester.runAsync(() => XiApi.I.login('1234'));
    await pumpPage(tester, const ChatPage());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('搜聊天记录'), findsOneWidget);
    await tester.tap(find.byTooltip('搜聊天记录'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(find.byType(TextField).last, '咖啡');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('共 2 处命中'), findsOneWidget);
    await _shot(tester, 'chat-search');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('persona-edit screenshot', (tester) async {
    await pumpPage(tester, const PersonaPage());
    expect(find.text('名字、称呼和声音'), findsOneWidget);
    await _shot(tester, 'persona-edit');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('our-days-edit screenshot', (tester) async {
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    await pumpPage(tester, const OurDaysPage());
    expect(find.byTooltip('改这条回忆'), findsWidgets);
    await tester.tap(find.byTooltip('改这条回忆').first);
    await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('改这条回忆'), findsOneWidget);
    await _shot(tester, 'our-days-edit');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
