import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_voice').path;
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
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('voice offline truthful', (tester) async {
    await pump(tester, const VoicePage());
    expect(find.text('离线 · 本机设置'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.textContaining('读取中'), findsNothing);
    expect(find.textContaining('温柔版A'), findsNothing);
    expect(find.text('自然声音（Breeze）'), findsOneWidget);
    expect(find.text('音色与语速'), findsNothing);
    expect(find.text('试听当前声音'), findsOneWidget);
    expect(find.text('DeepSeek'), findsNothing);
    expect(find.textContaining('先改本机设置'), findsNothing);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/voice.png'));
  });

  testWidgets('voice bottom switches', (tester) async {
    await pump(tester, const VoicePage());
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('听写语言'), findsOneWidget);
    expect(find.text('自动朗读回复'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/voice-bottom.png'));
  });

  testWidgets('voice configure tts dialog', (tester) async {
    await pump(tester, const VoicePage());
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    expect(find.text('自定义朗读服务'), findsOneWidget);
    expect(find.text('服务地址'), findsOneWidget);
    expect(find.text('API Key'), findsOneWidget);
    expect(find.text('测连接'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/voice-configure-tts.png'));
  });

  testWidgets('voice configure asr dialog', (tester) async {
    await pump(tester, const VoicePage());
    await tester.scrollUntilVisible(find.text('设置').last, 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    expect(find.text('自定义识别服务'), findsOneWidget);
    expect(find.text('音色'), findsNothing);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/voice-configure-asr.png'));
  });

  testWidgets('voice call not fake connected', (tester) async {
    await pump(tester, const VoiceCallPage());
    expect(find.textContaining('通话中'), findsNothing);
    expect(find.text('未连接'), findsOneWidget);
    expect(find.text('重试连接'), findsOneWidget);
    expect(find.text('挂断'), findsOneWidget);
    expect(find.text('连上后说话'), findsOneWidget);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/voice-call.png'));
  });
}
