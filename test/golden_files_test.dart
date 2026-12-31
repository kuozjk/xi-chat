// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/files_page.dart';
import 'package:xi_chat/files/files_cache.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_files').path;
    await FilesCache.save({
      '': [
        {'name': '笔记', 'path': '/ws/笔记', 'type': 'dir', 'size': 0, 'mtime': 0},
        {'name': '计划.md', 'path': '/ws/计划.md', 'type': 'file', 'size': 2048, 'mtime': 0},
      ],
    });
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

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const FilesPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('files offline shows cache, no spinner', (tester) async {
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('笔记'), findsOneWidget);
    expect(find.text('计划.md'), findsOneWidget);
    expect(find.text('1 个文件夹 · 1 个文件'), findsOneWidget);
    // 重复说明已删：不再堆离线长句、不再给文件夹写一遍「文件夹」
    expect(find.textContaining('先看本机记录'), findsNothing);
    expect(find.text('文件夹'), findsNothing);
    // 不露完整路径
    expect(find.textContaining('/ws/'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/files-offline.png');
  });

  testWidgets('files online, open file dialog', (tester) async {
    HttpServer? server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/files') {
          req.response.write(jsonEncode({
            'ok': true,
            'path': '/ws',
            'items': [
              {'name': '笔记', 'path': '/ws/笔记', 'type': 'dir', 'size': 0, 'mtime': 0},
              {'name': '计划.md', 'path': '/ws/计划.md', 'type': 'file', 'size': 2048, 'mtime': 0},
            ],
          }));
        } else if (req.uri.path == '/api/file') {
          req.response.write(jsonEncode(
              {'ok': true, 'content': '第一行\n第二行', 'binary': false}));
        } else {
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'ok': false, 'error': 'not found'}));
        }
        await req.response.close();
      });
    });
    addTearDown(() {
      XiApi.debugSetBaseForTest(null);
      server?.close(force: true);
    });

    await pump(tester);
    expect(find.text('已连接'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('计划.md'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('第一行'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('文本 · 2.0 KB'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/files-open.png');
  });
}
