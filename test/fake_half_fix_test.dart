import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/browser_page.dart';
import 'package:xi_chat/pages/cloud_sync_page.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/sync/cloud_sync.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

Widget _app(Widget child) =>
    MaterialApp(theme: xiTheme(true), home: child);

void main() {
  setUpAll(() {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_half').path;
  });

  testWidgets('模型页离线不显固定默认已确认', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const ModelPage()));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('还不能确认'), findsOneWidget);
    expect(find.text('还没固定'), findsNothing);
    expect(find.textContaining('引擎还没连上，还不能确认'), findsWidgets);
  });

  testWidgets('浏览器没网页时电脑版/缩放/复制链接禁用', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const BrowserPage(webViewEnabled: false)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('浏览器菜单'));
    await tester.pumpAndSettle();
    final desktop = tester.widget<CheckedPopupMenuItem<String>>(
        find.byWidgetPredicate(
            (w) => w is CheckedPopupMenuItem<String> && w.value == 'desktop'));
    expect(desktop.enabled, isFalse);
    expect(desktop.checked, isFalse);
    final copy = tester.widget<PopupMenuItem<String>>(find.byWidgetPredicate(
        (w) => w is PopupMenuItem<String> && w.value == 'copy'));
    expect(copy.enabled, isFalse);
    final zoom = tester.widget<PopupMenuItem<String>>(find.byWidgetPredicate(
        (w) => w is PopupMenuItem<String> && w.value == 'zoomIn'));
    expect(zoom.enabled, isFalse);
  });

  testWidgets('云同步明说手动、有关闭不联网的测试门槛和保存按钮',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(CloudSyncPage(
        initial: CloudSyncConfig(enabled: false, folder: 'XiCore'))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('手动上传下载，不会自动同步'), findsOneWidget);
    expect(find.text('保存设置'), findsOneWidget);
    expect(find.textContaining('开关关着不会联网测试'), findsOneWidget);
  });

  testWidgets('语音页 DeepSeek 探活说明与语速生效范围', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const VoicePage()));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('点选先确认能用'), findsOneWidget);
    expect(find.textContaining('自定义声音的语音条生效'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  test('设置页文案如实：保活/云同步/模型尾随不用原始 id', () {
    final src = File('lib/pages/settings_page.dart').readAsStringSync();
    expect(src, isNot(contains('系统不会为了省电杀掉它')));
    expect(src, contains('厂商自启动限制仍可能杀后台'));
    expect(src, contains("'手动同步'"));
    expect(src, isNot(contains("? '已开启'")));
    expect(src, contains('modelDisplayName(model, providerId: provider)'));
    expect(src, contains("'还没确认'"));
  });

  test('语音自定义保存验钥匙、聊天语音条带语速', () {
    final voice = File('lib/pages/voice_page.dart').readAsStringSync();
    expect(voice, contains('还差钥匙，填了保存才能用'));
    expect(voice, contains("voiceTest({'kind': 'tts', 'provider': 'deepseek'})"));
    final api = File('lib/api/xi_api.dart').readAsStringSync();
    expect(api, contains("'speed': speed ?? AppPrefs.I.ttsSpeed"));
  });
}
