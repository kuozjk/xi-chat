import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';

Future<void> shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-video-fixes/$name.png'));
}

void main() {
  setUpAll(() async {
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

  test('中文模式进度卡不露英文', () {
    final step = {
      'name': 'bash',
      'arg':
          'description=Check voice file and available tools command=ls voice.wav',
      'done': true,
      'ok': false,
      'summary':
          'Error: sandbox mode "workspace-write" is requested but no sandbox backend is usable',
    };
    expect(localizedWorkStepLabel(step, language: 'zh_CN'), '想听听这条语音');
    expect(localizedStepSummary(step['summary'] as String, language: 'zh_CN'),
        '这一步被拦下了，没做成');
    expect(localizedApprovalReason('Allow running this command?',
        language: 'zh_CN'), '需要你点头才能继续');
    // 英文模式保留原文
    expect(localizedWorkStepLabel(step, language: 'en'),
        contains('Check voice'));
  });

  test('语音气泡不露文件名和存档说明', () {
    expect(
        displayChatText('[语音消息 voice-1798706777920.wav 无法自动转写，已存档]'),
        '');
    expect(displayChatText('[语音消息 3 秒]\n在不'), '在不');
  });

  testWidgets('进度卡中文渲染无溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true)
        .copyWith(textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK'));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: GlassRoot(
          child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: ToolStepsCard(active: false, steps: [
            {
              'name': 'bash',
              'arg':
                  'description=Check voice file and available tools command=ls',
              'done': true,
              'ok': false,
              'summary': 'Error: sandbox mode is not usable',
            },
            {
              'name': 'bash',
              'arg': 'description=Check voice file again command=ls',
              'done': true,
              'ok': false,
              'summary': 'Error: tool call aborted',
            },
          ]),
        ),
      )),
    ));
    await tester.pump();
    expect(find.text('想听听这条语音'), findsNWidgets(2));
    expect(find.textContaining('Check voice'), findsNothing);
    expect(find.textContaining('sandbox'), findsNothing);
    expect(tester.takeException(), isNull);
    await shot(tester, 'progress-card-zh');
  });
}
