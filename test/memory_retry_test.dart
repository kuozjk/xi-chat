// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/memory_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

// 回归：记忆页「已连接但没拉到」共 0 条、重试没用。
// 拉取失败要把真原因说出来；重试要真再拉并更新状态；
// 引擎如实回真空时横幅撤掉，0 条就是真 0 条。

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  HttpServer? server;
  var mode = 'fail';
  var memoryCalls = 0;

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_mem_retry').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => call.method == 'getOwnPin' ? '1234' : null);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      final path = req.uri.path;
      await utf8.decoder.bind(req).join();
      if (path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi=test; Path=/');
        req.response.write(jsonEncode({'ok': true}));
      } else if (path == '/api/memory') {
        memoryCalls++;
        if (mode == 'fail') {
          req.response.statusCode = 500;
          req.response.write(jsonEncode({
            'ok': false,
            'error': '记忆文件内容坏了，没敢当成空的。先从备份恢复，或重启引擎再试。'
          }));
        } else if (mode == 'empty') {
          req.response
              .write(jsonEncode({'ok': true, 'items': [], 'total': 0}));
        } else {
          req.response.write(jsonEncode({
            'ok': true,
            'items': [
              {
                'id': 'r1',
                'characterId': '',
                'text': '引擎里真有的记忆',
                'at': '2027-01-01T08:00:00.000Z',
                'category': '',
                'tags': <String>[],
              }
            ],
            'total': 1,
          }));
        }
      } else {
        req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });
  });

  tearDownAll(() async {
    XiApi.debugSetBaseForTest(null);
    await server?.close(force: true);
  });

  Future<void> settle(WidgetTester tester) async {
    // 点按触发后，假时钟超时（如 ensure 的 2 秒上限）和真实 HTTP/文件
    // IO 要交替推进，多轮 pump+runAsync 直到这次加载真正跑完。
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 400)));
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('memory: failure names cause, retry really reloads',
      (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const MemoryPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));

    // 失败：原因上屏，不假报「还没有记忆」
    expect(find.textContaining('记忆没拉到'), findsOneWidget);
    expect(find.textContaining('记忆文件内容坏了'), findsOneWidget);
    expect(find.textContaining('引擎那份还没拉到'), findsOneWidget);
    expect(find.text('还没有记忆'), findsNothing);
    expect(find.textContaining('共 0 条'), findsOneWidget);
    final callsBefore = memoryCalls;
    expect(callsBefore, greaterThan(0));

    // 引擎恢复且真空：点重试真再拉，横幅撤掉，0 条如实显示
    mode = 'empty';
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(memoryCalls, greaterThan(callsBefore));
    expect(find.textContaining('记忆没拉到'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.text('还没有记忆'), findsOneWidget);
    expect(find.textContaining('共 0 条'), findsOneWidget);

    // 引擎有记忆：刷新真拉到并显示
    mode = 'items';
    await tester.tap(find.byTooltip('刷新记忆'));
    await settle(tester);
    expect(find.textContaining('引擎里真有的记忆'), findsOneWidget);
    expect(find.textContaining('共 1 条'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // HttpClient 30 秒空闲定时器走完，测试框架才不报 pending timer
    await tester.pump(const Duration(seconds: 31));
  });
}
