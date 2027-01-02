import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/plugins/plugin_catalog.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/tr_text.dart';
import 'package:xi_chat/xi_paths.dart';

Widget _app(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xiTheme(true),
      home: child,
    );

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('xicore_uifix_');
    XiPaths.dirOverride = dir.path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async => null);
  });

  tearDown(() async {
    VoiceCallSession.end();
  });

  test('插件市场中文说明：英文简介按关键词给中文，原中文保留', () {
    expect(
      PluginCatalog.chineseSummary({
        'name': 'dsh-memory',
        'description': 'Long-term memory for your agent',
        'tags': ['memory'],
        'category': '记忆与上下文',
      }),
      contains('长期记忆'),
    );
    expect(
      PluginCatalog.chineseSummary({
        'name': 'x',
        'description': '给角色加天气查询',
        'tags': [],
        'category': '其他',
      }),
      '给角色加天气查询',
    );
    expect(
      PluginCatalog.chineseSummary({
        'name': 'zzz',
        'description': 'Something obscure',
        'tags': [],
        'category': '其他',
      }),
      contains('作者没写中文介绍'),
    );
    expect(PluginCatalog.tagZh('memory'), '记忆');
    expect(PluginCatalog.tagZh('unknown-tag'), 'unknown-tag');
  });

  test('更新说明清理：去 markdown、去纯版本号行、限 6 行', () {
    final notes = cleanReleaseNotes('''
## v1.0.1+210
- **修复**滑动卡顿
- 新增 `插件市场` 中文说明

1.0.1
- 第三条
''');
    expect(notes, contains('修复滑动卡顿'));
    expect(notes, contains('新增 插件市场 中文说明'));
    expect(notes, isNot(contains('v1.0.1')));
    expect(cleanReleaseNotes(''), isEmpty);
  });

  testWidgets('语言：Text.rich 逐段翻译，浏览器页也跟随', (tester) async {
    await tester.runAsync(() => AppPrefs.I.setLanguage('en'));
    await tester.pumpWidget(_app(const Scaffold(
      body: Text.rich(TextSpan(children: [
        TextSpan(text: '设置'),
        TextSpan(text: ' · '),
        TextSpan(text: '动态'),
      ])),
    )));
    expect(find.textContaining('Settings'), findsOneWidget);
    expect(find.textContaining('Moments'), findsOneWidget);

    await tester.pumpWidget(_app(const BrowserPage(webViewEnabled: false)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('Browser menu'), findsOneWidget);
    await tester.runAsync(() => AppPrefs.I.setLanguage('zh_CN'));
  });

  testWidgets('浏览器菜单：带状态副标题，没网页时写明原因', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const BrowserPage(webViewEnabled: false)));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('浏览器菜单'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('刷新'), findsOneWidget);
    expect(find.text('电脑版网页'), findsOneWidget);
    expect(find.text('历史记录'), findsOneWidget);
    expect(find.text('先打开一个网页'), findsWidgets);
    expect(find.text('还没有'), findsWidgets);
  });

  testWidgets('通话最小化：收起留小条、点小条回来、结束真挂断', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(Scaffold(
      body: Builder(
        builder: (ctx) => Center(
          child: FilledButton(
            onPressed: () => VoiceCallSession.open(ctx),
            child: const Text('开语音'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('开语音'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('结束'), findsOneWidget);

    // 收起：页面退出但小条留着，通话没挂断
    await tester.tap(find.byTooltip('收起，通话继续'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('结束'), findsNothing);
    expect(find.byTooltip('回到语音聊天'), findsOneWidget);
    expect(find.byTooltip('结束语音聊天'), findsOneWidget);

    // 点小条回到同一通
    await tester.tap(find.byTooltip('回到语音聊天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('结束'), findsOneWidget);
    expect(find.byTooltip('回到语音聊天'), findsNothing);

    // 再收起后从小条结束：小条消失
    await tester.tap(find.byTooltip('收起，通话继续'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('结束语音聊天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('回到语音聊天'), findsNothing);
    expect(find.text('开语音'), findsOneWidget);
  });
}
