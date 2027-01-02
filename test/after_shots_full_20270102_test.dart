// ignore_for_file: unnecessary_overrides
// UI 落地收尾批（2027-01-02）：改后对照逐页截图 + 聊天已连接/进度审批验证。
// 种子为本机示例服务器（假引擎）+ 本机缓存示例数据，不用真实钥匙/账号。
// 生成截图：UPDATE_GOLDENS=1 flutter test --update-goldens 本文件
// 普通全量回归时只渲染断言（无异常/关键文案），不比对 golden。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/chat_extras.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/files/files_cache.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/our_days/our_days_cache.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/pages/accessibility_page.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/pages/appearance_page.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/pages/cloud_sync_page.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/pages/favorites_page.dart';
import 'package:xi_chat/pages/files_page.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/media_gen_page.dart';
import 'package:xi_chat/pages/memory_page.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/pages/notification_page.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/pages/plugin_market_page.dart';
import 'package:xi_chat/pages/plugins_page.dart';
import 'package:xi_chat/pages/professional_page.dart';
import 'package:xi_chat/pages/tasks_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/plugins/plugin_catalog.dart';
import 'package:xi_chat/plugins/plugins_cache.dart';
import 'package:xi_chat/sync/cloud_sync.dart';
import 'package:xi_chat/tasks/tasks_cache.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

String _chatMode = 'idle'; // idle | progress

const _plugins = [
  {
    'name': 'xiaoxi-unify',
    'title': '核心组件',
    'enabled': true,
    'installed': true,
    'official': true,
    'version': '1.0.0',
    'protectedCore': true,
    'description': '应用核心，不能关',
  },
  {
    'name': '天气助手',
    'title': '天气助手',
    'enabled': true,
    'installed': true,
    'official': false,
    'version': '2.1',
    'protectedCore': false,
    'description': '查天气、提醒带伞',
    'author': '示例作者',
    'category': '生活',
  },
  {
    'name': 'note-sync',
    'title': '笔记同步',
    'enabled': false,
    'installed': true,
    'official': false,
    'version': '0.9',
    'protectedCore': false,
    'description': '把笔记同步到自己的网盘',
    'author': '示例作者',
    'category': '文件',
  },
];
const _skills = [
  {'name': '查资料', 'description': '联网查最新信息', 'whenToUse': '问到最近发生的事时'},
  {'name': '写总结', 'description': '把长文缩成要点', 'whenToUse': ''},
];
const _tasks = [
  {
    'id': 'morning',
    'title': '晨间提醒',
    'prompt': '提醒我吃早饭，看看今天的复习安排',
    'time': '07:30',
    'status': 'active'
  },
  {
    'id': 'night',
    'title': '晚间复盘',
    'prompt': '陪我复盘今天学了什么，列出明天先做的一件事',
    'time': '21:30',
    'status': 'active'
  },
  {
    'id': 'weekend',
    'title': '周末整理',
    'prompt': '整理这一周的错题',
    'time': '20:00',
    'status': 'paused'
  },
];

void main() {
  HttpServer? server;

  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_after_full').path;

    CharacterStore.I.resetForTest([
      CharacterProfile(
        id: 'char-xi',
        templateId: 'xi',
        name: '汐',
        callUser: '哥',
        selfCall: '汐',
        personaText: kCharacterTemplates.first.body,
        voiceId: 'deepseek',
        sessionIds: const ['sess-1'],
        activeSessionId: 'sess-1',
      ),
      CharacterProfile(
        id: 'char-lan',
        templateId: 'gentle',
        name: '阿澜',
        callUser: '哥',
        selfCall: '我',
        personaText: '定位：温柔陪伴，像熟悉的朋友一样自然相处\n说话：简短自然，先接住情绪',
        sessionIds: const ['sess-2'],
        activeSessionId: 'sess-2',
      ),
      CharacterProfile(
        id: 'char-man',
        templateId: 'lively',
        name: '小满',
        callUser: '哥',
        selfCall: '我',
        personaText: '定位：活泼朋友，爱开玩笑\n说话：热乎、接梗快',
      ),
    ], 'char-xi', mainId: 'char-xi');

    await AppPrefs.I.setLanguage('zh_CN');
    await AppPrefs.I.setSimpleMode(false);
    await AppPrefs.I.setProfessionalMode(false);
    await AppPrefs.I.setBlindMode(false);

    final now = DateTime.now().millisecondsSinceEpoch;
    await SessionCache.save('char-xi', [
      {
        'sessionId': 'sess-1',
        'title': '晚自习后聊聊',
        'preview': '今天复习得怎么样？',
        'updatedAt': now - 3600000,
      },
    ]);
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('复习时喜欢先把错题整理成一页，再慢慢看。',
        characterId: 'char-xi');
    await LocalMemoryStore.add('声音以后都保持一致，跑偏重做，不要像念稿。',
        characterId: 'char-xi');
    await OurDaysCache.save('char-xi', [
      {
        'id': 'day-1',
        'text': '第一次一起把页面一张张看完，子页也不能落下。',
        'at': now - 86400000 * 3,
        'category': '一起做事',
        'characterId': 'char-xi',
      },
      {
        'id': 'day-2',
        'text': '晚自习后聊到想喝热乎的面，顺便把错题整理完。',
        'at': now - 86400000,
        'category': '日常',
        'characterId': 'char-xi',
      },
    ]);
    await PluginsCache.save(plugins: _plugins, skills: _skills);
    await TasksCache.save(_tasks);
    await FilesCache.save({
      '': [
        {'name': '复习讲义', 'path': '复习讲义', 'type': 'dir', 'size': 0, 'mtime': now},
        {
          'name': '英语单词表.pdf',
          'path': '英语单词表.pdf',
          'type': 'file',
          'size': 248000,
          'mtime': now - 3600000
        },
        {
          'name': '错题照片.jpg',
          'path': '错题照片.jpg',
          'type': 'file',
          'size': 1200000,
          'mtime': now - 7200000
        },
      ],
    });
    FavoriteMessages.toggle({
      'id': 'fav-1',
      'text': '好呀，热美式还是拿铁？我陪你慢慢喝。',
      'role': 'assistant',
      'characterName': '汐',
      'savedAt': now - 3600000,
    });
    FavoriteMessages.toggle({
      'id': 'fav-2',
      'text': '咖啡先欠着，背完单词我提醒你。',
      'role': 'assistant',
      'characterName': '汐',
      'savedAt': now - 7200000,
    });

    PluginCatalog.debugFetcher = (q) async => [
          {
            'name': 'aaa-weather',
            'title': '天气助手',
            'description': '查天气、提醒带伞，支持每天早上主动提醒',
            'author': '示例作者',
            'version': '2.1.0',
            'category': '生活',
            'source': 'npm',
            'downloads': 1280,
          },
          {
            'name': 'dsh-memory-plus',
            'title': '记忆加强',
            'description': '让长期记忆召回更准，旧事也能想起来',
            'author': '示例作者',
            'version': '1.4.2',
            'category': '记忆与上下文',
            'source': 'github',
            'stars': 326,
          },
          {
            'name': 'dsh-voice-note',
            'title': '语音笔记',
            'description': '把语音转成文字笔记，自动整理要点',
            'author': '示例作者',
            'version': '0.8.0',
            'category': '媒体与语音',
            'source': 'npm',
            'downloads': 512,
          },
        ];

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    server!.listen((req) async {
      final path = req.uri.path;
      try {
        await utf8.decoder.bind(req).join();
      } catch (_) {}
      void json(Object data) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(data));
      }

      final t = DateTime.now().millisecondsSinceEpoch;
      switch (path) {
        case '/api/login':
          req.response.headers.set('set-cookie', 'xi=test; Path=/');
          json({'ok': true});
        case '/api/session':
          json({'ok': true, 'sessionId': 'sess-1'});
        case '/api/sessions':
          json({
            'ok': true,
            'bound': 'sess-1',
            'items': [
              {
                'sessionId': 'sess-1',
                'title': '晚自习后聊聊',
                'preview': '今天复习得怎么样？',
                'updatedAt': t - 3600000,
              },
            ],
          });
        case '/api/history':
          if (_chatMode == 'progress') {
            json({
              'ok': true,
              'sessionId': 'sess-1',
              'hasMore': false,
              'messages': [
                {
                  'id': 'h1',
                  'role': 'user',
                  'text': '帮我把这份讲义整理成 PDF 发我',
                  'time': t - 300000
                },
                {
                  'id': 'h2',
                  'role': 'assistant',
                  'text': '好，我先看看文件，存文件之前会先问你。',
                  'time': t - 240000
                },
              ],
            });
          } else {
            json({
              'ok': true,
              'sessionId': 'sess-1',
              'hasMore': false,
              'messages': [
                {
                  'id': 'h1',
                  'role': 'assistant',
                  'text': '在呢，今天想陪你做点什么？',
                  'time': t - 7200000
                },
                {
                  'id': 'h2',
                  'role': 'assistant',
                  'text': '改东西前我会先问你，放心',
                  'time': t - 7100000
                },
                {'id': 'h3', 'role': 'user', 'text': '可以', 'time': t - 7000000},
                {
                  'id': 'h4',
                  'role': 'user',
                  'text': '晚自习后帮我把错题整理一下',
                  'time': t - 3600000
                },
                {
                  'id': 'h5',
                  'role': 'assistant',
                  'text': '好呀，先从数学那几道开始，我陪你一题一题看。',
                  'time': t - 3500000
                },
              ],
            });
          }
        case '/api/events':
          req.response.headers.contentType =
              ContentType('text', 'event-stream');
          req.response.headers.set('cache-control', 'no-cache');
          req.response.bufferOutput = false;
          void ev(Map<String, dynamic> e) =>
              req.response.add(utf8.encode('data: ${jsonEncode(e)}\n\n'));
          if (_chatMode == 'progress') {
            ev({'type': 'status', 'status': 'thinking'});
            const steps = [
              ('c1', '打开讲义文件'),
              ('c2', '看看内容结构'),
              ('c3', '整理讲义内容'),
              ('c4', '生成 PDF 文件'),
              ('c5', '把文件发给你'),
            ];
            for (final (id, desc) in steps) {
              ev({
                'type': 'tool',
                'name': 'bash',
                'arg': 'description=$desc command=echo hi',
                'callId': id,
              });
            }
            ev({
              'type': 'tool/result',
              'callId': 'c1',
              'ok': true,
              'summary': '文件打开了'
            });
            ev({
              'type': 'tool/result',
              'callId': 'c2',
              'ok': true,
              'summary': '共 6 章'
            });
            ev({
              'type': 'tool/result',
              'callId': 'c3',
              'ok': true,
              'summary': '已按章节排好顺序'
            });
          } else {
            ev({'type': 'status', 'status': 'idle'});
          }
          return; // 保持连接，页面卸载后由服务器关闭
        case '/api/approvals':
          json({
            'ok': true,
            'autoAllow': false,
            'items': _chatMode == 'progress'
                ? [
                    {
                      'id': 'ap-1',
                      'sessionId': 'sess-1',
                      'toolName': 'write_file',
                      'displayReason': '需要你点头才能继续',
                      'reason': '需要你点头才能继续',
                    }
                  ]
                : const [],
            'log': const [],
          });
        case '/api/goal':
          json({'ok': true, 'goal': null, 'available': false});
        case '/api/queue':
          json({'ok': true, 'items': const []});
        case '/api/plan':
          json({'ok': true, 'active': false});
        case '/api/permission':
          json({
            'ok': true,
            'current': 'workspace-write',
            'defaultPreset': 'workspace-write'
          });
        case '/api/mood':
          json({'ok': true, 'mood': '平稳', 'energy': '挺有精神'});
        case '/api/memory':
          json({
            'ok': true,
            'items': [
              {
                'id': 'm1',
                'text': '复习时喜欢先把错题整理成一页，再慢慢看。',
                'characterId': 'char-xi',
                'at': t - 86400000,
              },
              {
                'id': 'm2',
                'text': '声音以后都保持一致，跑偏重做，不要像念稿。',
                'characterId': 'char-xi',
                'at': t - 3600000,
              },
              {
                'id': 'day-1',
                'text': '第一次一起把页面一张张看完，子页也不能落下。',
                'characterId': 'char-xi',
                'at': t - 86400000 * 3,
                'category': '一起做事',
              },
              {
                'id': 'day-2',
                'text': '晚自习后聊到想喝热乎的面，顺便把错题整理完。',
                'characterId': 'char-xi',
                'at': t - 86400000,
                'category': '日常',
              },
            ],
          });
        case '/api/moments':
          json({'ok': true, 'busy': false, 'items': const []});
        case '/api/model':
          json({
            'ok': true,
            'selected': {
              'provider': 'deepseek-official',
              'providerId': 'deepseek-official',
              'model': 'deepseek-flash',
              'modelId': 'deepseek-flash',
              'reasoningEffort': 'high',
            }
          });
        case '/api/models':
          json({
            'ok': true,
            'groups': [
              {
                'id': 'deepseek-official',
                'name': 'DeepSeek',
                'models': [
                  {
                    'id': 'deepseek-flash',
                    'name': 'DeepSeek V4.1 Flash',
                    'reasoning': {
                      'efforts': [
                        {'id': 'low'},
                        {'id': 'medium'},
                        {'id': 'high'},
                      ]
                    },
                  },
                  {'id': 'deepseek-pro', 'name': 'DeepSeek V4.1 Pro'},
                ],
              },
            ],
          });
        case '/api/channels':
          json({
            'ok': true,
            'channels': [
              {
                'id': 'deepseek-official',
                'category': 'official',
                'name': 'DeepSeek',
                'keyConfigured': true,
                'models': ['deepseek-flash', 'deepseek-pro'],
              }
            ],
            'default': {
              'provider': 'deepseek-official',
              'model': 'deepseek-flash'
            },
          });
        case '/api/account':
          json({
            'ok': true,
            'state': {'status': 'signed-in'},
          });
        case '/api/plugins':
          json({'ok': true, 'items': _plugins, 'plugins': _plugins});
        case '/api/skills':
          json({'ok': true, 'items': _skills, 'skills': _skills});
        case '/api/tasks':
          json({'ok': true, 'items': _tasks});
        case '/api/files':
          json({
            'ok': true,
            'items': [
              {
                'name': '复习讲义',
                'path': '复习讲义',
                'type': 'dir',
                'size': 0,
                'mtime': t
              },
              {
                'name': '英语单词表.pdf',
                'path': '英语单词表.pdf',
                'type': 'file',
                'size': 248000,
                'mtime': t - 3600000
              },
              {
                'name': '错题照片.jpg',
                'path': '错题照片.jpg',
                'type': 'file',
                'size': 1200000,
                'mtime': t - 7200000
              },
              {
                'name': '复习计划.md',
                'path': '复习计划.md',
                'type': 'file',
                'size': 3600,
                'mtime': t - 86400000
              },
            ],
          });
        case '/api/voice':
          json({
            'ok': true,
            'mode': 'deepseek',
            'tts': {'provider': 'deepseek', 'voice': '温柔少女'},
            'asr': {'provider': 'deepseek'},
          });
        case '/api/media-gen':
          json({
            'ok': true,
            'image': {
              'provider': 'openai',
              'protocol': 'openai-images',
              'model': 'gpt-image-1',
              'baseURL': 'https://api.openai.com/v1',
              'keyConfigured': true,
              'keyMasked': 'sk-…demo',
            },
            'video': {
              'provider': '',
              'protocol': '',
              'model': '',
              'keyConfigured': false,
            },
          });
        case '/api/proactive':
          json({
            'ok': true,
            'proactive': {'on': true, 'tasksKnown': true, 'tasks': 3}
          });
        case '/api/persona':
          json({'ok': true});
        default:
          json({'ok': true, 'items': const []});
      }
      await req.response.close();
    });
    await XiApi.I.login('1234');
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.ok);

    for (final family in ['NotoSansCJK', 'Noto Sans CJK SC']) {
      final loader = FontLoader(family);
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
    }
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final p in cand) {
      final f = File(p);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  tearDownAll(() async {
    PluginCatalog.debugFetcher = null;
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
    KeyStatus.I.debugSet(KeyState.unknown);
    await server?.close(force: true);
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      appBarTheme: base.appBarTheme.copyWith(
          titleTextStyle: base.appBarTheme.titleTextStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
          labelTextStyle: const WidgetStatePropertyAll(
              TextStyle(fontFamily: 'NotoSansCJK'))),
    );
  }

  Future<void> shot(WidgetTester tester, String name, Widget page,
      {List<String> expectTexts = const [],
      Future<void> Function(WidgetTester)? after}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.ok);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
    }
    await tester.pump(const Duration(milliseconds: 300));
    if (after != null) await after(tester);
    // 头像等图片解码完再截，免得气泡头像是空圈
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 600)));
    await tester.pump(const Duration(milliseconds: 200));
    for (final s in expectTexts) {
      expect(find.textContaining(s), findsWidgets, reason: '$name 应显示「$s」');
    }
    final ex = tester.takeException();
    expect(ex, isNull, reason: '$name 渲染异常: $ex');
    if (Platform.environment['UPDATE_GOLDENS'] == '1') {
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('../../../files/改后对照/$name.png'));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }

  // —— 1. 聊天已连接 + 进度审批 ——
  testWidgets('聊天-已连接：气泡+输入栏+已连接胶囊', (tester) async {
    _chatMode = 'idle';
    await shot(tester, '聊天-已连接', const ChatPage(), expectTexts: [
      '已连接',
      '在呢，今天想陪你做点什么？',
      '说点什么…',
    ]);
  });

  testWidgets('聊天-进度与审批：最新3步+审批卡', (tester) async {
    _chatMode = 'progress';
    await shot(tester, '聊天-进度与审批', const ChatPage(), expectTexts: [
      '已连接',
      '等你点头再继续',
      '前面还有 2 步',
      '整理讲义内容',
      '生成 PDF 文件',
      '把文件发给你',
      '允许这一次',
      '不许',
      '说点什么…',
    ]);
    // 最新 3 步折叠：前两步不露
    expect(find.text('打开讲义文件'), findsNothing);
    _chatMode = 'idle';
  });

  // —— 3. 逐页补齐 ——
  testWidgets('全部角色', (t) =>
      shot(t, '全部角色', const CharactersPage(), expectTexts: ['汐', '阿澜']));
  testWidgets(
      '创建角色',
      (t) => shot(t, '创建角色', const CharactersPage(),
          expectTexts: ['选模板', '空白创建'], after: (tester) async {
        await tester.tap(find.textContaining('新建角色').last);
        await tester.pump(const Duration(milliseconds: 700));
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 400)));
        await tester.pump(const Duration(milliseconds: 300));
      }));
  testWidgets('人设', (t) => shot(t, '人设', const PersonaPage()));
  testWidgets('记忆', (t) => shot(t, '记忆', const MemoryPage(),
      expectTexts: ['复习时喜欢先把错题整理成一页']));
  testWidgets('模型', (t) => shot(t, '模型', const ModelPage(),
      expectTexts: ['DeepSeek']));
  testWidgets('账号', (t) => shot(t, '账号', const AccountPage()));
  testWidgets('声音', (t) => shot(t, '声音', const VoicePage()));
  testWidgets('生图生视频', (t) => shot(t, '生图生视频', const MediaGenPage()));
  testWidgets('插件市场', (t) => shot(t, '插件市场', const PluginMarketPage(),
      expectTexts: ['天气助手']));
  testWidgets('已装插件', (t) => shot(t, '已装插件', const PluginsPage(),
      expectTexts: ['天气助手']));
  testWidgets('浏览器', (t) => shot(
      t,
      '浏览器',
      const BrowserPage(
          initialInput: 'https://example.com', webViewEnabled: false)));
  testWidgets('专业模式', (t) => shot(
      t,
      '专业模式',
      const ProfessionalPage(
          initialLog: '[示例] 引擎已启动\n[示例] 会话 sess-1 已连接\n[示例] 记忆召回 2 条')));
  testWidgets('文件', (t) => shot(t, '文件', const FilesPage(),
      expectTexts: ['英语单词表.pdf']));
  testWidgets('收藏', (t) => shot(t, '收藏', const FavoritesPage(),
      expectTexts: ['热美式还是拿铁']));
  testWidgets('定时任务', (t) => shot(t, '定时任务', const TasksPage(),
      expectTexts: ['晨间提醒', '晚间复盘']));
  testWidgets('生活助手', (t) => shot(t, '生活助手', const LifeAssistantPage()));
  testWidgets('我们的日子', (t) => shot(t, '我们的日子', const OurDaysPage(),
      expectTexts: ['第一次一起把页面一张张看完']));
  testWidgets('语音通话', (t) => shot(t, '语音通话', const VoiceCallPage()));
  testWidgets('通知提醒', (t) => shot(t, '通知提醒', const NotificationPage()));
  testWidgets('无障碍', (t) => shot(t, '无障碍', const AccessibilityPage()));
  testWidgets('本机引擎', (t) => shot(t, '本机引擎', const EnginePage()));
  testWidgets('云同步', (t) => shot(
      t,
      '云同步',
      CloudSyncPage(
          initial: CloudSyncConfig(
              enabled: true,
              url: 'https://dav.example.com',
              username: 'demo',
              folder: 'XiCore'))));
  testWidgets('关于', (t) => shot(t, '关于', const AboutPage(),
      expectTexts: ['XiCore']));
  testWidgets('外观', (t) => shot(t, '外观', const AppearancePage()));
  testWidgets('聊天设置', (t) => shot(t, '聊天设置', const ChatSettingsPage()));
  testWidgets('启动引导', (t) => shot(t, '启动引导', const WelcomePage()));
}
