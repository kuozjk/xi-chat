// ignore_for_file: unnecessary_overrides
// 删除聊天：列表长按/菜单与聊天内菜单、删前确认、当前聊天切换、
// 未读清零、离线排队补删不复活、引擎失败说清哪一步。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/audio/xi_notify.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/chat_delete.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

/// 假引擎：会话删除可控失败（404=旧引擎没接口），绑定可查。
class _FakeEngine {
  HttpServer? _server;
  String bound = 's-del';
  int deleteStatus = 200;
  final List<String> deleted = [];
  final List<String> requests = [];

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${_server!.port}');
    _server!.listen((req) async {
      final path = req.uri.path;
      requests.add(path);
      final body = await utf8.decoder.bind(req).join();
      void json(Object data, [int code = 200]) {
        req.response.statusCode = code;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(data));
      }

      try {
        switch (path) {
          case '/api/login':
            req.response.headers.set('set-cookie', 'xi=test; Path=/');
            json({'ok': true});
          case '/api/session/delete':
            if (deleteStatus != 200) {
              json({'ok': false, 'error': 'not found'}, deleteStatus);
            } else {
              final sid = (jsonDecode(body) as Map)['sessionId'].toString();
              deleted.add(sid);
              if (bound == sid) bound = '';
              json({'ok': true, 'sessionId': sid, 'deleted': true});
            }
          case '/api/session':
            if (req.method == 'GET') {
              json({'ok': true, 'sessionId': bound});
            } else {
              bound = (jsonDecode(body) as Map)['sessionId'].toString();
              json({'ok': true, 'sessionId': bound});
            }
          case '/api/sessions':
            json({
              'ok': true,
              'bound': bound,
              'items': [
                {'sessionId': 's-del', 'title': '要删的聊天', 'updatedAt': 2},
                {'sessionId': 's-keep', 'title': '留下的聊天', 'updatedAt': 1},
              ],
            });
          case '/api/history':
            json({
              'ok': true,
              'sessionId': bound,
              'messages': [
                {'id': 'm1', 'role': 'assistant', 'text': '在呢', 'time': 1},
              ],
              'hasMore': false,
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
          case '/api/mood':
            json({'ok': true, 'mood': '', 'energy': ''});
          default:
            json({'ok': true, 'items': const []});
        }
        await req.response.close();
      } catch (_) {}
    });
    await XiApi.I.login('1234');
  }

  Future<void> stop() async {
    XiApi.debugSetBaseForTest(null);
    await _server?.close(force: true);
  }
}

CharacterProfile _char(List<String> sessions, String active) =>
    CharacterProfile(
      id: 'char-del',
      templateId: 'gentle',
      name: '汐',
      callUser: '你',
      selfCall: '我',
      personaText: '你是{name}',
      sessionIds: List.of(sessions),
      activeSessionId: active,
    );

/// 真实 IO（文件/假引擎）和假时钟交替推进，让删除链走完。
Future<void> settleReal(WidgetTester tester, [int rounds = 40]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    dir = await Directory.systemTemp.createTemp('xicore_chat_delete');
    XiPaths.dirOverride = dir.path;
    SessionCache.debugResetMirror();
    XiNotify.debugResetUnread();
    // 默认离线：没登录，删除走本机+排队。
    XiApi.debugSetBaseForTest('http://127.0.0.1:9');
  });

  tearDown(() async {
    XiApi.debugSetBaseForTest(null);
    XiNotify.debugResetUnread();
    SessionCache.debugResetMirror();
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('本机墓碑与待删队列', () {
    test('标记删除验落盘，列表/缓存刷新不复活，重启读回', () async {
      await SessionCache.save('char-del', [
        {'sessionId': 's-del', 'title': '要删的'},
        {'sessionId': 's-keep', 'title': '留下的'},
      ]);
      expect(await SessionCache.markDeleted('char-del', 's-del'), isTrue);
      expect(SessionCache.isDeleted('s-del'), isTrue);
      expect(await SessionCache.pendingDeletes('char-del'), {'s-del'});
      expect(
          (await SessionCache.load('char-del'))
              .map((e) => e['sessionId'])
              .toList(),
          ['s-keep']);

      // 引擎列表刷新把已删聊天带回来写缓存：仍然不复活。
      await SessionCache.save('char-del', [
        {'sessionId': 's-del', 'title': '要删的'},
        {'sessionId': 's-keep', 'title': '留下的'},
      ]);
      expect(
          (await SessionCache.load('char-del'))
              .map((e) => e['sessionId'])
              .toList(),
          ['s-keep']);

      // 引擎确认后清队列，墓碑保留；模拟重启只靠落盘读回。
      expect(
          await SessionCache.clearPendingDelete('char-del', 's-del'), isTrue);
      expect(await SessionCache.pendingDeletes('char-del'), isEmpty);
      SessionCache.debugResetMirror();
      expect(SessionCache.isDeleted('s-del'), isTrue, reason: '重启后不能复活');
    });

    test('已删聊天迟到的消息不计未读', () async {
      await SessionCache.markDeleted('char-del', 's-del');
      expect(await XiNotify.markUnread('s-del', messageId: 'late'), isFalse);
      expect(XiNotify.unread.value, 0);
    });
  });

  group('删除服务', () {
    test('离线删当前聊天：切到下一个、未读清零、草稿删掉、排队待补删', () async {
      CharacterStore.I.resetForTest([
        _char(['s-keep', 's-del'], 's-del')
      ], 'char-del');
      await SessionCache.save('char-del', [
        {'sessionId': 's-del', 'title': '要删的聊天'},
        {'sessionId': 's-keep', 'title': '留下的聊天'},
      ]);
      await XiNotify.markUnread('s-del', messageId: 'u1');
      await XiNotify.markUnread('s-del', messageId: 'u2');
      await XiNotify.markUnread('s-keep', messageId: 'u3');
      await ChatDelete.draftFile('s-del').writeAsString('没发出去的草稿');

      final r = await ChatDelete.delete(
        characterId: 'char-del',
        sessionId: 's-del',
        orderedSessionIds: ['s-del', 's-keep'],
      );

      expect(r.localOk, isTrue);
      expect(r.engineOk, isFalse);
      expect(r.queued, isTrue);
      expect(r.message, contains('连上引擎后会自动同步删除'));
      expect(r.fallbackSessionId, 's-keep');
      expect(CharacterStore.I.profile.activeSessionId, 's-keep');
      expect(CharacterStore.I.profile.sessionIds, ['s-keep']);
      expect(XiNotify.unreadFor('s-del'), 0);
      expect(XiNotify.unreadFor('s-keep'), 1);
      expect(XiNotify.unread.value, 1);
      expect(await ChatDelete.draftFile('s-del').exists(), isFalse);
      expect(await SessionCache.pendingDeletes('char-del'), {'s-del'});

      // 重新登记/认领都不能把已删聊天捡回来。
      await CharacterStore.I.registerSession('s-del');
      expect(CharacterStore.I.profile.sessionIds, ['s-keep']);
      expect(CharacterStore.I.profile.activeSessionId, 's-keep');
    });

    test('删掉唯一聊天：当前置空不留空引用', () async {
      CharacterStore.I.resetForTest([
        _char(['s-del'], 's-del')
      ], 'char-del');
      final r =
          await ChatDelete.delete(characterId: 'char-del', sessionId: 's-del');
      expect(r.localOk, isTrue);
      expect(r.fallbackSessionId, '');
      expect(CharacterStore.I.profile.activeSessionId, '');
      expect(CharacterStore.I.profile.sessionIds, isEmpty);
    });

    test('连上后补删：引擎删掉、队列清掉、绑定切回当前聊天', () async {
      CharacterStore.I.resetForTest([
        _char(['s-keep', 's-del'], 's-del')
      ], 'char-del');
      final r = await ChatDelete.delete(
          characterId: 'char-del',
          sessionId: 's-del',
          orderedSessionIds: ['s-del', 's-keep']);
      expect(r.queued, isTrue);

      final engine = _FakeEngine();
      await engine.start();
      addTearDown(engine.stop);
      expect(await ChatDelete.flushPending(), 1);
      expect(engine.deleted, ['s-del']);
      expect(engine.bound, 's-keep', reason: '绑定不能留在已删聊天上');
      expect(await SessionCache.pendingDeletes('char-del'), isEmpty);
      expect(SessionCache.isDeleted('s-del'), isTrue, reason: '墓碑保留');
    });

    test('在线删除：引擎确认才报删掉，绑定切到下一个', () async {
      CharacterStore.I.resetForTest([
        _char(['s-keep', 's-del'], 's-del')
      ], 'char-del');
      final engine = _FakeEngine();
      await engine.start();
      addTearDown(engine.stop);
      final r = await ChatDelete.delete(
          characterId: 'char-del',
          sessionId: 's-del',
          orderedSessionIds: ['s-del', 's-keep']);
      expect(r.localOk, isTrue);
      expect(r.engineOk, isTrue);
      expect(r.queued, isFalse);
      expect(r.message, contains('已删掉这个聊天'));
      expect(engine.deleted, ['s-del']);
      expect(engine.bound, 's-keep');
      expect(CharacterStore.I.profile.activeSessionId, 's-keep');
    });

    test('旧引擎没删除接口：本机先删、说清哪步没成、升级后补删', () async {
      CharacterStore.I.resetForTest([
        _char(['s-keep', 's-del'], 's-del')
      ], 'char-del');
      final engine = _FakeEngine()..deleteStatus = 404;
      await engine.start();
      addTearDown(engine.stop);
      final r =
          await ChatDelete.delete(characterId: 'char-del', sessionId: 's-del');
      expect(r.localOk, isTrue);
      expect(r.engineOk, isFalse);
      expect(r.queued, isTrue);
      expect(r.message, contains('引擎那份还没删成'));
      expect(r.message, contains('还没有删除接口'));
      expect(await SessionCache.pendingDeletes('char-del'), {'s-del'});

      engine.deleteStatus = 200;
      expect(await ChatDelete.flushPending(), 1);
      expect(await SessionCache.pendingDeletes('char-del'), isEmpty);
    });
  });

  testWidgets('消息列表长按出菜单，确认后删掉并切当前、清未读', (tester) async {
    CharacterStore.I.resetForTest([
      _char(['s-keep', 's-del'], 's-del')
    ], 'char-del');
    await tester.runAsync(() async {
      await SessionCache.save('char-del', [
        {'sessionId': 's-del', 'title': '要删的聊天', 'preview': '在呢'},
        {'sessionId': 's-keep', 'title': '留下的聊天', 'preview': '好'},
      ]);
      await XiNotify.markUnread('s-del', messageId: 'u1');
      await XiNotify.markUnread('s-keep', messageId: 'u2');
    });
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const HomePage()));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('要删的聊天'), findsOneWidget);
    expect(find.text('留下的聊天'), findsOneWidget);

    await tester.longPress(find.text('要删的聊天'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('删除聊天'), findsOneWidget);
    expect(find.text('只删这个聊天的记录，角色和记忆不删'), findsOneWidget);

    await tester.tap(find.text('删除聊天'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('删掉这个聊天？'), findsOneWidget);
    expect(find.textContaining('角色和记忆不会删'), findsOneWidget);

    await tester.tap(find.text('删掉'));
    await settleReal(tester);
    expect(find.text('要删的聊天'), findsNothing);
    expect(find.text('留下的聊天'), findsOneWidget);
    expect(find.textContaining('已在本机删掉'), findsOneWidget);
    expect(CharacterStore.I.profile.activeSessionId, 's-keep');
    expect(XiNotify.unreadFor('s-del'), 0);
    expect(XiNotify.unread.value, 1);
    expect(await SessionCache.pendingDeletes('char-del'), {'s-del'});

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('聊天内菜单删除当前聊天：回列表、引擎删掉、切到下一个', (tester) async {
    CharacterStore.I.resetForTest([
      _char(['s-keep', 's-del'], 's-del')
    ], 'char-del');
    final engine = _FakeEngine();
    await tester.runAsync(() async {
      await SessionCache.save('char-del', [
        {'sessionId': 's-del', 'title': '要删的聊天'},
        {'sessionId': 's-keep', 'title': '留下的聊天'},
      ]);
      await engine.start();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: xiTheme(true),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const ChatPage())),
                child: const Text('打开聊天'),
              ),
            ),
          ),
        ),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.tap(find.text('打开聊天'));
    await settleReal(tester);
    expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('删除聊天'), findsOneWidget);

    await tester.tap(find.text('删除聊天'));
    await settleReal(tester, 10);
    expect(find.text('删掉这个聊天？'), findsOneWidget);
    expect(find.textContaining('角色和记忆不会删'), findsOneWidget);

    await tester.tap(find.text('删掉'));
    await settleReal(tester);
    expect(find.text('打开聊天'), findsOneWidget, reason: '删完回列表');
    expect(engine.deleted, ['s-del']);
    expect(engine.bound, 's-keep');
    expect(CharacterStore.I.profile.activeSessionId, 's-keep');
    expect(await SessionCache.pendingDeletes('char-del'), isEmpty);

    await tester.pumpWidget(const SizedBox());
    // HttpClient 空闲定时器（30 秒）推进假时钟让它到期，不留 pending。
    await tester.pump(const Duration(seconds: 31));
    tester.takeException();
  });
}
