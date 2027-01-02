// ignore_for_file: unnecessary_overrides
// 三处修复的回归：
// 3 关心页主动开关乐观生效+队列不吞+失败回滚；
// 4 敏感名单已装应用点选（搜索/勾选/默认只读/高级露包名）；
// 7 同一条消息通知/未读只提醒一次（跨连接、重放、重启）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/audio/xi_notify.dart';
import 'package:xi_chat/life/sensitive_apps.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  late Directory dir;
  final channelCalls = <MethodCall>[];

  setUpAll(() {
    // XiApi 的 HttpClient 是单例、首次访问时按当时的 HttpOverrides 建：
    // 必须在任何测试碰它之前就换成真 HTTP，不然假引擎请求全被 mock 掉。
    HttpOverrides.global = _RealHttpOverrides();
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_fix347');
    XiPaths.dirOverride = dir.path;
    XiNotify.debugResetUnread();
    channelCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      channelCalls.add(call);
      switch (call.method) {
        case 'getOwnPin':
          return '1234';
        case 'deviceTimeZone':
          return 'Asia/Shanghai';
        case 'installedApps':
          return [
            {'name': '微信', 'package': 'com.tencent.mm', 'icon': null},
            {'name': '示例银行', 'package': 'com.example.bank', 'icon': null},
            {
              'name': '示例游戏',
              'package': 'com.example.game',
              'icon': Uint8List.fromList(const [
                137,
                80,
                78,
                71,
                13,
                10,
                26,
                10,
                0,
                0,
                0,
                13,
                73,
                72,
                68,
                82,
                0,
                0,
                0,
                1,
                0,
                0,
                0,
                1,
                8,
                6,
                0,
                0,
                0,
                31,
                21,
                196,
                137,
                0,
                0,
                0,
                10,
                73,
                68,
                65,
                84,
                120,
                156,
                99,
                0,
                1,
                0,
                0,
                5,
                0,
                1,
                13,
                10,
                45,
                180,
                0,
                0,
                0,
                0,
                73,
                69,
                78,
                68,
                174,
                66,
                96,
                130
              ])
            },
          ];
        case 'notify':
          return true;
        case 'reminderList':
          return const [];
        case 'isAccessibilityEnabled':
          return false;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    XiNotify.debugResetUnread();
    XiApi.debugSetBaseForTest(null);
    XiPaths.dirOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), null);
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  group('7 通知去重', () {
    test('同一条消息未读只计一次，重启后重放也不再计', () async {
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isTrue);
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isFalse);
      expect(XiNotify.unread.value, 1);

      // 模拟重启：内存清掉，只靠落盘的已提醒集合
      XiNotify.debugResetUnread();
      await XiNotify.loadUnread();
      expect(XiNotify.unread.value, 1, reason: '未读本身要读回来');
      expect(await XiNotify.markUnread('chat-a', messageId: 'm1'), isFalse,
          reason: '重启后重放同一条不能再涨未读');
      expect(XiNotify.unread.value, 1);
    });

    test('系统通知同一 dedupKey 只弹一次，且把键传给原生派生稳定 id', () async {
      expect(await XiNotify.show('汐', '在吗', dedupKey: 'm1'), isTrue);
      expect(await XiNotify.show('汐', '在吗', dedupKey: 'm1'), isFalse,
          reason: '另一条 SSE 连接送达同一条不能再弹');
      final notifies = channelCalls.where((c) => c.method == 'notify').toList();
      expect(notifies, hasLength(1));
      expect((notifies.single.arguments as Map)['dedupKey'], 'msg:m1');

      // 重启后重放也不弹
      XiNotify.debugResetUnread();
      expect(await XiNotify.show('汐', '在吗', dedupKey: 'm1'), isFalse);
      expect(channelCalls.where((c) => c.method == 'notify'), hasLength(1));
    });

    test('审批通知按审批 id 去重，和消息不串', () async {
      expect(
          await XiNotify.show('汐', '有点事想请你点头',
              channel: 'alert', dedupKey: 'a1'),
          isTrue);
      expect(
          await XiNotify.show('汐', '有点事想请你点头',
              channel: 'alert', dedupKey: 'a1'),
          isFalse,
          reason: '重连重发同一审批不能再弹');
      expect(
          await XiNotify.show('汐', '有点事想请你点头',
              channel: 'alert', dedupKey: 'a2'),
          isTrue);
    });

    test('正看着时收到/重放历史只认领，之后不再补弹不补未读', () async {
      await XiNotify.markSeen('m-old');
      expect(await XiNotify.markUnread('chat-a', messageId: 'm-old'), isFalse);
      expect(await XiNotify.show('汐', '旧消息', dedupKey: 'm-old'), isFalse);
      expect(XiNotify.unread.value, 0);
      expect(channelCalls.where((c) => c.method == 'notify'), isEmpty);
    });

    test('没消息 id 时用聊天+时间+正文拼键，同文不同时不误杀', () {
      final a = notifyDedupKeyForMessage({'time': 100}, 'chat-a', '嗯');
      final b = notifyDedupKeyForMessage({'time': 100}, 'chat-a', '嗯');
      final c = notifyDedupKeyForMessage({'time': 200}, 'chat-a', '嗯');
      expect(a, b);
      expect(a, isNot(c));
      expect(notifyDedupKeyForMessage({'id': 'm9', 'time': 100}, 'chat-a', '嗯'),
          'm9');
    });
  });

  group('4 敏感名单纯逻辑', () {
    test('解析已装应用：坏行跳过、同包名去重、按名排', () {
      final apps = parseInstalledApps([
        {'name': '游戏', 'package': 'com.example.game'},
        {'name': '', 'package': 'com.example.bank'},
        {'name': '重复', 'package': 'COM.EXAMPLE.GAME'},
        {'name': '坏行'},
        '不是 Map',
      ]);
      expect(apps.map((a) => a.packageName),
          ['com.example.bank', 'com.example.game']);
      expect(apps.first.name, 'com.example.bank', reason: '没名字退回包名');
      expect(parseInstalledApps(null), isEmpty);
      expect(parseInstalledApps('坏了'), isEmpty);
    });

    test('搜索按应用名和包名都能找', () {
      final apps = parseInstalledApps([
        {'name': '示例银行', 'package': 'com.example.bank'},
        {'name': '示例游戏', 'package': 'com.example.game'},
      ]);
      expect(filterInstalledApps(apps, '银行').single.packageName,
          'com.example.bank');
      expect(filterInstalledApps(apps, 'GAME').single.name, '示例游戏');
      expect(filterInstalledApps(apps, '没有'), isEmpty);
      expect(filterInstalledApps(apps, ' '), hasLength(2));
    });

    test('默认名单显示应用名不显示包名，没装也有兜底名', () {
      expect(sensitiveAppDisplayName('com.tencent.mm', const []), '微信');
      expect(sensitiveAppDisplayName('com.eg.android.AlipayGphone', const []),
          '支付宝');
      final apps = parseInstalledApps([
        {'name': '微信（分身）', 'package': 'com.tencent.mm'},
      ]);
      expect(sensitiveAppDisplayName('com.tencent.mm', apps), '微信（分身）',
          reason: '装了的以真名为准');
      expect(sensitiveAppDisplayName('com.gone.app', const []), 'com.gone.app');
    });
  });

  group('3+4 关心页 widget', () {
    late HttpServer server;
    late Map<String, dynamic> cfg;
    final postBodies = <Map<String, dynamic>>[];
    final postGates = <Completer<void>>[];
    var failNextPost = false;

    Future<void> startEngine() async {
      cfg = {
        'on': true,
        'careLevel': 'normal',
        'dailyMax': 2,
        'quietToday': false,
        'selfLife': false,
        'longTerm': false,
        'learn': false,
        'companionWatch': false,
        'tasks': 2,
        'tasksKnown': true,
        'taskLabels': ['中午', '晚上'],
        'timeZone': 'Asia/Shanghai',
      };
      postBodies.clear();
      postGates.clear();
      failNextPost = false;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        void json(Object data, [int code = 200]) {
          req.response.statusCode = code;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(data));
        }

        try {
          if (req.uri.path == '/api/login') {
            req.response.headers.set('set-cookie', 'xi=test; Path=/');
            json({'ok': true});
          } else if (req.uri.path == '/api/proactive' && req.method == 'GET') {
            json({'proactive': cfg});
          } else if (req.uri.path == '/api/proactive' && req.method == 'POST') {
            final decoded = Map<String, dynamic>.from(jsonDecode(body) as Map);
            postBodies.add(decoded);
            final gate = Completer<void>();
            postGates.add(gate);
            await gate.future;
            if (failNextPost) {
              failNextPost = false;
              json({'ok': false, 'error': '引擎忙'}, 500);
            } else {
              cfg = {...cfg, ...decoded};
              json({'proactive': cfg});
            }
          } else {
            json({'ok': true});
          }
        } finally {
          await req.response.close();
        }
      });
    }

    Future<void> pumpPage(WidgetTester tester) async {
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const LifeAssistantPage(),
        ));
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await tester.pump();
    }

    Finder switchFor(String title) {
      final row =
          find.ancestor(of: find.text(title), matching: find.byType(Row)).first;
      return find.descendant(of: row, matching: find.byType(XiSwitch));
    }

    bool switchValue(WidgetTester tester, String title) =>
        tester.widget<XiSwitch>(switchFor(title)).value;

    /// 真 HTTP 和假时钟要交替推进：pump 刷通道/微任务，
    /// runAsync 让真请求跑完一程。
    Future<void> settleReal(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)));
      }
      await tester.pump();
    }

    testWidgets('主动开关点下立即变，连点排队不吞，失败回滚', (tester) async {
      await tester.runAsync(startEngine);
      addTearDown(() => server.close(force: true));
      await pumpPage(tester);
      for (var i = 0; i < 10 && find.text('已开').evaluate().isEmpty; i++) {
        await settleReal(tester);
      }
      expect(find.text('已开'), findsOneWidget, reason: '主动状态要先和引擎对齐，开关才可点');
      await tester.scrollUntilVisible(find.text('今天别管我'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(switchFor('今天别管我'));
      await tester.pump();
      expect(switchValue(tester, '今天别管我'), isFalse);

      // 点开：引擎还没回（gate 扣着），开关必须已经变了
      await tester.tap(switchFor('今天别管我'));
      await tester.pump();
      expect(switchValue(tester, '今天别管我'), isTrue, reason: '乐观生效，不能等引擎回来才变');
      await settleReal(tester);
      expect(postBodies, hasLength(1));
      expect(postBodies.single['quietToday'], isTrue);

      // 同步中连点关掉：不被 busy 吞，立即变，排队等前一个同步完
      await tester.tap(switchFor('今天别管我'));
      await tester.pump();
      expect(switchValue(tester, '今天别管我'), isFalse, reason: '连续切换不能被吞');
      expect(postBodies, hasLength(1), reason: '第二个还在队列里没发');

      postGates[0].complete();
      await settleReal(tester);
      expect(postBodies, hasLength(2), reason: '队列里的第二个要接着同步');
      expect(postBodies[1]['quietToday'], isFalse);
      expect(switchValue(tester, '今天别管我'), isFalse, reason: '第一个响应不能把连点的结果冲掉');
      postGates[1].complete();
      await settleReal(tester);

      // 同步失败：先乐观变，失败后回滚并明说
      failNextPost = true;
      await tester.tap(switchFor('今天别管我'));
      await tester.pump();
      expect(switchValue(tester, '今天别管我'), isTrue);
      await settleReal(tester);
      expect(postGates, hasLength(3));
      postGates[2].complete();
      await settleReal(tester);
      expect(switchValue(tester, '今天别管我'), isFalse, reason: '同步失败要回滚到点之前的样子');
      expect(find.textContaining('没改成'), findsOneWidget);
      await tester.pump(const Duration(seconds: 35)); // HTTP 空闲连接 30 秒定时器
    });

    testWidgets('敏感名单点选：默认只读显名、搜索勾选、高级露包名、保存同步', (tester) async {
      await tester.runAsync(() async {
        await startEngine();
        await AppPrefs.I.setSensitiveApps('com.example.game,com.gone.app');
      });
      addTearDown(() => server.close(force: true));
      await pumpPage(tester);
      await tester.scrollUntilVisible(find.text('敏感 App 名单'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(find.text('敏感 App 名单'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      // 默认名单显应用名、不露包名
      expect(find.text('微信'), findsOneWidget);
      expect(find.text('支付宝'), findsOneWidget);
      expect(find.text('com.tencent.mm'), findsNothing);
      // 已选的游戏勾着；没找到的旧名单明说保留
      expect(find.text('示例游戏'), findsOneWidget);
      expect(find.text('com.gone.app'), findsOneWidget);
      expect(find.textContaining('没找到这个应用'), findsOneWidget);

      // 搜索过滤后勾上银行
      await tester.enterText(find.byType(TextField).first, '银行');
      await tester.pump();
      expect(find.text('示例银行'), findsOneWidget);
      expect(find.text('示例游戏'), findsNothing);
      await tester.tap(find.text('示例银行'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();

      // 高级才露包名
      await tester.tap(find.text('高级'));
      await tester.pump();
      expect(find.text('com.tencent.mm'), findsOneWidget);
      expect(find.text('com.example.game'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await settleReal(tester);
      final saved = AppPrefs.I.sensitiveApps.split(',').toSet();
      expect(saved, {'com.example.game', 'com.gone.app', 'com.example.bank'});
      final sync =
          channelCalls.where((c) => c.method == 'setPhoneBlocklist').last;
      expect((sync.arguments as Map)['list'], AppPrefs.I.sensitiveApps);
    });
  });
}
