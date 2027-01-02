// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/audio/xi_audio.dart';
import 'package:xi_chat/backup/xi_backup.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

/// 本批：语音停/语速保存生效、主动关心真实条数、完整备份含多角色；
/// 语音页小白化（日常无术语，自定义收高级）。
void main() {
  final channelCalls = <MethodCall>[];
  HttpServer? server;
  Map<String, dynamic> proactiveState = {
    'on': true,
    'tasks': 3,
    'taskLabels': ['早上', '中午', '晚上'],
    'careLevel': 'high',
    'dailyMax': 3,
    'selfLife': false,
    'timeZone': 'Asia/Tokyo',
    'quietToday': false,
  };
  final proactivePosts = <Map<String, dynamic>>[];

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_next').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      channelCalls.add(c);
      switch (c.method) {
        case 'getOwnPin':
          return '1234';
        case 'deviceTimeZone':
          return 'Asia/Tokyo';
        case 'reminderList':
          return [];
        case 'getEngineStatus':
          return '已就绪';
        case 'isAccessibilityEnabled':
          return false;
        case 'play':
        case 'ttsSpeak':
          return true;
        default:
          return null;
      }
    });
    server = await HttpServer.bind('127.0.0.1', 0);
    server!.listen((req) async {
      final path = req.uri.path;
      Map<String, dynamic> body = {};
      if (req.method == 'POST') {
        final text = await utf8.decoder.bind(req).join();
        if (text.isNotEmpty) {
          body = Map<String, dynamic>.from(jsonDecode(text) as Map);
        }
      }
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/login') {
        req.response.headers.add('set-cookie', 'xi=1; Path=/');
        req.response.write(jsonEncode({'ok': true}));
      } else if (path == '/api/proactive') {
        if (req.method == 'POST') {
          proactivePosts.add(body);
          if (body['careLevel'] != null) {
            // 改程度不改每天最多：没带 dailyMax 就保持原值，
            // 实际条数 = 程度上限与每天最多较小值
            final dailyMax =
                (body['dailyMax'] as num?)?.toInt() ??
                    (proactiveState['dailyMax'] as num).toInt();
            final cap = body['careLevel'] == 'low'
                ? 1
                : body['careLevel'] == 'high'
                    ? 3
                    : 2;
            proactiveState = {
              ...proactiveState,
              'careLevel': body['careLevel'],
              'dailyMax': dailyMax,
              'tasks': dailyMax < cap ? dailyMax : cap,
              'taskLabels': body['careLevel'] == 'low'
                  ? ['晚上']
                  : body['careLevel'] == 'high'
                      ? ['早上', '中午', '晚上']
                      : ['中午', '晚上'],
            };
          }
          if (body['quietToday'] != null) {
            proactiveState = {
              ...proactiveState,
              'quietToday': body['quietToday'],
              'tasks': body['quietToday'] == true ? 0 : 3,
              'taskLabels':
                  body['quietToday'] == true ? [] : ['早上', '中午', '晚上'],
            };
          }
        }
        req.response
            .write(jsonEncode({'ok': true, 'proactive': proactiveState}));
      } else if (path == '/api/voice') {
        req.response.write(jsonEncode({
          'ok': true,
          'breezeAvailable': false,
          'breezeConfigured': true,
          'tts': {},
          'asr': {},
        }));
      } else {
        req.response.write(jsonEncode({'ok': true}));
      }
      await req.response.close();
    });
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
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

  tearDownAll(() async {
    XiApi.debugSetBaseForTest(null);
    await server?.close(force: true);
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

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('语速保存并生效：系统TTS带速、停播双停', () async {
    await AppPrefs.I.setTtsMode('system');
    await AppPrefs.I.setTtsSpeed(1.4);
    // 落盘后重读仍是 1.4
    final saved = jsonDecode(
        await File('${XiPaths.dirOverride}/xi_prefs.json').readAsString());
    expect(saved['ttsSpeed'], 1.4);

    channelCalls.clear();
    expect(await XiAudio.speakSystem('你好'), isTrue);
    final speak = channelCalls.singleWhere((c) => c.method == 'ttsSpeak');
    expect((speak.arguments as Map)['rate'], 1.4);

    channelCalls.clear();
    await XiAudio.stop();
    expect(channelCalls.map((c) => c.method), contains('stop'));

    // Breeze/DeepSeek 播放变速；自定义合成已带速不叠加
    await AppPrefs.I.setTtsMode('breeze');
    channelCalls.clear();
    await XiAudio.play('http://x/a.wav');
    expect((channelCalls.single.arguments as Map)['rate'], 1.4);
    await AppPrefs.I.setTtsMode('openai');
    channelCalls.clear();
    await XiAudio.play('http://x/a.wav');
    expect((channelCalls.single.arguments as Map)['rate'], 1.0);
    await AppPrefs.I.setTtsMode('system');
    await AppPrefs.I.setTtsSpeed(1.0);
  });

  test('完整备份含多角色/本地记忆/设置，钥匙不进，恢复合并', () async {
    final a = CharacterProfile(
        id: 'char_a', templateId: 'gentle', name: '甲', callUser: '你',
        selfCall: '我', personaText: '人设甲');
    final b = CharacterProfile(
        id: 'char_b', templateId: 'lively', name: '乙', callUser: '你',
        selfCall: '我', personaText: '人设乙');
    CharacterStore.I.resetForTest([a, b], 'char_b');
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('甲的记忆', characterId: 'char_a');
    await LocalMemoryStore.add('乙的记忆', characterId: 'char_b');
    await AppPrefs.I.setTtsSpeed(1.3);

    final backup = XiBackup.compose({
      'ok': true,
      'data': {
        'chat': [],
        'memories': [],
        'moments': [
          {'id': 'm1', 'text': '动态', 'characterId': 'char_b', 'apiKey': 'SECRET'}
        ],
        'persona': {'name': '乙', 'text': '人设乙'},
      },
    });
    final text = jsonEncode(backup);
    expect(text.contains('SECRET'), isFalse);
    expect(text.contains('apiKey'), isFalse);
    final local = (backup['data'] as Map)['local'] as Map;
    expect(((local['characters'] as Map)['list'] as List).length, 2);
    expect((local['localMemories'] as List).length, greaterThanOrEqualTo(2));
    expect((local['settings'] as Map)['ttsSpeed'], 1.3);
    expect(backup['version'], 2);

    // 模拟新机：只剩一个角色、记忆清空、语速默认、权限开关关
    CharacterStore.I.resetForTest(
        [CharacterProfile.initial()..id = 'char_new'], 'char_new');
    await AppPrefs.I.setTtsSpeed(1.0);
    await AppPrefs.I.setPhoneControl(false);
    final r = await XiBackup.restoreLocal(backup);
    expect(r, isNotNull);
    expect(r!.charactersAdded, 2);
    expect(CharacterStore.I.characters.map((c) => c.name),
        containsAll(['甲', '乙']));
    expect(CharacterStore.I.activeId, 'char_b');
    expect(AppPrefs.I.ttsSpeed, 1.3);
    // 权限开关不跟着备份打开（备份里就算有 true 也不开）
    final evil = jsonDecode(jsonEncode(backup)) as Map<String, dynamic>;
    (((evil['data'] as Map)['local'] as Map)['settings']
        as Map)['phoneControl'] = true;
    await XiBackup.restoreLocal(evil);
    expect(AppPrefs.I.phoneControl, isFalse);
    // 再恢复一次不重复加角色
    final r2 = await XiBackup.restoreLocal(backup);
    expect(r2!.charactersAdded, 0);
    expect(r2.charactersUpdated, 2);
  });

  testWidgets('语音页小白版：日常无术语，一步选声音+试听+语速', (tester) async {
    await tester.runAsync(() => AppPrefs.I.setTtsMode('system'));
    await pump(tester, const VoicePage());
    // 语音页已按小白版改成大白话：标题是「角色的声音」，
    // 说明里讲清哪种只能朗读、哪种能发语音条，不再用「朗读服务」术语。
    expect(find.text('角色的声音'), findsOneWidget);
    expect(find.text('朗读服务'), findsNothing);
    expect(find.textContaining('只能朗读'), findsWidgets);
    expect(find.textContaining('能发语音条'), findsWidgets);
    expect(find.text('手机自带声音'), findsOneWidget);
    expect(find.text('DeepSeek 声音'), findsOneWidget);
    expect(find.text('自然声音'), findsNothing);
    expect(find.text('自定义声音'), findsOneWidget);
    expect(find.text('试听'), findsOneWidget);
    expect(find.text('语速'), findsOneWidget);
    // 日常界面不露术语/地址
    expect(find.textContaining('Breeze'), findsNothing);
    expect(find.textContaining('TTS'), findsNothing);
    expect(find.textContaining('ASR'), findsNothing);
    expect(find.textContaining('OpenAI'), findsNothing);
    expect(find.textContaining('http'), findsNothing);
    expect(find.textContaining('服务地址'), findsNothing);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/next-voice-simple.png');

    await tester.scrollUntilVisible(find.text('自定义声音'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('自定义声音'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('自定义识别'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('自定义识别'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 400));
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/next-voice-advanced.png');
  });

  testWidgets('生活页主动关心真实条数，改程度不改每天最多', (tester) async {
    proactivePosts.clear();
    await pump(tester, const LifeAssistantPage());
    expect(find.textContaining('每天 3 条（早上、中午、晚上）'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/next-life-proactive.png');

    await tester.scrollUntilVisible(find.text('少一点'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    // 点选在真异步区触发，POST 才能真发出去（假时钟区会卡住真 IO）
    await tester.runAsync(() async {
      await tester.tap(find.text('少一点'));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
    final post = proactivePosts.last;
    expect(post['careLevel'], 'low');
    expect(post.containsKey('dailyMax'), isFalse,
        reason: '改程度不能悄悄改每天最多');
    expect(post['timeZone'], 'Asia/Tokyo');
    expect(find.textContaining('每天 1 条（晚上）'), findsOneWidget);
  });

}
