// 半真剩余尾巴（2027-01-01）：陪看摘要刷新、动态离线待办、重复入口权威、
// 语音不抹自定义音色名、保存验落盘、生图尺寸/时长协议提示、生成取消明说、
// 专业模式可见、浏览器标签持久/历史可删、云同步内容冲突、adultOnly 删除。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/files/files_cache.dart';
import 'package:xi_chat/life/sense_context.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/media_gen_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/permission/permission_cache.dart';
import 'package:xi_chat/plugins/plugins_cache.dart';
import 'package:xi_chat/sync/cloud_sync.dart';
import 'package:xi_chat/tasks/tasks_cache.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/theme_controller.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

Widget _app(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xiTheme(true).copyWith(
          textTheme:
              xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: child,
    );

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-half-fix-20270101/$name.png'));
}

void main() {
  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_half_tail').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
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
  });

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  test('陪看摘要：开了感知没取过就要刷新，关了永不刷新', () async {
    SenseContext.invalidate();
    await AppPrefs.I.setUsageStats(false);
    await AppPrefs.I.setNotifyDigest(false);
    expect(SenseContext.enabled, isFalse);
    expect(SenseContext.needsRefresh, isFalse);
    await AppPrefs.I.setUsageStats(true);
    expect(SenseContext.needsRefresh, isTrue, reason: '没取过摘要');
    await SenseContext.promptText();
    expect(SenseContext.needsRefresh, isFalse, reason: '刚取过不重复刷');
    SenseContext.invalidate();
    expect(SenseContext.needsRefresh, isTrue);
    await AppPrefs.I.setUsageStats(false);
    SenseContext.invalidate();
  });

  test('动态离线待办：改/删评论记本机、套用不复活、清待办', () async {
    await MomentsCache.save('c1', [
      {
        'id': 'm1',
        'by': 'me',
        'text': '旧的',
        'time': 1,
        'characterId': 'c1',
        'comments': [
          {'id': 'cm1', 'by': 'xi', 'text': '删我', 'time': 2},
          {'id': 'cm2', 'by': 'xi', 'text': '留我', 'time': 3},
        ],
      },
    ]);
    expect(await MomentsCache.setPendingEdit('c1', 'm1', '改好了'), isTrue);
    expect(
        await MomentsCache.addPendingCommentDelete('c1', 'm1',
            commentId: 'cm1', commentTime: 2, commentText: '删我'),
        isTrue);
    // 引擎还没同步、刷新拉回旧内容时，待办套上去不复活
    final applied = await MomentsCache.applyPendingOps('c1', [
      {
        'id': 'm1',
        'text': '旧的',
        'comments': [
          {'id': 'cm1', 'text': '删我', 'time': 2},
          {'id': 'cm2', 'text': '留我', 'time': 3},
        ],
      },
    ]);
    expect(applied.single['text'], '改好了');
    expect((applied.single['comments'] as List).length, 1);
    final loaded = await MomentsCache.load('c1');
    expect(loaded.single['text'], '改好了');
    expect((loaded.single['comments'] as List).length, 1);
    // 同一条再改只留最新
    await MomentsCache.setPendingEdit('c1', 'm1', '又改了');
    final ops = await MomentsCache.pendingOps('c1');
    expect(ops.where((o) => o['type'] == 'edit').length, 1);
    for (final op in ops) {
      expect(await MomentsCache.clearPendingOp('c1', op), isTrue);
    }
    expect(await MomentsCache.pendingOps('c1'), isEmpty);
    expect(await MomentsCache.pendingOps('c2'), isEmpty, reason: '角色隔离');
  });

  test('保存验落盘：AppPrefs/主题/各 Cache 回真且读回对上', () async {
    expect(await AppPrefs.I.setProfessionalMode(true), isTrue);
    expect(AppPrefs.I.lastSaveOk, isTrue);
    final prefs = jsonDecode(
        File('${XiPaths.dir}/xi_prefs.json').readAsStringSync()) as Map;
    expect(prefs['professionalMode'], isTrue);
    await AppPrefs.I.setProfessionalMode(false);

    expect(await ThemeController.I.set(ThemeMode.light), isTrue);
    expect(
        jsonDecode(File('${XiPaths.dir}/xi_theme.json').readAsStringSync()),
        {'mode': 'light', 'v': 3});
    await ThemeController.I.set(ThemeMode.dark);

    expect(
        await SessionCache.save('c1', [
          {'sessionId': 's1', 'title': '聊聊', 'preview': 'hi'}
        ]),
        isTrue);
    expect((await SessionCache.load('c1')).single['title'], '聊聊');
    expect(
        await PermissionCache.save(
            current: 'workspace-write', defaultPreset: '', log: const []),
        isTrue);
    expect((await PermissionCache.load()).current, 'workspace-write');
    expect(await FilesCache.save({'/': [
      {'name': 'a.txt', 'path': '/a.txt', 'type': 'file'}
    ]}), isTrue);
    expect((await FilesCache.load())['/']!.single['name'], 'a.txt');
    expect(
        await PluginsCache.save(plugins: [
          {'name': 'p1', 'enabled': true}
        ], skills: const []),
        isTrue);
    expect((await PluginsCache.load()).plugins.single['name'], 'p1');
    expect(
        await TasksCache.save([
          {'id': 't1', 'title': '提醒'}
        ]),
        isTrue);
    expect((await TasksCache.load()).single['title'], '提醒');
  });

  test('生图尺寸/视频时长：不吃的协议明说忽略', () {
    expect(mediaSizeIgnored('gemini-image'), isTrue);
    expect(mediaSizeIgnored('openai-images'), isFalse);
    expect(mediaSizeIgnored('dashscope-image'), isFalse);
    expect(mediaDurationIgnored('siliconflow-video'), isTrue);
    expect(mediaDurationIgnored('openai-videos'), isFalse);
    expect(mediaDurationIgnored('gemini-video'), isFalse);
    final src = File('lib/pages/media_gen_page.dart').readAsStringSync();
    expect(src, contains('不吃时长设置，选了也不生效'));
    expect(src, contains('不吃尺寸设置，选了也不生效'));
    expect(src, contains('关掉不会取消生成'));
    expect(src, contains('可能继续扣你服务商的额度'));
  });

  test('云同步冲突：内容变了哪怕时间更旧也算冲突', () {
    final remote = {
      'exportedAt': '2026-01-01T00:00:00Z',
      'data': {'x': 2},
    };
    final same = {
      'exportedAt': '2027-06-01T00:00:00Z', // 时间不同、内容一样
      'data': {'x': 1},
    };
    final c = CloudSyncConfig(
      lastSyncAt: DateTime.utc(2027, 1, 1),
      lastSyncFingerprint: backupFingerprint({
        'exportedAt': '2026-12-31T00:00:00Z',
        'data': {'x': 1},
      }),
    );
    expect(cloudRemoteConflicts(c, remote), isTrue,
        reason: '另一台设备时钟旧、内容已改，不能静默覆盖');
    expect(cloudRemoteConflicts(c, same), isFalse,
        reason: '内容没变不误报');
    expect(cloudRemoteConflicts(c, null), isFalse);
  });

  test('重复入口权威 + adultOnly 已删（源码口径）', () {
    String src(String p) => File(p).readAsStringSync();
    // 导入动作只剩备份页一处调用（设置入口进备份页）
    final lib = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    final importCallers = lib
        .where((f) => f.readAsStringSync().contains('importFromFile(context)'))
        .map((f) => f.path)
        .toList();
    expect(importCallers, ['lib/pages/backup_page.dart']);
    expect(src('lib/pages/persona_page.dart'), contains('人设只在这一页改'));
    expect(src('lib/pages/persona_page.dart'),
        isNot(contains('保存名字、称呼和声音')));
    expect(src('lib/pages/characters_page.dart'),
        contains('声音只在声音设置里改'));
    expect(src('lib/pages/voice_page.dart'), contains('声音只在这里改'));
    expect(src('lib/character/character.dart'), isNot(contains('adultOnly')));
  });

  testWidgets('语音页切手机自带不抹自定义音色名', (tester) async {
    size(tester);
    final ch = CharacterProfile(
      id: 'c-voice',
      templateId: 'gentle',
      name: '阿澜',
      callUser: '你',
      selfCall: '我',
      personaText: '人设',
      voiceId: 'alloy',
    );
    CharacterStore.I.resetForTest([ch], 'c-voice');
    await tester.runAsync(() => AppPrefs.I.setTtsMode('openai'));
    await tester.pumpWidget(_app(const VoicePage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('声音只在这里改'), findsOneWidget);
    await _shot(tester, '01-voice-authority');
    await tester.runAsync(() async {
      await tester.tap(find.text('手机自带声音'));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(ch.voiceId, 'system');
    expect(ch.savedCustomVoice, 'alloy', reason: '切走不丢音色名');
    final chars = jsonDecode(
        File('${XiPaths.dir}/characters.json').readAsStringSync()) as Map;
    final entry = (chars['characters'] as List).single as Map;
    expect(entry['savedCustomVoice'], 'alloy');
    await tester.pump(const Duration(seconds: 3)); // 等页面加载超时定时器走完
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('浏览器标签恢复 + 历史可删', (tester) async {
    size(tester);
    File('${XiPaths.dir}/xi_browser.json').writeAsStringSync(jsonEncode({
      'history': [
        {'title': '旧页面', 'url': 'https://example.com/old'},
        {'title': '留着的', 'url': 'https://example.com/keep'},
      ],
      'bookmarks': const [],
      'tabs': [
        {
          'url': 'https://example.com/a',
          'title': '标签甲',
          'desktop': true,
          'zoom': 120,
        },
        {'url': 'https://example.com/b', 'title': '标签乙'},
      ],
      'activeTab': 1,
    }));
    await tester.runAsync(() async {
      await tester.pumpWidget(_app(const BrowserPage(webViewEnabled: false)));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('标签甲'), findsOneWidget);
    expect(find.text('标签乙'), findsWidgets);
    await _shot(tester, '02-browser-tabs-restored');
    await tester.tap(find.byTooltip('浏览器菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史记录'));
    await tester.pumpAndSettle();
    expect(find.text('旧页面'), findsWidgets);
    expect(find.text('清空全部'), findsOneWidget);
    await _shot(tester, '03-browser-history-deletable');
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('删掉这条历史').first);
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('旧页面'), findsNothing);
    expect(find.text('留着的'), findsWidgets);
    final store = jsonDecode(
        File('${XiPaths.dir}/xi_browser.json').readAsStringSync()) as Map;
    expect((store['history'] as List).length, 1);
    expect((store['tabs'] as List).length, 2, reason: '删历史不丢标签');
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });

  testWidgets('截图：人设权威 / 设置专业模式可见', (tester) async {
    size(tester);
    CharacterStore.I.resetForTest([
      CharacterProfile(
        id: 'c-persona',
        templateId: 'gentle',
        name: '阿澜',
        callUser: '你',
        selfCall: '我',
        personaText: '定位：温柔陪伴\n说话：简短自然',
        voiceId: 'system',
      )
    ], 'c-persona');
    await tester.pumpWidget(_app(const PersonaPage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('人设只在这一页改'), findsOneWidget);
    await _shot(tester, '04-persona-authority');

    await tester.runAsync(() async {
      await AppPrefs.I.setSimpleMode(true);
      await AppPrefs.I.setProfessionalMode(true);
    });
    await tester.pumpWidget(_app(const SettingsPage()));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0;
        i < 8 && find.textContaining('专业模式还开着').evaluate().isEmpty;
        i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('专业模式还开着'), findsOneWidget);
    await _shot(tester, '05-settings-professional-visible');
    await tester.runAsync(() async {
      await AppPrefs.I.setSimpleMode(false);
      await AppPrefs.I.setProfessionalMode(false);
    });
    await tester.pumpWidget(const SizedBox());
    tester.takeException();
  });
}
