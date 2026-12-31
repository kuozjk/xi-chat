import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/media_attachments.dart';
import 'golden_helper.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => true);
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

  test('voice strip width grows with seconds and caps', () {
    expect(voiceStripWidth(2), lessThan(voiceStripWidth(10)));
    expect(voiceStripWidth(60), 220);
    expect(voiceDurationLabel(7.4), '7″');
    expect(attachmentKind({'mime': 'video/mp4'}), 'video');
    expect(attachmentKind({'kind': 'voice', 'mime': 'audio/wav'}), 'voice');
  });

  testWidgets('moments attachments + voice strip render', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: Scaffold(
        backgroundColor: const Color(0xFF071826),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text('动态',
                  style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: Colors.white)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0x1FFFFFFF),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('汐',
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                            color: Colors.white)),
                    const SizedBox(height: 8),
                    const Text('今天去看了海，给你留了一条语音。',
                        style: TextStyle(
                            fontSize: 15, height: 1.5, color: Colors.white)),
                    MediaAttachments(attachments: [
                      {
                        'id': 'up-voice',
                        'name': 'voice-1.wav',
                        'mime': 'audio/wav',
                        'kind': 'voice',
                        'dur': 7,
                        'size': 32000,
                      },
                      {
                        'id': 'up-video',
                        'name': '海边.mp4',
                        'mime': 'video/mp4',
                        'kind': 'video',
                        'size': 5242880,
                      },
                      {
                        'id': 'up-file',
                        'name': '复习提纲.pdf',
                        'mime': 'application/pdf',
                        'kind': 'file',
                        'size': 204800,
                      },
                    ]),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Align(
                alignment: Alignment.centerLeft,
                child: VoiceStrip(attachment: {
                  'id': 'up-reply',
                  'name': 'voice-2.wav',
                  'mime': 'audio/wav',
                  'kind': 'voice',
                  'dur': 12,
                }),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 4, left: 4),
                child: Text('转文字',
                    style: TextStyle(fontSize: 11, color: Colors.white54)),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('7″'), findsOneWidget);
    expect(find.text('12″'), findsOneWidget);
    expect(find.byType(InlineVideo), findsOneWidget);
    expect(find.textContaining('下载后看'), findsNothing);
    expect(find.text('复习提纲.pdf'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-media-voice/moments-voice.png');
  });
}
