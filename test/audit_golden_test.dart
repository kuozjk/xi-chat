import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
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
import 'package:xi_chat/pages/tasks_page.dart';
import 'package:xi_chat/pages/life_assistant_page.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/pages/accessibility_page.dart';
import 'package:xi_chat/pages/our_days_page.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => null);
    // 本机数据预置到临时目录：离线页先显示本机内容，而不是无缓存转圈。
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_audit').path;
    final cid = CharacterStore.I.profile.id;
    await LocalMemoryStore.add('哥喜欢喝热美式，不吃香菜。', characterId: cid);
    await LocalMemoryStore.add('晚自习后想吃热乎的面。', characterId: cid);
    await SessionCache.save(cid, [
      {
        'sessionId': 's1',
        'title': '晚自习后聊聊',
        'preview': '今天复习得怎么样？',
        'updatedAt': DateTime(2026,12,30,20,18).millisecondsSinceEpoch
      },
      {
        'sessionId': 's2',
        'title': '周末计划',
        'preview': '想去看海吗',
        'updatedAt': DateTime(2026,12,30,19,18).millisecondsSinceEpoch
      },
    ]);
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
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  Future<void> shot(WidgetTester tester, String name, Widget page,
      {String? tapText}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final base = xiTheme(true);
    final theme = base.copyWith(
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK'),
          secondaryLabelStyle: base.chipTheme.secondaryLabelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
    // 真实异步等本机文件/离线状态落定再截，不在转圈时机截图。
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme, home: page));
      await Future.delayed(const Duration(milliseconds: 400));
    });
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 150));
      if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
    }
    await tester.pump(const Duration(milliseconds: 300));
    if (tapText != null) {
      final f = find.text(tapText).last;
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 600));
      }
    }
    if (name == '03-messages' || name == '09-model' || name == '12-memory') {
      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: '$name 离线不能只转圈');
      expect(find.textContaining('正在连接引擎'), findsNothing,
          reason: '$name 不能停在正在连接引擎');
    }
    if (name == '03-messages') {
      expect(find.text('晚自习后聊聊'), findsOneWidget,
          reason: '消息页先显示本机缓存会话');
      expect(find.text('离线 · 本机数据'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
    }
    if (name == '12-memory') {
      expect(find.textContaining('哥喜欢喝热美式'), findsOneWidget);
    }
    if (name == '13-voice') {
      await tester.scrollUntilVisible(find.text('自动'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 300));
      for (final t in ['自动', '中文', 'English', '日本語']) {
        expect(find.text(t), findsWidgets, reason: '听写语言 $t 应正常显示');
      }
    }
    final ex = tester.takeException();
    if (ex != null) debugPrint('AUDIT-EXCEPTION $name: $ex');
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/audit-b/$name.png');
    // drain timers
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  }

  final pages = <String, Widget>{
    '01-splash': const SplashPage(),
    '02-welcome-create': const WelcomePage(),
    '03-messages': const HomePage(),
    '06-chat': const ChatPage(),
    '07-characters': const CharactersPage(),
    '08-my-character': const MyXiPage(),
    '09-model': const ModelPage(),
    '10-engine': const EnginePage(),
    '11-persona': const PersonaPage(),
    '12-memory': const MemoryPage(),
    '13-voice': const VoicePage(),
    '14-voice-call': const VoiceCallPage(),
    '15-notification': const NotificationPage(),
    '16-permission': const PermissionPage(),
    '17-settings': const SettingsPage(),
    '18-appearance': const AppearancePage(),
    '19-about': const AboutPage(),
    '20-files': const FilesPage(),
    '21-plugins': const PluginsPage(),
    '22-tasks': const TasksPage(),
    '23-life-assistant': const LifeAssistantPage(),
    '24-account': const AccountPage(),
    '25-accessibility': const AccessibilityPage(),
    '26-our-days': const OurDaysPage(),
    '27-password-vault': const PasswordVaultPage(),
  };
  pages.forEach((name, page) {
    testWidgets(name, (tester) => shot(tester, name, page));
  });
  testWidgets('04-moments', (tester) =>
      shot(tester, '04-moments', const HomePage(), tapText: '动态'));
  testWidgets('05-mine', (tester) =>
      shot(tester, '05-mine', const HomePage(), tapText: '我的'));
}
