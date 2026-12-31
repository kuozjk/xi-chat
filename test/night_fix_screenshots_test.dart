// 2026-12-31 夜真机反馈修复的渲染截图（附件菜单/聊天设置/权限重进）。
// 只在 UPDATE_GOLDENS=1 时写图，平时跳过，不进 CI 像素对比。
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/permission/permission_cache.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

const _dir = '../goals/xi-chat/files/screenshots-fix-20261231-night';

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_dir).createSync(recursive: true);
    File('$_dir/$name').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void _json(HttpRequest req, Object body) {
  req.response.headers.contentType = ContentType.json;
  req.response.write(jsonEncode(body));
}

void main() {
  final enabled = Platform.environment['UPDATE_GOLDENS'] == '1';
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_night_shot').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => switch (call.method) {
                  'getOwnPin' => '1234',
                  'deviceTimeZone' => 'Asia/Shanghai',
                  _ => null,
                });
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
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

  Future<void> serve() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      switch (req.uri.path) {
        case '/api/login':
          req.response.headers.add('set-cookie', 'xi_session=abc; Path=/');
          _json(req, {'ok': true});
        case '/api/proactive':
          _json(req, {
            'ok': true,
            'proactive': {'on': true, 'tasksKnown': true, 'tasks': 3}
          });
        case '/api/permission':
          _json(req, {
            'ok': true,
            'current': 'danger-full-access',
            'defaultPreset': 'workspace-write'
          });
        case '/api/approvals':
          _json(req, {'ok': true, 'log': []});
        case '/api/channels':
          _json(req, {
            'ok': true,
            'channels': [
              {'keyConfigured': true}
            ]
          });
        default:
          _json(req, {'ok': true});
      }
      await req.response.close();
    });
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server.port}');
    await XiApi.I.login('1234');
    KeyStatus.I.debugSet(KeyState.ok);
  }

  Widget app(GlobalKey key, Widget home) {
    final theme = xiTheme(true);
    return RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
        home: home,
      ),
    );
  }

  testWidgets('截图：附件菜单/聊天设置主动找你/权限重进', (tester) async {
    if (!enabled) return;
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();

    // 附件菜单（底部 sheet 形态）
    await tester.pumpWidget(app(
        key,
        Scaffold(
          backgroundColor: const Color(0xFF0B1622),
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatAttachMenuSheet(onAction: (_) {}),
          ),
        )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('生成视频'), findsOneWidget);
    await _shot(tester, key, 'attach-menu.png');

    await tester.runAsync(() async {
      await serve();
      await PermissionCache.save(
          current: 'danger-full-access',
          defaultPreset: 'workspace-write',
          log: const []);
      await tester.pumpWidget(app(key, const ChatSettingsPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 100));
    await _shot(tester, key, 'chat-settings-proactive.png');

    await tester.runAsync(() async {
      await tester.pumpWidget(app(key, const PermissionPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('当前'), findsOneWidget);
    await _shot(tester, key, 'permission-reenter.png');
  });
}
