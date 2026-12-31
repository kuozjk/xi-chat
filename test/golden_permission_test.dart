// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/permission/permission_cache.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  setUpAll(() async {
    // 本测试用本机假引擎验在线态，恢复真实 HttpClient（默认被 test binding mock 成 400）
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_perm').path;
    // 固定时间，金图不随运行时刻变
    final now = DateTime(2026, 12, 29, 15).millisecondsSinceEpoch;
    await PermissionCache.save(
      current: 'workspace-write',
      defaultPreset: 'workspace-write',
      log: [
        {'toolName': '改文件', 'decision': 'allowed-once', 'at': now - 3600000, 'auto': false},
        {'toolName': '动手机', 'decision': 'rejected', 'at': now - 7200000, 'auto': false},
        {'toolName': '发消息', 'decision': 'allowed-once', 'at': now - 10800000, 'auto': true},
      ],
    );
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
          home: const PermissionPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('permission offline shows cache, no spinner', (tester) async {
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('当前'), findsOneWidget);
    expect(find.textContaining('连上引擎才能改档'), findsOneWidget);
    // 审批判定文案（旧版图标判定写错、只认 allow）
    expect(find.textContaining('允许了'), findsNWidgets(2));
    expect(find.textContaining('拒绝了'), findsOneWidget);
    expect(find.textContaining('30分钟内放行'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/permission-offline.png');
  });

  testWidgets('permission online, danger needs confirm', (tester) async {
    HttpServer? server;
    var current = 'workspace-write';
    var posts = 0;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/permission' && req.method == 'POST') {
          posts++;
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          current = (body['preset'] ?? current).toString();
          req.response.write(jsonEncode({
            'ok': true,
            'current': current,
            'defaultPreset': 'workspace-write',
          }));
        } else if (req.uri.path == '/api/permission') {
          req.response.write(jsonEncode({
            'ok': true,
            'current': current,
            'defaultPreset': 'workspace-write',
          }));
        } else if (req.uri.path == '/api/approvals') {
          req.response.write(jsonEncode({'ok': true, 'items': [], 'log': []}));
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
    expect(find.text('重试'), findsNothing);

    // 放手干先确认，取消不切换
    await tester.tap(find.text('放手干'));
    await tester.pumpAndSettle();
    expect(find.text('切到「放手干」？'), findsOneWidget);
    expect(find.text('确认切换'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/permission-danger-dialog.png');
    await tester.tap(find.text('算了'));
    await tester.pumpAndSettle();
    expect(current, 'workspace-write');

    // 普通档直接切换并更新当前标记
    await tester.runAsync(() async {
      await tester.tap(find.text('只看看'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(current, 'read-only');
    expect(find.text('当前'), findsOneWidget);
    // 点当前档也要重新应用（显示与实际不一致时靠重选修复），不能没反应
    final postsBefore = posts;
    await tester.runAsync(() async {
      await tester.tap(find.text('只看看'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(posts, postsBefore + 1, reason: '点当前档应重新向引擎应用一次');
    expect(current, 'read-only');
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/permission-online.png');
  });
}
