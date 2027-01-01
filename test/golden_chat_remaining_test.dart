// ignore_for_file: unnecessary_overrides
// 聊天/角色/记忆/动态剩余按钮查修截图：高级菜单标注、自动目标不可用、
// 压缩不写死百分比、拍一拍失败不假成功、动态离线置灰、我的真统计、
// 真头像、自定义声音。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

/// 假引擎：自动目标不可用、先出方案是软提醒（native=false）、
/// 压缩可用但不报百分比、拍一拍忙碌失败。
class _FakeEngine {
  HttpServer? _server;
  final List<String> requests = [];
  bool planActive = true;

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
            json({'ok': true, 'sessionId': 'sess-1'});
          case '/api/session/new':
            json({'ok': true, 'sessionId': 'sess-1'});
          case '/api/history':
            json({
              'ok': true,
              'sessionId': 'sess-1',
              'messages': [
                {
                  'id': 'm1',
                  'role': 'assistant',
                  'text': '在呢，今天想聊点什么？',
                  'time': DateTime.now().millisecondsSinceEpoch,
                }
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
          case '/api/plan':
            if (req.method == 'POST') {
              planActive = (jsonDecode(body) as Map)['active'] == true;
            }
            json({
              'ok': true,
              'active': planActive,
              'native': false,
              'pending': false
            });
          case '/api/compact':
            json({'ok': true, 'available': true});
          case '/api/pat':
            json({'ok': false, 'error': '角色这会儿正忙着，等一会儿再拍'}, 409);
          case '/api/approvals':
            json({'ok': true, 'items': const [], 'autoAllow': false});
          case '/api/queue':
            json({'ok': true, 'items': const []});
          case '/api/permission':
            json({'ok': true, 'current': ''});
          case '/api/mood':
            json({'ok': true, 'mood': '平稳', 'energy': '还行'});
          case '/api/memory':
            json({'ok': true, 'items': const []});
          case '/api/model':
            json({'ok': true, 'selected': null});
          case '/api/moments':
            json({'ok': true, 'busy': false, 'items': const []});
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

Future<void> _loadFonts() async {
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
}

MaterialApp _app(Widget home) {
  final theme = xiTheme(true);
  return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'),
          popupMenuTheme: theme.popupMenuTheme.copyWith(
              labelTextStyle: const WidgetStatePropertyAll(
                  TextStyle(fontFamily: 'NotoSansCJK')))),
      home: home);
}

void _view(WidgetTester tester) {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

void main() {
  late _FakeEngine engine;
  late String cid;

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_chat_rest_g').path;
    await _loadFonts();
    // 当前角色带真头像文件 + 自定义声音 + 会话
    final ch = CharacterStore.I.profile;
    cid = ch.id;
    ch.name = '小汐';
    ch.voiceId = 'alloy';
    ch.sessionIds = ['sess-1'];
    ch.activeSessionId = 'sess-1';
    final dir = Directory('${XiPaths.dir}/avatars');
    await dir.create(recursive: true);
    final avatar = File('${dir.path}/$cid.png');
    // 1x1 蓝色 PNG
    await avatar.writeAsBytes(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
    ch.avatarPath = avatar.path;
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('喜欢热美式', characterId: cid);
    await LocalMemoryStore.add('周末去看海', characterId: cid);
    await MomentsCache.save(cid, [
      {
        'id': 'mo1',
        'by': 'xi',
        'text': '今天去看了海，风把头发吹得乱七八糟。',
        'time': DateTime.now().millisecondsSinceEpoch - 3600000,
        'liked': false,
        'characterId': cid,
        'comments': const [],
      }
    ]);
  });

  tearDownAll(() async {
    await engine.stop();
  });

  testWidgets('chat advanced: goal unavailable, plan soft note, compact',
      (tester) async {
    _view(tester);
    engine = _FakeEngine();
    await tester.runAsync(() async {
      await engine.start();
      await tester.pumpWidget(_app(const ChatPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0;
        i < 30 && find.textContaining('不是硬拦截').evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 500)));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('在呢'), findsOneWidget);
    // 先出方案软提醒标注在横条上
    expect(find.textContaining('不是硬拦截'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-01-chat.png');
    // 拍一拍失败：不显示「你拍了拍」，给忙碌反馈
    final avatarCenter =
        tester.getCenter(find.byType(CharacterAvatar).first);
    await tester.runAsync(() async {
      final gesture = await tester.startGesture(avatarCenter);
      await gesture.up();
      await Future.delayed(const Duration(milliseconds: 60));
      final gesture2 = await tester.startGesture(avatarCenter);
      await gesture2.up();
      await Future.delayed(const Duration(milliseconds: 800));
    });
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('正忙着').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('你 拍了拍'), findsNothing);
    expect(find.textContaining('正忙着'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-02-pat-fail.png');
    await tester.pump(const Duration(seconds: 5));
    // 高级菜单：自动目标暂不可用置灰、先出方案标注
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级功能…'));
    await tester.pumpAndSettle();
    expect(find.text('暂不可用'), findsOneWidget);
    expect(find.textContaining('当前引擎还不支持'), findsOneWidget);
    expect(find.textContaining('靠提醒先给方案'), findsWidgets);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-03-advanced.png');
    // 点自动目标：说明弹窗，不是填完才失败
    await tester.tap(find.text('自动目标'));
    await tester.pumpAndSettle();
    expect(find.text('自动目标还用不了'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-04-goal-unavailable.png');
    await tester.tap(find.text('知道了'));
    await tester.pump(const Duration(milliseconds: 400));
    // 压缩弹窗：没有写死百分比。上下文批次改版后，假引擎只报
    // available、不报 usage/window，弹窗须明说用量与窗口上限不知道、
    // 不乱写百分比（旧文案「不乱写数字」已随改版换掉）。
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级功能…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上下文与压缩'));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('80%'), findsNothing);
    expect(find.textContaining('16%'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('当前上下文用量还不知道'), findsOneWidget);
    expect(find.textContaining('模型窗口上限不知道'), findsOneWidget);
    expect(find.textContaining('就不乱写百分比'), findsOneWidget);
    await tester.pumpAndSettle();
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-05-compact.png');
    await tester.tap(find.text('关'));
    await tester.pump(const Duration(seconds: 35));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 35));
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('moments offline grey + mine real stats', (tester) async {
    _view(tester);
    await tester.runAsync(() async {
      await engine.stop();
      await tester.pumpWidget(_app(const HomePage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('动态').last);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('今天去看了海'), findsOneWidget);
    // 离线赞/评论置灰禁用
    TextButton btn(String label) => tester.widget<TextButton>(find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is TextButton)));
    expect(btn('赞').onPressed, isNull);
    expect(btn('评论').onPressed, isNull);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-06-moments-offline.png');
    await tester.tap(find.text('我的').last);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本机 2 条'), findsOneWidget);
    expect(find.text('正在'), findsNothing);
    expect(find.textContaining('离线，心情看不到'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-rest-07-mine.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('characters real avatar + custom voice edit', (tester) async {
    _view(tester);
    await tester.pumpWidget(_app(const CharactersPage()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('自定义声音（alloy）'), findsOneWidget);
    // 不做像素 golden：基准图是二进制、无法经连接器进仓库，本地与 CI
    // 字体环境也不完全一致，角色音色简化这类预期 UI 变化会误报。
    // 改用结构/文案断言覆盖同一意图：真头像、自定义音色显示与可编辑。
    expect(find.byType(CharacterAvatar), findsWidgets);
    await tester.tap(find.text('编辑资料'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -500), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    // 声音只有一个权威处（声音设置）：编辑资料只展示当前声音并指路，
    // 不再重复放三种选择和自定义音色名输入框。
    expect(find.text('这个角色的声音'), findsOneWidget);
    expect(find.textContaining('声音只在声音设置里改'), findsOneWidget);
    expect(find.text('去声音设置'), findsOneWidget);
    expect(find.text('自定义音色名（不懂就别填）'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });
}
