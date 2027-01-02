// ignore_for_file: unnecessary_overrides
// 真机截图回归（2027-01-01 22:17-22:24，窄屏 + 大字号）：
// 1 消息页当前角色卡标题省略、「已连接」胶囊被挤成大圆圈只剩「已」
// 2 我的页「此刻」三列粘连（挺有精神0条）、全部角色入口描述竖排挤
// 3 全部角色卡 RIGHT OVERFLOW 3.2px、「编辑资料」截断
// 6 我们的日子「这条回忆」弹窗三个按钮没字（空胶囊）
// 统一用 320 宽（真机大显示尺寸下逻辑宽约 307-320）+ textScaler 1.6
// pump，断言无溢出异常且关键文字
// 没有被省略号截断（RenderParagraph.didExceedMaxLines 为 false）。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';
import 'golden_helper.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  HttpServer? server;
  late Directory dir;
  late CharacterProfile xi;

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    // 真字体量宽，避免测试字体把每个字算成方块掩盖/放大截断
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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_bigfont_');
    XiPaths.dirOverride = dir.path;
    xi = CharacterProfile(
      id: 'char-xi',
      templateId: 'xi',
      name: '汐',
      callUser: '哥',
      selfCall: '汐',
      personaText: '你是汐',
      voiceId: 'system',
    );
    CharacterStore.I.resetForTest([xi], 'char-xi', mainId: 'char-xi');
    await LocalMemoryStore.load();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      switch (req.uri.path) {
        case '/api/login':
          req.response.headers.set('set-cookie', 'xi=test; Path=/');
          req.response.write(jsonEncode({'ok': true}));
        case '/api/mood':
          req.response
              .write(jsonEncode({'ok': true, 'mood': '平稳', 'energy': '挺有精神'}));
        case '/api/memory':
          req.response.write(jsonEncode({
            'ok': true,
            'items': [
              {
                'id': 'm1',
                'text': '声音以后都保持一致，跑偏重做，不要像念稿。',
                'characterId': 'char-xi',
                'at': DateTime.now().millisecondsSinceEpoch,
              },
            ],
          }));
        default:
          req.response
              .write(jsonEncode({'ok': true, 'items': const [], 'bound': ''}));
      }
      await req.response.close();
    });
    await XiApi.I.login('1234');
    EngineStatus.I.debugSet(EngineConnection.connected);
  });

  tearDown(() async {
    XiApi.debugSetBaseForTest(null);
    await server?.close(force: true);
    EngineStatus.I.reset();
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Widget app(Widget page) {
    final base = xiTheme(true);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK')),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.6)),
        child: child!,
      ),
      home: page,
    );
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app(page));
      await Future.delayed(const Duration(milliseconds: 700));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  bool truncated(WidgetTester tester, Finder finder) =>
      tester.renderObject<RenderParagraph>(finder).didExceedMaxLines;

  testWidgets('消息页当前角色卡大字号标题与已连接胶囊不截断', (tester) async {
    await pump(tester, const HomePage());
    expect(tester.takeException(), isNull, reason: '消息页不能有溢出');
    final title = find.text('当前角色 · 汐');
    expect(title, findsOneWidget);
    expect(truncated(tester, title), isFalse, reason: '标题不许省略成「当前角色 …」');
    final pill = find.text('已连接');
    expect(pill, findsWidgets);
    expect(truncated(tester, pill.first), isFalse, reason: '已连接胶囊不许被挤成只剩「已」');
    // 胶囊是横胶囊不是大圆圈：文字宽应大于高
    final size = tester.getSize(pill.first);
    expect(size.width, greaterThan(size.height),
        reason: '已连接文字应横排完整显示，实际 $size');
    expect(truncated(tester, find.text('切换角色')), isFalse);
    await expectGoldenFile(
        find.byType(MaterialApp), '/tmp/bigfont-messages.png');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('我的页此刻三列不粘连、全部角色描述占满宽度', (tester) async {
    await pump(tester, const HomePage());
    await tester.tap(find.text('我的').last);
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 700)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '我的页不能有溢出');
    for (var i = 0; i < 15 && find.textContaining('1 条').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.scrollUntilVisible(find.text('此刻'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('此刻'), findsOneWidget);
    final energy = find.text('挺有精神');
    final mem = find.textContaining('1 条');
    expect(energy, findsOneWidget);
    expect(mem, findsWidgets);
    expect(truncated(tester, energy), isFalse, reason: '精神值不许截断');
    // 三列等分留间距：精神列右缘与记忆列左缘之间要有空隙，不粘连
    final eRect = tester.getRect(energy);
    final mRect = tester.getRect(mem.first);
    expect(mRect.left - eRect.right, greaterThan(4),
        reason: '「挺有精神」与「1 条」不能粘连，实际间距 ${mRect.left - eRect.right}');
    // 全部角色入口描述占满标题列宽：描述宽应接近卡内宽，而不是被右侧值挤成窄条
    final desc = find.textContaining('切换、新建、编辑角色都在这里');
    expect(desc, findsOneWidget);
    expect(tester.getSize(desc).width, greaterThan(120),
        reason: '描述应占满宽度横排，实际宽 ${tester.getSize(desc).width}');
    await expectGoldenFile(find.byType(MaterialApp), '/tmp/bigfont-mine.png');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('全部角色卡胶囊行大字号不溢出、编辑资料不截断', (tester) async {
    await pump(tester, const CharactersPage());
    expect(tester.takeException(), isNull, reason: '全部角色卡不能 RIGHT OVERFLOW');
    final edit = find.text('编辑资料');
    expect(edit, findsOneWidget);
    expect(truncated(tester, edit), isFalse, reason: '编辑资料不许截断');
    expect(truncated(tester, find.text('当前角色')), isFalse);
    expect(truncated(tester, find.text('主角色')), isFalse);
    await expectGoldenFile(
        find.byType(MaterialApp), '/tmp/bigfont-characters.png');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('这条回忆弹窗三个按钮都有可见文字', (tester) async {
    await pump(tester, const OurDaysPage());
    await tester.tap(find.textContaining('声音以后都保持一致').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: '弹窗不能有溢出');
    expect(find.text('这条回忆'), findsOneWidget);
    for (final label in ['关闭', '改这条', '删掉']) {
      final f = find.text(label);
      expect(f, findsOneWidget, reason: '弹窗应有「$label」按钮文字');
      final size = tester.getSize(f);
      // ignore: avoid_print
      print('dialog button $label size=$size '
          'truncated=${truncated(tester, f)} '
          'color=${tester.widget<Text>(f).style?.color}');
      expect(size.width, greaterThan(10), reason: '「$label」文字宽度不能塌掉');
      expect(size.height, greaterThan(10), reason: '「$label」文字高度不能塌掉');
      expect(truncated(tester, f), isFalse, reason: '「$label」不许被省略号截断');
      // 文字色要和按钮底拉开：次按钮亮字深底、主按钮（删掉）深字亮渐变
      final color = tester.widget<Text>(f).style?.color;
      expect(color, isNotNull);
      if (label == '删掉') {
        expect(color!.computeLuminance(), lessThan(0.05),
            reason: '「$label」应在亮渐变上用深字');
      } else {
        expect(color!.computeLuminance(), greaterThan(0.05),
            reason: '「$label」文字色太暗，深色弹窗上看不见');
      }
    }
    await expectGoldenFile(find.byType(MaterialApp), '/tmp/bigfont-dialog.png');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
