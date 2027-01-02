// ignore_for_file: unnecessary_overrides
// 审计剩余项2：动态/我的在加载/刷新途中切角色。
// 旧实现 _load/_refresh 被 busy 吞掉，旧结果 cid 不符 return 后
// 新角色没人拉（动态转圈卡死、我的靠 30 秒轮询），_watch 还会叠链、
// 切角色后继续拿当前角色覆盖界面。这里用门控假引擎把旧请求
// 卡在飞行途中切角色，再放行，验排队补拉 + 旧结果不覆盖。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

CharacterProfile _char(String id, String name,
        {List<String> sessionIds = const []}) =>
    CharacterProfile(
      id: id,
      templateId: 'gentle',
      name: name,
      callUser: '哥',
      selfCall: '我',
      personaText: '定位：温柔陪伴\n说话：简短自然',
      voiceId: 'system',
      sessionIds: sessionIds,
    );

Map<String, dynamic> _moment(String id, String cid, String text) => {
      'id': id,
      'by': 'xi',
      'text': text,
      'time': DateTime.now().millisecondsSinceEpoch,
      'characterId': cid,
      'comments': const [],
    };

class _FakeEngine {
  HttpServer? _server;
  final momentsHits = <String>[];
  final sessionsHits = <String>[];
  var memoryHits = 0;
  Future<Map<String, dynamic>> Function(String cid)? onMoments;
  Future<Map<String, dynamic>> Function(String cid)? onSessions;
  Future<Map<String, dynamic>> Function(int hit)? onMemory;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${_server!.port}');
    _server!.listen((req) async {
      final path = req.uri.path;
      await utf8.decoder.bind(req).join();
      Future<void> json(Object data) async {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(data));
        await req.response.close();
      }

      switch (path) {
        case '/api/login':
          req.response.headers.set('set-cookie', 'xi=test; Path=/');
          await json({'ok': true});
        case '/api/events':
          req.response.headers.contentType =
              ContentType('text', 'event-stream');
          req.response.write(': hi\n\n');
          await req.response.flush();
        case '/api/moments':
          final cid = req.uri.queryParameters['characterId'] ?? '';
          momentsHits.add(cid);
          await json(await (onMoments?.call(cid) ??
              Future.value({'ok': true, 'items': const [], 'busy': false})));
        case '/api/memory':
          memoryHits++;
          await json(await (onMemory?.call(memoryHits) ??
              Future.value({'ok': true, 'items': const []})));
        case '/api/mood':
          await json({'ok': true, 'mood': '开心', 'energy': '足'});
        case '/api/sessions':
          final cid = req.uri.queryParameters['characterId'] ?? '';
          sessionsHits.add(cid);
          await json(await (onSessions?.call(cid) ??
              Future.value({'ok': true, 'items': const [], 'bound': ''})));
        default:
          await json({'ok': true, 'items': const []});
      }
    });
    await XiApi.I.login('1234');
  }

  Future<void> stop() async {
    XiApi.debugSetBaseForTest(null);
    await _server?.close(force: true);
  }
}

void main() {
  late _FakeEngine engine;
  late Directory dir;

  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_switch_busy_');
    XiPaths.dirOverride = dir.path;
    CharacterStore.I.resetForTest(
        [_char('char-a', '甲'), _char('char-b', '乙')], 'char-a',
        mainId: 'char-a');
    await LocalMemoryStore.load();
    engine = _FakeEngine();
    await engine.start();
  });

  tearDown(() async {
    await engine.stop();
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const HomePage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
  }

  Future<void> until(WidgetTester tester, bool Function() cond,
      {required String reason}) async {
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && !cond(); i++) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    expect(cond(), isTrue, reason: reason);
  }

  Future<void> settleReal(WidgetTester tester, int ms) async {
    await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    await tester.pump();
  }

  testWidgets('动态/我的加载中切角色：排队补拉新角色，旧结果不覆盖', (tester) async {
    await tester
        .runAsync(() => LocalMemoryStore.add('乙的本机记忆', characterId: 'char-b'));
    final momentsGate = Completer<Map<String, dynamic>>();
    final memoryGate = Completer<Map<String, dynamic>>();
    engine.onMoments = (cid) async {
      if (cid == 'char-a') return momentsGate.future;
      return {
        'ok': true,
        'busy': false,
        'items': [_moment('m-b', 'char-b', '乙写的第一条')],
      };
    };
    engine.onMemory = (hit) async {
      if (hit == 1) return memoryGate.future;
      return {
        'ok': true,
        'items': [
          {
            'id': 'r1',
            'text': '乙的远端记忆一',
            'characterId': 'char-b',
            'at': DateTime.now().millisecondsSinceEpoch,
          },
          {
            'id': 'r2',
            'text': '乙的远端记忆二',
            'characterId': 'char-b',
            'at': DateTime.now().millisecondsSinceEpoch,
          },
          // 无归属旧记忆归主角色甲，不许算进乙
          {
            'id': 'r3',
            'text': '无归属旧记忆',
            'characterId': '',
            'at': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      };
    };

    await pumpHome(tester);
    await until(tester,
        () => engine.momentsHits.contains('char-a') && engine.memoryHits >= 1,
        reason: '甲写的第一条/记忆请求应在飞行途中');

    // 飞行途中切到乙：界面立刻换人，补拉排队等旧请求结束
    await tester.runAsync(() => CharacterStore.I.switchTo('char-b'));
    await tester.pump();
    expect(engine.momentsHits, ['char-a'], reason: '旧请求没结束前不并行乱拉，排队等补拉');

    // 放行甲的旧结果：不许覆盖乙，且必须自动补拉乙（不等手动/30 秒）
    momentsGate.complete({
      'ok': true,
      'busy': false,
      'items': [_moment('m-a', 'char-a', '甲写的第一条')],
    });
    memoryGate.complete({
      'ok': true,
      'items': [
        for (var i = 0; i < 5; i++)
          {
            'id': 'a$i',
            'text': '甲的远端记忆$i',
            'characterId': 'char-a',
            'at': DateTime.now().millisecondsSinceEpoch,
          },
      ],
    });
    await until(tester, () => engine.momentsHits.contains('char-b'),
        reason: '旧动态回包后应立刻补拉乙写的第一条');
    await until(tester, () => engine.memoryHits >= 2,
        reason: '旧刷新回包后应立刻补拉乙，不靠 30 秒轮询');
    await settleReal(tester, 400);

    await tester.tap(find.text('动态').last);
    await tester.pump();
    expect(find.text('乙写的第一条'), findsOneWidget);
    expect(find.text('甲写的第一条'), findsNothing, reason: '旧角色动态不许串到乙');
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: '_loading 不许卡住转圈');

    await tester.tap(find.text('我的').last);
    await tester.pump();
    // 乙：本机 1 + 远端 2 = 3 条；甲的 5 条和无归属旧记忆都不算
    expect(find.text('3 条'), findsWidgets);
    expect(find.textContaining('更新'), findsOneWidget,
        reason: '补拉成功后更新时间应是乙这次的');

    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('动态 watch 不叠链：忙碌中刷新只留一条链盯到写完', (tester) async {
    var aHits = 0;
    engine.onMoments = (cid) async {
      aHits++;
      return {
        'ok': true,
        'busy': aHits < 4,
        'items': [_moment('m-a', 'char-a', aHits < 4 ? '甲写的旧一条' : '甲写的新一条')],
      };
    };

    await pumpHome(tester);
    await tester.tap(find.text('动态').last);
    await until(tester, () => aHits == 2, reason: '首次加载+切到动态页刷新应拉到 busy');
    await until(
        tester,
        () => find.textContaining('正在写一条新动态').evaluate().isNotEmpty,
        reason: 'busy 态应显示正在写');

    // 忙碌中手动刷新：又拉到 busy，不许再叠一条 watch 链。
    // 点击放 runAsync 里让这次加载真完成（fake 区会冻住 IO 完成，
    // watch 先醒多拉一次，那是测试区假象不是应用行为）。
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('刷新'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump();
    expect(aHits, greaterThanOrEqualTo(3), reason: '手动刷新应真拉一次');

    // 写完后旧 watch 链作废；叠链的话 3 秒后还会多拉
    await settleReal(tester, 3600);
    expect(aHits, 4, reason: 'watch 只许一条链，写完即停');
    expect(find.text('甲写的新一条'), findsOneWidget);
    expect(find.textContaining('正在写一条新动态'), findsNothing);

    await settleReal(tester, 3300);
    expect(aHits, 4, reason: '写完后 watch 应停，不再轮询');

    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('动态 watch 途中切角色：旧链作废，不拉不覆盖新角色', (tester) async {
    engine.onMoments = (cid) async {
      if (cid == 'char-a') {
        return {
          'ok': true,
          'busy': true,
          'items': [_moment('m-a', 'char-a', '甲写的第一条')],
        };
      }
      return {
        'ok': true,
        'busy': false,
        'items': [_moment('m-b', 'char-b', '乙写的第一条')],
      };
    };

    await pumpHome(tester);
    await tester.tap(find.text('动态').last);
    await until(tester, () => engine.momentsHits.contains('char-a'),
        reason: '甲应进入正在写状态');
    await settleReal(tester, 300);
    expect(find.textContaining('正在写一条新动态'), findsOneWidget);

    await tester.runAsync(() => CharacterStore.I.switchTo('char-b'));
    await until(tester, () => engine.momentsHits.contains('char-b'),
        reason: '切角色应拉乙写的第一条');
    await settleReal(tester, 400);
    expect(find.text('乙写的第一条'), findsOneWidget);
    expect(find.textContaining('正在写一条新动态'), findsNothing,
        reason: '甲的忙碌态不许标到乙头上');
    final hitsAfterSwitch = List.of(engine.momentsHits);

    // 甲的 watch 本该 3 秒后醒来：作废后不许再发请求、不许覆盖乙
    await settleReal(tester, 3600);
    expect(engine.momentsHits, hitsAfterSwitch, reason: '旧 watch 链切角色后应作废');
    expect(find.text('乙写的第一条'), findsOneWidget);
    expect(find.text('甲写的第一条'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('消息加载中切角色：排队补拉新角色，旧结果不覆盖不卡转圈', (tester) async {
    CharacterStore.I.resetForTest([
      _char('char-a', '甲', sessionIds: ['s-a']),
      _char('char-b', '乙', sessionIds: ['s-b']),
    ], 'char-a', mainId: 'char-a');
    final sessionsGate = Completer<Map<String, dynamic>>();
    engine.onSessions = (cid) async {
      if (cid == 'char-a') return sessionsGate.future;
      return {
        'ok': true,
        'bound': 's-b',
        'items': [
          {'sessionId': 's-b', 'title': '乙的聊天', 'updatedAt': 2},
        ],
      };
    };

    await pumpHome(tester);
    await until(tester, () => engine.sessionsHits.contains('char-a'),
        reason: '甲的会话请求应在飞行途中');

    // 飞行途中切到乙：补拉排队，不并行乱拉
    await tester.runAsync(() => CharacterStore.I.switchTo('char-b'));
    await tester.pump();
    expect(engine.sessionsHits, ['char-a'], reason: '旧请求没结束前排队等补拉');

    // 放行甲的旧结果：不许覆盖乙，且必须自动补拉乙（不等手动刷新）
    sessionsGate.complete({
      'ok': true,
      'bound': 's-a',
      'items': [
        {'sessionId': 's-a', 'title': '甲的聊天', 'updatedAt': 1},
      ],
    });
    await until(tester, () => engine.sessionsHits.contains('char-b'),
        reason: '旧会话回包后应立刻补拉乙');
    await settleReal(tester, 400);

    expect(find.text('乙的聊天'), findsOneWidget);
    expect(find.text('甲的聊天'), findsNothing, reason: '旧角色会话不许串到乙');
    expect(find.byType(CircularProgressIndicator), findsNothing,
        reason: '_loading 不许卡住转圈');

    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
