// ignore_for_file: unnecessary_overrides
// 假项批次第3路：动态删/改/删评论、聊天内搜索、人设改名、我们的日子编辑删除，
// 以及半真：记忆离线改删不复活、动态离线不丢附件、保存验落盘。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/our_days/memory_sync.dart';
import 'package:xi_chat/our_days/our_days_cache.dart';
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

CharacterProfile _char(String id, String name) => CharacterProfile(
      id: id,
      templateId: 'gentle',
      name: name,
      callUser: '你',
      selfCall: '我',
      personaText: '你是{name}，称呼{callUser}',
      voiceId: 'system',
    );

ThemeData _theme() {
  final base = xiTheme(true);
  return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'));
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_fakefix3').path;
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

  HttpServer? failServer;
  setUpAll(() async {
    // 本地假引擎一律快速失败：离线路径不连黑洞端口等超时。
    failServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    failServer!.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      switch (req.uri.path) {
        case '/api/login':
          req.response.headers.set('set-cookie', 'xi=test; Path=/');
          req.response.write(jsonEncode({'ok': true}));
        case '/api/session':
        case '/api/session/new':
          req.response.write(jsonEncode({'ok': true, 'sessionId': 'sess-1'}));
        case '/api/history':
          req.response.write(jsonEncode({
            'ok': true,
            'sessionId': 'sess-1',
            'messages': const [],
            'hasMore': false,
          }));
        case '/api/events':
          req.response.headers.contentType =
              ContentType('text', 'event-stream');
          req.response.write(': hi\n\n');
          await req.response.flush();
          return;
        case '/api/goal':
          req.response
              .write(jsonEncode({'ok': true, 'goal': null, 'available': false}));
        case '/api/approvals':
          req.response.write(
              jsonEncode({'ok': true, 'items': const [], 'autoAllow': false}));
        case '/api/queue':
          req.response.write(jsonEncode({'ok': true, 'items': const []}));
        case '/api/plan':
          req.response.write(jsonEncode({'ok': true, 'active': false}));
        case '/api/permission':
          req.response.write(jsonEncode({'ok': true, 'current': ''}));
        default:
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'ok': false, 'error': 'not found'}));
      }
      await req.response.close();
    });
  });
  tearDownAll(() async => failServer?.close(force: true));

  setUp(() {
    XiApi.debugSetBaseForTest('http://127.0.0.1:${failServer!.port}');
    CharacterStore.I.resetForTest([_char('char-a', '阿澜'), _char('char-b', '小满')],
        'char-a');
  });
  tearDown(() => XiApi.debugSetBaseForTest(null));

  test('动态缓存：附件不丢、离线待删隐藏且角色隔离', () async {
    final ok = await MomentsCache.save('char-a', [
      {
        'id': 'm1',
        'by': 'me',
        'text': '看海',
        'time': 1,
        'characterId': 'char-a',
        'attachments': [
          {'id': 'a1', 'name': '海.jpg', 'mime': 'image/jpeg', 'kind': 'image'}
        ],
        'comments': [
          {'id': 'mc1', 'by': 'xi', 'text': '好看', 'time': 2}
        ],
      },
      {'id': 'm2', 'by': 'xi', 'text': '晚安', 'time': 3, 'characterId': 'char-a'},
    ]);
    expect(ok, isTrue);
    var items = await MomentsCache.load('char-a');
    expect(items.length, 2);
    expect((items.first['attachments'] as List).length, 1,
        reason: '离线重进附件不能丢');
    expect(await MomentsCache.setPendingDelete('char-a', 'm1', true), isTrue);
    items = await MomentsCache.load('char-a');
    expect(items.map((e) => e['id']), ['m2'], reason: '待删动态重进不复活');
    expect(await MomentsCache.pendingDeletes('char-b'), isEmpty,
        reason: '待办按角色隔离');
    // 引擎又把 m1 拉回来时 save 也不能让它复活
    await MomentsCache.save('char-a', [
      {'id': 'm1', 'by': 'me', 'text': '看海', 'time': 1, 'characterId': 'char-a'},
      {'id': 'm2', 'by': 'xi', 'text': '晚安', 'time': 3, 'characterId': 'char-a'},
    ]);
    expect((await MomentsCache.load('char-a')).map((e) => e['id']), ['m2']);
  });

  test('记忆离线改删：记待办不复活，本机验落盘', () async {
    await LocalMemoryStore.load();
    final item =
        await LocalMemoryStore.add('喜欢喝热美式', characterId: 'char-a');
    await OurDaysCache.save('char-a', [
      {'id': 'remote-1', 'text': '喜欢喝热美式', 'at': 1, 'category': '喜好'},
    ]);
    // 离线改：引擎同文副本删不掉 -> 按文字记待办，缓存里立刻消失
    final (localOk, synced) = await MemorySync.edit(
        cid: 'char-a',
        item: {'id': item.id, 'text': '喜欢喝热美式', 'local': true},
        newText: '喜欢喝拿铁',
        includeLegacy: true);
    expect(localOk, isTrue);
    expect(synced, isFalse, reason: '离线不能假报已同步');
    expect(await OurDaysCache.hiddenTextsOf('char-a'), contains('喜欢喝热美式'));
    expect(await OurDaysCache.load('char-a'), isEmpty,
        reason: '旧条在缓存里不复活');
    await LocalMemoryStore.load();
    expect(
        LocalMemoryStore.forCharacter('char-a').map((e) => e.text),
        contains('喜欢喝拿铁'));
    // 离线删新条同样记待办
    final (delOk, delSynced) = await MemorySync.delete(
        cid: 'char-a',
        item: {'id': item.id, 'text': '喜欢喝拿铁', 'local': true},
        includeLegacy: true);
    expect(delOk, isTrue);
    expect(delSynced, isFalse);
    expect(await OurDaysCache.hiddenTextsOf('char-a'), contains('喜欢喝拿铁'));
    expect(await OurDaysCache.hiddenTextsOf('char-b'), isEmpty);
  });

  test('聊天内搜索匹配口径', () {
    expect(chatMessageMatches('明天去喝咖啡', '咖啡'), isTrue);
    expect(chatMessageMatches('Hello World', 'hello'), isTrue);
    expect(chatMessageMatches('明天见', '咖啡'), isFalse);
    expect(chatMessageMatches('明天见', '  '), isFalse);
  });

  testWidgets('人设页只改人设：名字去编辑资料、声音去声音设置', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: const PersonaPage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('名字、称呼和声音'), findsOneWidget);
    expect(find.textContaining('人设只在这一页改'), findsOneWidget);
    expect(find.text('保存名字、称呼和声音'), findsNothing);
    expect(find.text('编辑资料'), findsOneWidget);
    expect(find.text('声音设置'), findsOneWidget);
    // 去编辑资料改名字称呼，保存落盘；声音不被这里覆盖
    await tester.ensureVisible(find.text('编辑资料'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('编辑资料'));
    await tester.pumpAndSettle();
    expect(find.text('基本资料'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '阿澜澜');
    await tester.enterText(find.byType(TextField).at(1), '哥');
    await tester.ensureVisible(find.text('保存修改'));
    await tester.runAsync(() async {
      await tester.tap(find.text('保存修改'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 400));
    final chars = jsonDecode(
        File('${XiPaths.dir}/characters.json').readAsStringSync()) as Map;
    final entry = (chars['characters'] as List)
        .firstWhere((e) => e['id'] == 'char-a') as Map;
    expect(entry['name'], '阿澜澜');
    expect(entry['callUser'], '哥');
    expect(entry['voiceId'], 'system', reason: '编辑资料不碰声音');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('动态页离线删除：确认弹窗后消失且记待办', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await MomentsCache.setPendingDelete('char-a', 'm-del', false);
      await MomentsCache.save('char-a', [
      {
        'id': 'm-del',
        'by': 'me',
        'text': '发错的一条动态',
        'time': DateTime.now().millisecondsSinceEpoch,
        'characterId': 'char-a',
        'comments': [
          {'id': 'mc9', 'by': 'xi', 'text': '看到了', 'time': 2}
        ],
      },
      ]);
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: const HomePage()));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.tap(find.text('动态').last);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('发错的一条动态'), findsOneWidget);
    expect(find.byTooltip('这条动态的操作'), findsOneWidget);
    expect(find.byTooltip('删掉这条评论'), findsOneWidget);
    await tester.tap(find.byTooltip('这条动态的操作'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('改这条动态'), findsOneWidget);
    expect(find.text('删掉这条动态'), findsOneWidget);
    await tester.tap(find.text('删掉这条动态'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    expect(find.text('删掉这条动态？'), findsOneWidget);
    await tester.tap(find.text('删掉'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('发错的一条动态'), findsNothing);
    expect(await tester.runAsync(() => MomentsCache.pendingDeletes('char-a')), contains('m-del'));
    expect(find.textContaining('删掉'), findsWidgets);
    await tester.pump(const Duration(seconds: 35));
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('我们的日子编辑删除入口真落盘', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await LocalMemoryStore.load();
      for (final e in LocalMemoryStore.forCharacter('char-a')) {
        await LocalMemoryStore.remove(e.id);
      }
      await LocalMemoryStore.add('一起去看海的那天', characterId: 'char-a');
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: const OurDaysPage()));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('一起去看海'), findsOneWidget);
    expect(find.byTooltip('改这条回忆'), findsWidgets);
    await tester.tap(find.byTooltip('删掉这条回忆').first);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('忘了这条回忆？'), findsOneWidget);
    await tester.tap(find.text('删掉'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('一起去看海'), findsNothing);
    final stillThere = await tester.runAsync(() async {
      await LocalMemoryStore.load();
      return LocalMemoryStore.forCharacter('char-a')
          .any((e) => e.text.contains('看海'));
    });
    expect(stillThere, isFalse, reason: '删后本机真没了');
    await tester.pump(const Duration(seconds: 35));
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('聊天页搜索入口：空结果明说范围', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await XiApi.I.login('1234');
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _theme(),
          home: const ChatPage()));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('搜聊天记录'), findsOneWidget);
    await tester.tap(find.byTooltip('搜聊天记录'));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.text('搜聊天记录'), findsOneWidget);
    expect(find.textContaining('只搜这个聊天里已经加载的'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '咖啡');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没搜到「咖啡」'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
