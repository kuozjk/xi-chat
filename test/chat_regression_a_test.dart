// ignore_for_file: unnecessary_overrides
// A 组回归：1) 历史加载失败不装空聊天（明说+重试）；
// 2) 切角色旧聊天/状态不残留；3) 语音失败不丢草稿/识别文字。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

class _FakeEngine {
  HttpServer? _server;
  String bound = 'old-sess';
  bool failHistory = false;
  bool failSend = false;
  bool failAsr = false;
  bool failApprovalsForNew = false;
  final List<String> requests = [];
  final Map<String, List<Map<String, dynamic>>> historyBySession = {
    'old-sess': [
      {'id': 'o1', 'role': 'assistant', 'text': '旧角色的记录', 'time': 1},
    ],
    'new-sess': const [],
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
              json({'ok': true, 'sessionId': bound});
            } else {
              bound = (jsonDecode(body) as Map)['sessionId'].toString();
              json({'ok': true, 'sessionId': bound});
            }
          case '/api/session/new':
            bound = 'created-sess';
            json({'ok': true, 'sessionId': bound});
          case '/api/history':
            if (failHistory) {
              json({'ok': false, 'error': '历史拉不动'}, 500);
            } else {
              json({
                'ok': true,
                'sessionId': bound,
                'messages': historyBySession[bound] ?? const [],
                'hasMore': false,
              });
            }
          case '/api/events':
            req.response.headers.contentType =
                ContentType('text', 'event-stream');
            req.response.write(': hi\n\n');
            await req.response.flush();
            return;
          case '/api/goal':
            json({'ok': true, 'goal': null, 'available': false});
          case '/api/approvals':
            if (failApprovalsForNew && bound == 'new-sess') {
              json({'ok': false, 'error': '审批拉不动'}, 500);
            } else {
              json({
                'ok': true,
                'items': const [],
                'autoAllow': bound == 'old-sess',
              });
            }
          case '/api/queue':
            json({'ok': true, 'items': const []});
          case '/api/plan':
            json({'ok': true, 'active': false});
          case '/api/permission':
            json({'ok': true, 'current': ''});
          case '/api/mood':
            json({'ok': true, 'mood': '', 'energy': ''});
          case '/api/upload':
            json({
              'ok': true,
              'attachment': {
                'id': 'att-voice-1',
                'name': 'voice.wav',
                'mime': 'audio/wav',
              }
            });
          case '/api/asr':
            if (failAsr) {
              json({'ok': false, 'error': '识别服务没回话'}, 500);
            } else {
              json({'ok': true, 'text': '识别好的话'});
            }
          case '/api/send':
            if (failSend) {
              json({'ok': false, 'error': '发送被拒'}, 500);
            } else {
              json({'ok': true});
            }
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

CharacterProfile _char(String id, String name, String sess) =>
    CharacterProfile(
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
  late File wavFile;

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_regression_a').path;
    wavFile = File('${XiPaths.dirOverride}/rec.wav')
      ..writeAsBytesSync(List.filled(3000, 7));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      if (c.method == 'startRecord') return true;
      if (c.method == 'stopRecord') return wavFile.path;
      return null;
    });
  });

  Future<void> pumpPage(WidgetTester tester, Widget page,
      {int ms = 1000}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: page));
      await Future.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> settle(WidgetTester tester, {int ms = 800}) async {
    await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 新输入栏：点麦克风切到语音模式，再长按「按住说话」录音、松手发送。
  /// 直接调手势回调（避开 SnackBar 遮挡），真走录音流程；两次调用一开一停。
  Future<void> tapMic(WidgetTester tester) async {
    if (find.text('按住说话').evaluate().isEmpty &&
        find.textContaining('松开发送').evaluate().isEmpty) {
      await tester.tap(find.byIcon(Icons.mic_none_outlined));
      await tester.pump(const Duration(milliseconds: 300));
    }
    final recording = find.textContaining('正在录音').evaluate().isNotEmpty;
    final label = recording ? '松开发送，上滑取消' : '按住说话';
    final gesture = tester.widget<GestureDetector>(find.ancestor(
        of: find.text(label), matching: find.byType(GestureDetector)));
    await tester.runAsync(() async {
      if (recording) {
        gesture.onLongPressEnd!(LongPressEndDetails(
            globalPosition: Offset.zero, localPosition: Offset.zero));
      } else {
        gesture.onLongPressStart!(LongPressStartDetails(
            globalPosition: Offset.zero, localPosition: Offset.zero));
      }
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('历史加载失败：明说失败+重试，不装空聊天；重试恢复', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    CharacterStore.I.resetForTest([old], old.id);
    final engine = _FakeEngine()..failHistory = true;
    await tester.runAsync(engine.start);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpPage(tester, const ChatPage());
    expect(find.text('聊天记录没加载出来'), findsOneWidget);
    expect(find.textContaining('这不是空聊天'), findsOneWidget);
    expect(find.textContaining('说句话吧'), findsNothing);
    expect(find.text('重试'), findsOneWidget);

    engine.failHistory = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('重试'));
      await Future.delayed(const Duration(milliseconds: 1000));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('旧角色的记录'), findsOneWidget);
    expect(find.text('聊天记录没加载出来'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('切角色：旧记录/草稿/自动放行状态不残留', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    final neu = _char('char-new', '新角色', 'new-sess');
    CharacterStore.I.resetForTest([old, neu], old.id);
    // 新角色审批拉取失败：自动放行条只能靠切角色时清掉，不能靠新数据覆盖
    final engine = _FakeEngine()..failApprovalsForNew = true;
    await tester.runAsync(engine.start);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpPage(tester, const ChatPage());
    expect(find.textContaining('旧角色的记录'), findsOneWidget);
    expect(find.textContaining('同类事已放行'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '旧角色草稿');
    await tester.pump(const Duration(milliseconds: 100));

    await tester.runAsync(() async {
      await CharacterStore.I.switchTo(neu.id);
      await Future.delayed(const Duration(milliseconds: 1200));
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(engine.bound, 'new-sess');
    expect(find.textContaining('旧角色的记录'), findsNothing);
    expect(find.textContaining('同类事已放行'), findsNothing);
    expect(find.text('旧角色草稿'), findsNothing);
    expect(find.text('和新角色说句话吧'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('语音条发送失败：已输入草稿还回输入框，不丢稿', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    CharacterStore.I.resetForTest([old], old.id);
    final engine = _FakeEngine()..failSend = true;
    await tester.runAsync(() async {
      await engine.start();
      await AppPrefs.I.setVoiceAsMessage(true);
    });
    addTearDown(() async {
      await AppPrefs.I.setVoiceAsMessage(false);
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpPage(tester, const ChatPage());
    await tester.enterText(find.byType(TextField).first, '别丢这句草稿');
    await tester.pump(const Duration(milliseconds: 100));
    await tapMic(tester); // 开始录音
    await tapMic(tester); // 停录 -> 上传 -> 发送失败
    expect(engine.count('/api/upload'), 1);
    expect(engine.count('/api/send'), 1);
    // 草稿还在输入框里（TextField 显示），并明说已还回来
    expect(find.text('别丢这句草稿'), findsOneWidget);
    expect(find.textContaining('已还回来'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('语音转文字失败不丢草稿；成功接在草稿后面', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    CharacterStore.I.resetForTest([old], old.id);
    final engine = _FakeEngine()..failAsr = true;
    await tester.runAsync(() async {
      await engine.start();
      await AppPrefs.I.setVoiceAsMessage(false);
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpPage(tester, const ChatPage());
    await tester.enterText(find.byType(TextField).first, '先打的字');
    await tester.pump(const Duration(milliseconds: 100));
    await tapMic(tester);
    await tapMic(tester); // 识别失败
    expect(find.text('先打的字'), findsOneWidget);
    expect(find.textContaining('输入框里的字还在'), findsOneWidget);

    engine.failAsr = false;
    await tapMic(tester);
    await tapMic(tester); // 识别成功，接到草稿后面
    expect(find.text('先打的字识别好的话'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('语音聊天发送失败：识别文字留着可重发', (tester) async {
    final old = _char('char-old', '旧角色', 'old-sess');
    CharacterStore.I.resetForTest([old], old.id);
    final engine = _FakeEngine()..failSend = true;
    await tester.runAsync(engine.start);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await engine.stop();
    });

    await pumpPage(tester, const VoiceCallPage());
    final gesture = tester.widget<GestureDetector>(find.ancestor(
        of: find.byIcon(Icons.mic_rounded),
        matching: find.byType(GestureDetector)));
    await tester.runAsync(() async {
      gesture.onLongPressStart!(LongPressStartDetails(
          globalPosition: Offset.zero, localPosition: Offset.zero));
      await Future.delayed(const Duration(milliseconds: 300));
      gesture.onLongPressEnd!(LongPressEndDetails(
          globalPosition: Offset.zero, localPosition: Offset.zero));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('你刚说的：识别好的话'), findsOneWidget);
    expect(find.text('重发这句'), findsOneWidget);

    engine.failSend = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('重发这句'));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('你刚说的'), findsNothing);
    await settle(tester, ms: 100);
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
