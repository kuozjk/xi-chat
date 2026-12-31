// ignore_for_file: unnecessary_overrides
// 全应用溢出自查：窄屏 360 + 大字号 1.3（简单/盲人模式至少 1.25，
// 真机截图字号更大）逐页滚动到底，任何 RenderFlex 溢出都算失败。
// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-overflow-fix。
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/xi_paths.dart';
import 'package:xi_chat/pages/splash_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/my_xi_page.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/pages/memory_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/pages/notification_page.dart';
import 'package:xi_chat/pages/permission_page.dart';
import 'package:xi_chat/pages/settings_page.dart';
import 'package:xi_chat/pages/appearance_page.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/pages/files_page.dart';
import 'package:xi_chat/pages/plugins_page.dart';
import 'package:xi_chat/pages/plugin_market_page.dart';
import 'package:xi_chat/pages/tasks_page.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/pages/accessibility_page.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/pages/cloud_sync_page.dart';
import 'package:xi_chat/pages/professional_page.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/pages/media_gen_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/widgets/glass.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

const _shotDir = '../../goals/xi-chat/files/screenshots-overflow-fix';

Future<void> _shot(WidgetTester tester, String name, {Finder? finder}) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await tester.pump(const Duration(milliseconds: 600));
  await expectLater(finder ?? find.byType(MaterialApp),
      matchesGoldenFile('$_shotDir/$name.png'));
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_overflow').path;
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
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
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

  Widget app(Widget page) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: page,
      );

  final errors = <String>[];

  Future<void> audit(WidgetTester tester, String name, Widget page,
      {bool shot = false}) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app(page));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    void collect(String when) {
      final ex = tester.takeException();
      if (ex != null) errors.add('$name $when: $ex');
    }

    collect('首屏');
    if (shot) await _shot(tester, name);
    // 逐屏滚到底，沿途布局溢出都会抛
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      for (var i = 0; i < 14; i++) {
        await tester.drag(scrollables.first, const Offset(0, -520),
            warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 250));
        collect('滚动$i');
      }
    }
    if (shot) await _shot(tester, '$name-bottom');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }

  final pages = <String, Widget>{
    'splash': const SplashPage(),
    'welcome': const WelcomePage(),
    'home': const HomePage(),
    'chat': const ChatPage(),
    'characters': const CharactersPage(),
    'my-character': const MyXiPage(),
    'model': const ModelPage(),
    'engine': const EnginePage(),
    'persona': const PersonaPage(),
    'memory': const MemoryPage(),
    'voice': const VoicePage(),
    'voice-call': const VoiceCallPage(),
    'notification': const NotificationPage(),
    'permission': const PermissionPage(),
    'settings': const SettingsPage(),
    'appearance': const AppearancePage(),
    'about': const AboutPage(),
    'files': const FilesPage(),
    'plugins': const PluginsPage(),
    'plugin-market': const PluginMarketPage(),
    'tasks': const TasksPage(),
    'life-assistant': const LifeAssistantPage(),
    'account': const AccountPage(),
    'accessibility': const AccessibilityPage(),
    'our-days': const OurDaysPage(),
    'password-vault': const PasswordVaultPage(),
    'cloud-sync': const CloudSyncPage(),
    'professional': const ProfessionalPage(),
    'browser': const BrowserPage(webViewEnabled: false),
    'chat-settings': const ChatSettingsPage(),
    'media-gen': const MediaGenPage(),
  };
  pages.forEach((name, page) {
    testWidgets('overflow $name', (tester) => audit(tester, name, page));
  });

  // 英文更长：真机外观页 Preview 标签就是英文时溢出的。
  for (final e in <String, Widget>{
    'appearance-en': const AppearancePage(),
    'browser-en': const BrowserPage(webViewEnabled: false),
    'settings-en': const SettingsPage(),
    'chat-settings-en': const ChatSettingsPage(),
    'memory-en': const MemoryPage(),
    'model-en': const ModelPage(),
  }.entries) {
    testWidgets('overflow ${e.key}', (tester) async {
      await tester.runAsync(() => AppPrefs.I.setLanguage('en'));
      try {
        await audit(tester, e.key, e.value);
      } finally {
        await tester.runAsync(() => AppPrefs.I.setLanguage('zh_CN'));
      }
    });
  }

  testWidgets('overflow welcome step2 templates', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app(const WelcomePage()));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('下一步'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('创建角色'), findsOneWidget);
    expect(find.textContaining('官方模板'), findsWidgets);
    expect(tester.takeException(), isNull, reason: '欢迎页模板卡不能有黄黑溢出条');
    await _shot(tester, 'welcome-step2');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('overflow chat attach menu 360x640 large font', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showGlassSheet<void>(
                  context: context,
                  builder: (_) => ChatAttachMenuSheet(onAction: (_) {}),
                ),
                child: const Text('打开附件菜单'),
              ),
            ),
          ),
        ),
      ));
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('打开附件菜单'));
    await tester.pump(const Duration(milliseconds: 600));
    // 真机曾在此 BOTTOM OVERFLOW 0.500px（生成视频行）
    expect(find.text('生成视频'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '附件菜单大字号矮屏不能底部溢出');
    await _shot(tester, 'chat-attach-menu');
    // 菜单可滚动，六项都够得着
    await tester.drag(find.text('生成视频'), const Offset(0, -200),
        warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('相册'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  testWidgets('model list + summary + detail pages no overflow',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => call.method == 'getOwnPin' ? '1234' : null);
    HttpServer? server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        final path = req.uri.path;
        if (path == '/api/login') {
          req.response.headers.add('set-cookie', 'xi=test; Path=/');
          req.response.write(jsonEncode({'ok': true}));
        } else if (path == '/api/models') {
          req.response.write(jsonEncode({
            'groups': [
              {
                'id': 'deepseek-official',
                'name': 'DeepSeek',
                'models': [
                  {'id': 'deepseek-chat', 'name': 'DeepSeek Chat'}
                ]
              }
            ]
          }));
        } else if (path == '/api/model') {
          req.response.write(jsonEncode({
            'selected': {
              'provider': 'deepseek-official',
              'model': 'deepseek-chat'
            }
          }));
        } else if (path == '/api/channels') {
          req.response.write(jsonEncode({
            'channels': [
              {
                'id': 'deepseek-official',
                'category': 'official',
                'name': 'DeepSeek',
                'keyConfigured': true,
                'models': ['deepseek-chat']
              },
            ],
            'default': {
              'provider': 'deepseek-official',
              'model': 'deepseek-chat',
              'rememberLastSelection': true
            }
          }));
        } else if (path == '/api/channels/auth/flows') {
          req.response.write(jsonEncode({
            'flows': [
              {'key': 'openai-codex', 'label': 'ChatGPT'}
            ]
          }));
        } else {
          req.response.write(jsonEncode({'ok': true}));
        }
        await req.response.close();
      });
    });
    addTearDown(() {
      XiApi.debugSetBaseForTest(null);
      server?.close(force: true);
    });

    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app(const ModelPage()));
      await Future.delayed(const Duration(seconds: 2));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    final scrollable = find
        .descendant(
            of: find.byType(ListView).first, matching: find.byType(Scrollable))
        .first;

    // 顶部汇总卡 + 换模型弹窗（只选模型）大字号不溢出
    expect(find.text('现在用的模型'), findsOneWidget);
    expect(find.text('思考等级'), findsOneWidget);
    await tester.tap(find.text('换现在用的模型'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('这里只换模型'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '选模型弹窗不能溢出');
    await _shot(tester, 'model-pick-sheet');
    await tester.tapAt(const Offset(180, 60));
    await tester.pump(const Duration(milliseconds: 400));

    // 服务列表各段只出现一次、都可达
    const sections = ['选一家配置', '更多服务', '我添加的服务', '本地模型', '用账号登录'];
    final seen = <String>{};
    for (var i = 0; i < 24; i++) {
      for (final t in sections) {
        final n = find.text(t).evaluate().length;
        expect(n, lessThanOrEqualTo(1), reason: '$t 同屏出现 $n 次');
        if (n == 1) seen.add(t);
      }
      if (seen.length == sections.length &&
          find.text('用账号登录').evaluate().isNotEmpty) {
        break;
      }
      await tester.drag(scrollable, const Offset(0, -520));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    }
    expect(seen, containsAll(sections), reason: '各段都应可达');
    await _shot(tester, 'model-list-bottom');

    // 添加服务单独设置页大字号不溢出
    for (var i = 0; i < 8 && find.text('添加服务').evaluate().isEmpty; i++) {
      await tester.drag(scrollable, const Offset(0, 520));
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.ensureVisible(find.text('添加服务').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('添加服务').first);
    await tester.pumpAndSettle();
    expect(find.text('配钥匙'), findsOneWidget);
    expect(find.text('OpenAI 兼容（常用）'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '添加服务设置页不能溢出');
    await _shot(tester, 'model-add-service-detail');
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();

    // 添加本地模型设置页同样不溢出
    await tester.scrollUntilVisible(find.text('添加本地模型'), 300,
        scrollable: scrollable);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('添加本地模型').first);
    await tester.pumpAndSettle();
    expect(find.text('配钥匙'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '添加本地模型设置页不能溢出');
    await _shot(tester, 'model-add-local-detail');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });

  test('overflow audit summary', () {
    if (errors.isNotEmpty) {
      // ignore: avoid_print
      print('OVERFLOW/ERRORS:\n${errors.join('\n---\n')}');
    }
    expect(errors, isEmpty, reason: '全应用大字号溢出自查应无溢出');
  });
}
