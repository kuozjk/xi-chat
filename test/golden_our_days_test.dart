// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/our_days/our_days_cache.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

int _daysAgo(int days, [int hour = 12]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days, hour)
      .millisecondsSinceEpoch;
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_our_days').path;
    CharacterStore.I.resetForTest([
      CharacterProfile(
          id: 'char-a',
          templateId: 'gentle',
          name: '阿澜',
          callUser: '你',
          selfCall: '我',
          personaText: '你是阿澜'),
      CharacterProfile(
          id: 'char-b',
          templateId: 'lively',
          name: '小满',
          callUser: '你',
          selfCall: '我',
          personaText: '你是小满'),
    ], 'char-a');
    await File('${XiPaths.dirOverride}/local_memories.json')
        .writeAsString(jsonEncode([
      {
        'id': 'local-today',
        'characterId': 'char-a',
        'text': '今天一起把新应用的页面一张张看完，子页也不能落下。',
        'createdAt': _daysAgo(0, 9),
        'updatedAt': _daysAgo(0, 9),
      },
      {
        'id': 'local-other',
        'characterId': 'char-b',
        'text': '别的角色的回忆不该出现在这里',
        'createdAt': _daysAgo(0, 10),
        'updatedAt': _daysAgo(0, 10),
      },
    ]));
    await OurDaysCache.save('char-a', [
      {
        'id': 'cache-yesterday',
        'text': '昨天说好，颜色圆角间距都要全局统一，不等提醒。',
        'at': _daysAgo(1, 21),
        'category': '约定',
      },
      {
        'id': 'cache-duplicate',
        'text': '昨天说好，颜色圆角间距都要全局统一，不等提醒。',
        'at': _daysAgo(1, 21),
        'category': '约定',
      },
      {
        'id': 'cache-first',
        'text': '第一次聊起想做一个像真人一样的聊天应用。',
        'at': _daysAgo(10, 20),
        'category': '开始',
      },
    ]);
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
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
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
          home: const OurDaysPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('our days offline shows local and cache grouped, no spinner',
      (tester) async {
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('离线 · 本机回忆'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('和阿澜在一起'), findsOneWidget);
    expect(find.text('11'), findsOneWidget);
    expect(find.text('3 条回忆'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);
    expect(find.textContaining('颜色圆角间距'), findsOneWidget);
    expect(find.textContaining('别的角色的回忆'), findsNothing);
    expect(find.text('只有你们俩知道的小事'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/our-days-offline.png');
    await tester.tap(find.textContaining('颜色圆角间距'));
    await tester.pumpAndSettle();
    expect(find.text('这条回忆'), findsOneWidget);
    expect(find.text('引擎记忆'), findsOneWidget);
    expect(find.text('约定'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/our-days-detail.png');
  });

  testWidgets('our days online merges current character only', (tester) async {
    HttpServer? server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/api/memory') {
          req.response.write(jsonEncode({
            'ok': true,
            'items': [
              {
                'id': 'remote-new',
                'text': '连上引擎后新记下的一件事。',
                'at': _daysAgo(0, 11),
                'characterId': 'char-a',
              },
              {
                'id': 'remote-other',
                'text': '引擎里别的角色回忆也不能串过来',
                'at': _daysAgo(0, 11),
                'characterId': 'char-b',
              },
            ],
          }));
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
    expect(find.textContaining('新记下的一件事'), findsOneWidget);
    expect(find.textContaining('别的角色回忆也不能串'), findsNothing);
    expect(find.text('2 条回忆'), findsOneWidget);
  });
}
