// ignore_for_file: unnecessary_overrides
// 审批卡专项验证（2027-01-02 用户追问「审批卡没用」）：
// 种子假引擎走真链路形状：SSE 推 approval / 轮询 /api/approvals 拉卡 →
// 点三钮 → POST /api/approval 回传 decision → 卡撤/免批条/如实报错。
// 引擎侧 settle/同工具30分钟/超时广播见 engine approvals.test.mjs。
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
  final pending = <Map<String, dynamic>>[];
  final answers = <(String, String)>[];
  var autoAllow = false;
  var answerStatus = 200; // 404=已过期，500=传不过去
  HttpResponse? sseRes;

  Map<String, dynamic> approval(String id,
          {String sessionId = 'sess-1', String tool = 'write_file'}) =>
      {
        'id': id,
        'sessionId': sessionId,
        'toolName': tool,
        'displayReason': '需要你点头才能继续',
        'reason': '需要你点头才能继续',
      };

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
        Directory.systemTemp.createTempSync('xicore_approval').path;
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
        case '/api/sessions':
          json({
            'ok': true,
            'bound': 'sess-1',
            'items': [
              {
                'sessionId': 'sess-1',
                'title': '聊天',
                'preview': '',
                'updatedAt': t
              }
            ],
          });
        case '/api/history':
          json({
            'ok': true,
            'sessionId': 'sess-1',
            'hasMore': false,
            'messages': [
              {'id': 'h1', 'role': 'user', 'text': '帮我改个文件', 'time': t - 60000},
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
            'name': 'write_file',
            'arg': 'description=生成 PDF 文件 command=echo hi',
            'callId': 'c1',
          });
          return;
        case '/api/approvals':
          json({
            'ok': true,
            'autoAllow': autoAllow,
            'items': List.of(pending),
            'log': const [],
          });
        case '/api/approval':
          if (answerStatus != 200) {
            // 404=引擎那边已定案/过期，pending 里已经没有这条了
            if (answerStatus == 404 && body.isNotEmpty) {
              final j = jsonDecode(body) as Map<String, dynamic>;
              pending.removeWhere((a) => a['id'] == j['id']);
            }
            json({'ok': false, 'error': 'seed fail'}, answerStatus);
            break;
          }
          final j = jsonDecode(body) as Map<String, dynamic>;
          final id = (j['id'] ?? '').toString();
          final decision = (j['decision'] ?? '').toString();
          answers.add((id, decision));
          if (decision == 'revoke_session') {
            autoAllow = false;
          } else {
            pending.removeWhere((a) => a['id'] == id);
            if (decision == 'session') autoAllow = true;
          }
          json({'ok': true, 'id': id, 'decision': decision});
        case '/api/goal':
          json({'ok': true, 'goal': null, 'available': false});
        case '/api/queue':
          json({'ok': true, 'items': const []});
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
    pending.clear();
    answers.clear();
    autoAllow = false;
    answerStatus = 200;
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.ok);
  });

  Future<void> pumpChat(WidgetTester tester) async {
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
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.runAsync(() async {
      await tester.tap(find.text(text));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
    tester.takeException();
  }

  testWidgets('审批卡出现（轮询拉卡）+ 批准生效回传 once 且撤卡', (tester) async {
    pending.add(approval('ap-1'));
    await pumpChat(tester);
    expect(find.text('等你点头再继续'), findsOneWidget);
    expect(find.text('想帮你改个文件'), findsWidgets);
    expect(find.text('允许这一次'), findsOneWidget);
    expect(find.text('同类事30分钟内都行'), findsOneWidget);
    expect(find.text('不许'), findsOneWidget);

    await tapText(tester, '允许这一次');
    expect(answers, [('ap-1', 'once')]);
    expect(pending, isEmpty);
    expect(find.text('允许这一次'), findsNothing);
    await dispose(tester);
  });

  testWidgets('审批卡出现（SSE 实时推）+ 拒绝生效回传 reject 且撤卡', (tester) async {
    await pumpChat(tester);
    expect(find.text('允许这一次'), findsNothing);
    pending.add(approval('ap-2'));
    await tester.runAsync(() async {
      pushSse({'type': 'approval', 'approval': approval('ap-2')});
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('等你点头再继续'), findsOneWidget);
    expect(find.text('不许'), findsOneWidget);

    await tapText(tester, '不许');
    expect(answers, [('ap-2', 'reject')]);
    expect(find.text('不许'), findsNothing);
    await dispose(tester);
  });

  testWidgets('同类事30分钟内都行：回传 session + 免批条出现', (tester) async {
    pending.add(approval('ap-3'));
    await pumpChat(tester);
    await tapText(tester, '同类事30分钟内都行');
    expect(answers, [('ap-3', 'session')]);
    expect(autoAllow, isTrue);
    expect(find.textContaining('同类事已放行，30分钟内不用再点头'), findsOneWidget);
    expect(find.text('允许这一次'), findsNothing);
    await dispose(tester);
  });

  testWidgets('审批已过期（404）：明说过期并撤卡，不卡死', (tester) async {
    pending.add(approval('ap-4'));
    answerStatus = 404;
    await pumpChat(tester);
    expect(find.text('允许这一次'), findsOneWidget);
    await tapText(tester, '允许这一次');
    expect(find.textContaining('这个确认已经过期了'), findsWidgets);
    expect(find.text('允许这一次'), findsNothing);
    await dispose(tester);
  });

  testWidgets('回传失败（500/离线）：明说没传过去，卡保留不假报成功', (tester) async {
    pending.add(approval('ap-5'));
    answerStatus = 500;
    await pumpChat(tester);
    await tapText(tester, '允许这一次');
    expect(find.textContaining('没传过去'), findsWidgets);
    // 卡还在、按钮恢复可点，可以再试
    expect(find.text('允许这一次'), findsOneWidget);
    answerStatus = 200;
    await tapText(tester, '允许这一次');
    expect(answers, [('ap-5', 'once')]);
    expect(find.text('允许这一次'), findsNothing);
    await dispose(tester);
  });

  testWidgets('别的聊天的审批不串进当前聊天', (tester) async {
    pending.add(approval('ap-other', sessionId: 'sess-other'));
    await pumpChat(tester);
    expect(find.text('允许这一次'), findsNothing);
    expect(find.text('等你点头再继续'), findsNothing);
    await dispose(tester);
  });

  testWidgets('引擎定案广播 approval/resolved：卡立刻撤（超时自动拒同理）',
      (tester) async {
    pending.add(approval('ap-6'));
    await pumpChat(tester);
    expect(find.text('允许这一次'), findsOneWidget);
    pending.clear(); // 引擎 5 分钟超时自动拒后 pending 已删
    await tester.runAsync(() async {
      pushSse({
        'type': 'approval/resolved',
        'id': 'ap-6',
        'sessionId': 'sess-1',
        'decision': 'rejected',
      });
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('允许这一次'), findsNothing);
    await dispose(tester);
  });
}
