// ignore_for_file: unnecessary_overrides
// 切会话角色隔离：切会话失败停离线空态、不拉旧角色历史、角色竞态守卫。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

/// 假引擎：绑定会话可控、切会话可失败、sessionInfo 可挂起制造竞态。
class _FakeEngine {
  HttpServer? _server;
  String bound = 'old-sess';
  bool failSetSession = false;
  Completer<void>? sessionInfoGate;
  final List<String> requests = [];
  final List<String> setSessionBodies = [];
  final Map<String, List<Map<String, dynamic>>> historyBySession = {
    'old-sess': [
      {'id': 'o1', 'role': 'assistant', 'text': '旧角色的秘密记录', 'time': 1},
    ],
    'new-sess': [
      {'id': 'n1', 'role': 'assistant', 'text': '新角色的记录', 'time': 1},
    ],
  };

  int count(String path) => requests.where((r) => r == path).length;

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
          case '/api/session':
            if (req.method == 'GET') {
              final gate = sessionInfoGate;
              if (gate != null) await gate.future;
              json({'ok': true, 'sessionId': bound});
            } else {
              setSessionBodies.add(body);
              if (failSetSession) {
                json({'ok': false, 'error': '切不过去'}, 500);
              } else {
                bound = (jsonDecode(body) as Map)['sessionId'].toString();
                json({'ok': true, 'sessionId': bound});
              }
            }
          case '/api/session/new':
            bound = 'created-sess';
            json({'ok': true, 'sessionId': bound});
          case '/api/history':
            json({
              'ok': true,
              'sessionId': bound,
              'messages': historyBySession[bound] ?? const [],
              'hasMore': false,
            });
          case '/api/events':
            req.response.headers.contentType =
                ContentType('text', 'event-stream');
            req.response.write(': hi\n\n');
            await req.response.flush();
            return; // 保持连接，teardown 时 force close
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
          default:
            json({'ok': true});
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

CharacterProfile _char(String id, String name, String sess) => CharacterProfile(
      id: id,
      templateId: 'gentle',
      name: name,
      callUser: '你',
      selfCall: '我',
      personaText: '你是{name}',
      sessionIds: [sess],
      activeSessionId: sess,
    );

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_isolation').path;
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

  Future<void> pumpChat(WidgetTester tester, {int ms = 1000}) async {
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
          builder: (context, child) => DefaultTextStyle.merge(
              style: const TextStyle(fontFamily: 'NotoSansCJK'),
              child: child ?? const SizedBox()),
          home: const ChatPage()));
      await Future.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('切会话失败：停离线空态，不拉旧角色历史，不许发送，重试可恢复', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    final neu = _char('char-new', '新角色', 'new-sess');
    CharacterStore.I.resetForTest([old, neu], neu.id);
    final engine = _FakeEngine()..failSetSession = true;
    await tester.runAsync(engine.start);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpChat(tester);
    // 切会话确实试过且失败了
    expect(engine.setSessionBodies.join(), contains('new-sess'));
    // 关键：一次历史都没拉，旧角色记录不出现，停在离线空态
    expect(engine.count('/api/history'), 0);
    expect(find.textContaining('旧角色的秘密记录'), findsNothing);
    expect(find.text('还没连上新角色的会话'), findsOneWidget);
    expect(find.textContaining('怕串到其他角色'), findsOneWidget);
    expect(find.text('离线 · 还没连上新角色的会话'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-session-blocked.png');

    // 离线空态发送被拦：不发请求、原文留在输入框
    await tester.enterText(find.byType(TextField).first, '你好');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.byIcon(Icons.arrow_upward));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.count('/api/send'), 0);
    expect(find.text('你好'), findsOneWidget);
    expect(find.textContaining('先点重试'), findsOneWidget);

    // 引擎恢复后点重试：切到新角色会话，只显示新角色记录
    engine.failSetSession = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('重试'));
      await Future.delayed(const Duration(milliseconds: 1000));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(engine.bound, 'new-sess');
    expect(find.textContaining('新角色的记录'), findsOneWidget);
    expect(find.textContaining('旧角色的秘密记录'), findsNothing);
    expect(find.text('还没连上新角色的会话'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('角色竞态：切会话在途时换角色，旧结果丢弃不串话', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    final neu = _char('char-new', '新角色', 'new-sess');
    CharacterStore.I.resetForTest([old, neu], neu.id);
    final engine = _FakeEngine();
    // Completer 必须在 runAsync 里建，否则完成回调卡在假异步区
    await tester.runAsync(() async {
      engine.sessionInfoGate = Completer<void>();
      await engine.start();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    // 打开聊天页，等它卡在 sessionInfo（切会话在途）
    await pumpChat(tester, ms: 400);
    await tester.runAsync(() async {
      for (var i = 0; i < 40 && engine.count('/api/session') == 0; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
    });
    expect(engine.count('/api/session'), greaterThan(0));

    // 在途时切回旧角色，再放行 sessionInfo
    await tester.runAsync(() async {
      await CharacterStore.I.switchTo(old.id);
      await Future.delayed(const Duration(milliseconds: 400));
      engine.sessionInfoGate!.complete();
      engine.sessionInfoGate = null;
      await Future.delayed(const Duration(milliseconds: 1200));
    });
    await tester.pump(const Duration(milliseconds: 300));

    // 旧代次没有把引擎切到新角色会话，画面是旧角色自己的记录
    expect(engine.setSessionBodies.join(), isNot(contains('new-sess')));
    expect(engine.bound, 'old-sess');
    expect(find.textContaining('旧角色的秘密记录'), findsOneWidget);
    expect(find.textContaining('新角色的记录'), findsNothing);
    // 会话归属没被偷：新角色仍只拥有自己的会话
    expect(neu.sessionIds, ['new-sess']);
    expect(old.sessionIds, ['old-sess']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });
}
