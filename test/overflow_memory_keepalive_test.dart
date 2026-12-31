import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/chat/model_error.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/our_days/our_days_cache.dart';
import 'package:xi_chat/pages/appearance_page.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/memory_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

const _shotDir =
    '../../goals/xi-chat/files/screenshots-overflow-memory-keepalive';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  final calls = <String>[];
  HttpServer? server;
  var remote = <Map<String, dynamic>>[];

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_overflow_mem').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'getBatteryStatus' => false,
        'requestIgnoreBattery' => 'request',
        'getOwnPin' => '1234',
        _ => null,
      };
    });
    final cid = CharacterStore.I.profile.id;
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('喜欢喝热美式，不吃香菜', characterId: cid);
    await LocalMemoryStore.add('下周三有化学考试', characterId: cid);
    remote = [
      {
        'id': 'remote-1',
        'text': '周末想去看海',
        'at': '2026-12-30T10:00:00.000',
        'category': '日常',
        'tags': <String>[],
      },
    ];
    await OurDaysCache.save(cid, remote);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      final path = req.uri.path;
      calls.add('http:$path');
      final body = await utf8.decoder.bind(req).join();
      if (path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi=test; Path=/');
        req.response.write(jsonEncode({'ok': true}));
      } else if (path == '/api/memory') {
        req.response.write(jsonEncode({'ok': true, 'items': remote}));
      } else if (path == '/api/memory/delete') {
        final id = (jsonDecode(body) as Map)['id'].toString();
        remote = remote.where((e) => e['id'] != id).toList();
        req.response.write(jsonEncode({'ok': true}));
      } else {
        req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });
    final root = Platform.environment['FLUTTER_ROOT'];
    final iconCandidates = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in iconCandidates) {
      final f = File(path);
      if (!await f.exists()) continue;
      final loader = FontLoader('MaterialIcons');
      loader.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await loader.load();
      break;
    }
    for (final family in ['NotoSansCJK', 'Noto Sans CJK SC']) {
      final loader = FontLoader(family);
      var has = false;
      for (final path in [
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
      ]) {
        final f = File(path);
        if (!await f.exists()) continue;
        has = true;
        loader
            .addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
      }
      if (has) await loader.load();
    }
  });

  tearDownAll(() async {
    XiApi.debugSetBaseForTest(null);
    await server?.close(force: true);
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      chipTheme: base.chipTheme.copyWith(
          labelStyle:
              base.chipTheme.labelStyle?.copyWith(fontFamily: 'NotoSansCJK')),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester, Widget page,
      {double scale = 1.3}) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: page,
      ));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  }

  Future<void> shot(WidgetTester tester, String name) =>
      expectGoldenFile(find.byType(MaterialApp), '$_shotDir/$name.png');

  test('model error: each cause named plainly', () {
    expect(classifyModelError('no api key configured').title, '还没填模型钥匙');
    expect(classifyModelError('401 invalid api key').title, '钥匙不对或过期了');
    expect(classifyModelError('403 forbidden').title, contains('没有用这个模型的权限'));
    expect(classifyModelError('model not found').title, contains('不存在'));
    expect(
        classifyModelError('402 insufficient balance').title, contains('余额'));
    expect(classifyModelError('429 rate limit').title, contains('限流'));
    expect(classifyModelError('socket timeout').title, contains('连不上'));
    expect(classifyModelError('503 service unavailable').title, contains('服务'));
    expect(classifyModelError('weird').detail, contains('钥匙、额度还是服务'));
  });

  testWidgets('memory: count search filter edit remote', (tester) async {
    await pump(tester, const MemoryPage());
    expect(find.textContaining('共 3 条'), findsOneWidget);
    expect(find.textContaining('周末想去看海'), findsOneWidget);
    await shot(tester, 'memory');

    await tester.enterText(find.byType(TextField).first, '咖啡');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('没搜到'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '热美式');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('喜欢喝热美式'), findsOneWidget);
    expect(find.textContaining('周末想去看海'), findsNothing);
    await tester.tap(find.byTooltip('清掉搜索'));
    await tester.pump(const Duration(milliseconds: 300));

    // 引擎记忆也能改：改完旧条从引擎删掉，只剩新条。
    final remoteCard = find.ancestor(
        of: find.textContaining('周末想去看海'), matching: find.byType(Row));
    await tester.tap(find.descendant(
        of: remoteCard.first, matching: find.byIcon(Icons.edit_outlined)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '周末想去看海，带相机');
    expect(find.text('周末想去看海，带相机'), findsOneWidget);
    await tester.ensureVisible(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 300));
    // 保存后的落盘/HTTP 是真异步，放真实时钟里跑完再回假时钟断言。
    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(
        () => Future.delayed(const Duration(seconds: 2)));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('改这条记忆'), findsNothing,
        reason: '保存后弹窗应关掉 calls=$calls');
    for (var i = 0; i < 12; i++) {
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(find.textContaining('带相机'), findsOneWidget, reason: 'calls=$calls');
    expect(remote, isEmpty, reason: 'calls=$calls');
    expect(find.textContaining('带相机'), findsOneWidget);
    expect(find.textContaining('共 3 条'), findsOneWidget);
    await tester.pump(const Duration(seconds: 31));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keepalive row really taps through', (tester) async {
    await pump(tester, const SettingsPage());
    final row = find.text('后台保活设置');
    await tester.scrollUntilVisible(row, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('未放行'), findsOneWidget);
    await shot(tester, 'settings-keepalive');
    await tester.tap(row);
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, contains('requestIgnoreBattery'));
    expect(find.textContaining('系统弹窗里选允许'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('screenshots: appearance-en browser welcome', (tester) async {
    await tester.runAsync(() => AppPrefs.I.setLanguage('en'));
    try {
      await pump(tester, const AppearancePage());
      expect(find.text('Preview'), findsOneWidget);
      await shot(tester, 'appearance-en');
    } finally {
      await tester.runAsync(() => AppPrefs.I.setLanguage('zh_CN'));
    }
    await pump(tester, const BrowserPage(webViewEnabled: false));
    expect(find.text('发给角色看'), findsOneWidget);
    await shot(tester, 'browser');
    await pump(tester, const WelcomePage(), scale: 1.0);
    await tester.tap(find.text('下一步'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('创建角色'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, 'welcome-step2');
    await pump(tester, const VoicePage());
    expect(find.textContaining('只能朗读'), findsWidgets);
    await shot(tester, 'voice-plain');
    await pump(
        tester,
        CharacterEditPage(character: CharacterStore.I.profile));
    // 声音已收敛到声音设置一处权威：编辑页只显示当前声音并指路，
    // 不再重复放「自定义声音」选项（旧标题「这个角色用什么声音」已改）。
    final voiceTitle = find.text('这个角色的声音');
    await tester.scrollUntilVisible(voiceTitle, 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('声音只在声音设置里改'), findsOneWidget);
    expect(find.text('去声音设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, 'character-voice-plain');
    await tester.pump(const Duration(seconds: 31));
  });
}
