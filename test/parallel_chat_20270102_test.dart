// ignore_for_file: unnecessary_overrides
// 两条线专项：主任务 thinking + 审批 pending 时，输入栏仍是发送键；
// 发纯文字走 /api/chat-parallel 立即回话，带任务进度上下文；
// 进度卡小停止只停主任务，审批卡照常，停后聊天仍能发。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  HttpServer? server;
  HttpResponse? sseRes;
  final parallelPosts = <Map<String, dynamic>>[];
  final mainSends = <Map<String, dynamic>>[];
  var cancels = 0;
  var approvalPending = true;
  var queued = <Map<String, dynamic>>[];
  final queueActions = <(String,String)>[];
  Map<String, dynamic>? parallelJob;

  void pushSse(Map<String, dynamic> e) {
    try {
      sseRes?.add(utf8.encode('data: ${jsonEncode(e)}\n\n'));
    } catch (_) {}
  }

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_parallel').path;
    CharacterStore.I.resetForTest([
      CharacterProfile(
        id: 'char-xi',
        templateId: 'xi',
        name: '汐',
        callUser: '哥',
        selfCall: '汐',
        personaText: kCharacterTemplates.first.body,
        sessionIds: const ['sess-1'],
        activeSessionId: 'sess-1',
      ),
    ], 'char-xi', mainId: 'char-xi');
    await AppPrefs.I.setLanguage('zh_CN');
    await AppPrefs.I.setBlindMode(false);

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      final path = req.uri.path;
      var body = '';
      if (path != '/api/events') {
        try {
          body = await utf8.decoder.bind(req).join();
        } catch (_) {}
      }
      void json(Object data, [int status = 200]) {
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.add(utf8.encode(jsonEncode(data)));
      }

      final t = DateTime.now().millisecondsSinceEpoch;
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
            'hasMore': false,
            'messages': [
              {'id': 'h1', 'role': 'user', 'text': '帮我整理讲义', 'time': t - 60000},
            ],
          });
        case '/api/events':
          req.response.headers.contentType =
              ContentType('text', 'event-stream');
          req.response.headers.set('cache-control', 'no-cache');
          req.response.bufferOutput = false;
          sseRes = req.response;
          pushSse({'type': 'hello', 'sessionId': 'sess-1'});
          pushSse({'type': 'status', 'status': 'thinking'});
          pushSse({
            'type': 'tool',
            'name': 'read_file',
            'arg': 'description=整理讲义内容',
            'callId': 'c1',
          });
          pushSse({'type': 'tool/result', 'callId': 'c1', 'ok': true});
          pushSse({
            'type': 'tool',
            'name': 'write_file',
            'arg': 'description=生成 PDF 文件',
            'callId': 'c2',
          });
          return;
        case '/api/approvals':
          json({
            'ok': true,
            'autoAllow': false,
            'items': approvalPending
                ? [
                    {
                      'id': 'ap-1',
                      'sessionId': 'sess-1',
                      'toolName': 'write_file',
                      'displayReason': '需要你点头才能继续',
                      'reason': '需要你点头才能继续',
                    }
                  ]
                : const [],
            'log': const [],
          });
        case '/api/chat-parallel':
          if (req.method == 'POST') {
            final j = jsonDecode(body) as Map<String, dynamic>;
            parallelPosts.add(j);
            parallelJob = {
              'id': j['requestId'],
              'characterId': j['characterId'],
              'mainSessionId': j['mainSessionId'],
              'sideSessionId': 'side-1',
              'text': j['text'],
              'taskContext': j['taskContext'],
              'status': 'pending',
              'reply': '',
              'error': '',
              'createdAt': t,
              'updatedAt': t,
            };
            json({'ok': true, 'job': parallelJob});
          } else if (req.uri.queryParameters.containsKey('id')) {
            parallelJob = {
              ...?parallelJob,
              'status': 'done',
              'reply': '在呢，讲义还在做，我陪你聊。',
              'updatedAt': t,
            };
            json({'ok': true, 'job': parallelJob});
          } else {
            json({'ok': true, 'jobs': const []});
          }
        case '/api/send':
          final sendBody = jsonDecode(body) as Map<String, dynamic>;
          mainSends.add(sendBody);
          if (sendBody['steer'] == false) {
            queued.add({
              'itemId': sendBody['requestId'],
              'text': sendBody['text'],
              'target': 'next-turn',
              'steerable': true,
            });
          }
          json({'ok': true});
        case '/api/cancel':
          cancels++;
          approvalPending = false;
          json({'ok': true});
          pushSse({
            'type': 'approval/resolved',
            'id': 'ap-1',
            'sessionId': 'sess-1',
            'decision': 'cancelled',
          });
          pushSse({'type': 'status', 'status': 'idle'});
        case '/api/goal':
          json({'ok': true, 'goal': null, 'available': false});
        case '/api/queue':
          json({'ok': true, 'items': List.of(queued)});
        case '/api/queue/action':
          final actionBody = jsonDecode(body) as Map<String, dynamic>;
          queueActions.add(((actionBody['itemId'] ?? '').toString(),
              (actionBody['action'] ?? '').toString()));
          if (actionBody['action'] == 'remove') {
            queued.removeWhere((q) => q['itemId'] == actionBody['itemId']);
          }
          json({'ok': true});
        case '/api/plan':
          json({'ok': true, 'active': false});
        case '/api/permission':
          json({'ok': true, 'current': 'workspace-write'});
        case '/api/mood':
          json({'ok': true, 'mood': '平稳', 'energy': '挺有精神'});
        default:
          json({'ok': true, 'items': const []});
      }
      await req.response.close();
    });
    await XiApi.I.login('1234');
  });

  tearDownAll(() async {
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
    KeyStatus.I.debugSet(KeyState.unknown);
    await server?.close(force: true);
  });

  setUp(() {
    parallelPosts.clear();
    mainSends.clear();
    cancels = 0;
    approvalPending = true;
    queued = [
      {'itemId': 'task-a', 'text': '整理第二份讲义', 'target': 'next-turn', 'steerable': true},
      {'itemId': 'task-b', 'text': '做一页速查卡', 'target': 'next-turn', 'steerable': true},
    ];
    queueActions.clear();
    parallelJob = null;
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.ok);
  });

  testWidgets('任务中发消息并行回复，审批不挡，停止只停主任务', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const ChatPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('等你点头再继续'), findsOneWidget);
    expect(find.text('允许这一次'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    expect(find.byIcon(Icons.stop_circle_outlined), findsNothing);
    expect(find.text('停止'), findsOneWidget);
    expect(find.text('排队中 2 个任务，干完自动下一个'), findsOneWidget);
    expect(find.textContaining('排队中第 1 个 · 前面 1 个'), findsOneWidget);
    expect(find.textContaining('排队中第 2 个 · 前面 2 个'), findsOneWidget);
    expect(find.text('排新任务'), findsOneWidget);

    // 取消第二个排队任务：当前任务、第一个排队任务都不受影响。
    await tester.runAsync(() async {
      await tester.tap(find.text('取消排队').last);
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(queueActions, [('task-b', 'remove')]);
    expect(queued.map((q) => q['itemId']), ['task-a']);
    expect(find.text('等你点头再继续'), findsOneWidget);

    // 再排一个新任务：按顺序排在 task-a 后面。
    await tester.tap(find.text('排新任务'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('排一个新任务'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '检查一遍错别字');
    expect(find.text('检查一遍错别字'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('排队'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() async {
      await tester.tap(
          find.ancestor(of: find.text('排队'), matching: find.byType(FilledButton)));
      await Future.delayed(const Duration(milliseconds: 1200));
    });
    for (var i = 0; i < 12 && queued.length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(queued.map((q) => q['text']), ['整理第二份讲义', '检查一遍错别字']);
    expect(mainSends.single['steer'], isFalse);
    mainSends.clear();

    await tester.enterText(find.byType(TextField).first, '忙啥呢');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(parallelPosts, hasLength(1));
    expect(parallelPosts.single['text'], '忙啥呢');
    expect(parallelPosts.single['taskContext'], contains('等用户点头'));
    expect(parallelPosts.single['taskContext'], contains('进度 1/2 步'));
    expect(find.text('忙啥呢'), findsOneWidget);
    expect(find.textContaining('讲义还在做'), findsOneWidget);
    // 主任务和审批都没被聊天顶掉
    expect(find.text('等你点头再继续'), findsOneWidget);
    expect(find.text('允许这一次'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(mainSends, isEmpty);

    await tester.runAsync(() async {
      await tester.tap(find.text('停止'));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(cancels, 1);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '停了以后还能聊吗');
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(mainSends, hasLength(1));
    expect(mainSends.single['text'], '停了以后还能聊吗');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
    tester.takeException();
  });
}
