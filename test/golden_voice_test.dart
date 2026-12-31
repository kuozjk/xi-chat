import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/pages/voice_call_page.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';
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
          labelStyle:
              base.chipTheme.labelStyle?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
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
    expect(find.text('自然声音'), findsOneWidget);
    expect(find.textContaining('Breeze'), findsNothing);
    expect(find.text('音色与语速'), findsNothing);
    expect(find.text('听听效果'), findsOneWidget);
    expect(find.text('试听'), findsOneWidget);
    expect(find.text('语速'), findsOneWidget);
    expect(find.text('DeepSeek'), findsNothing);
    expect(find.textContaining('先改本机设置'), findsNothing);
    // 图标一律圆底（TideIconCircle 一档），没有方框/checkbox 样元素；
    // 开关与设置页同一 XiSwitch 尺寸，语言 chip 不带勾选框
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(TideIconCircle), findsWidgets);
    for (final e in find.byType(TideIconCircle).evaluate()) {
      expect(tester.getSize(find.byWidget(e.widget)),
          const Size(XiControl.iconCircle, XiControl.iconCircle));
    }
    expect(find.byType(XiSwitch), findsWidgets);
    for (final e in find.byType(XiSwitch).evaluate()) {
      expect(tester.getSize(find.byWidget(e.widget)),
          const Size(XiControl.switchWidth, XiControl.switchHeight));
    }
    for (final c in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) {
      expect(c.showCheckmark, isFalse);
    }
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/voice.png');
  });

  testWidgets('voice bottom switches', (tester) async {
    await pump(tester, const VoicePage());
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('你说话的语言'), findsOneWidget);
    expect(find.text('自动朗读回复'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-bottom.png');
  });

  testWidgets('voice configure tts dialog', (tester) async {
    await pump(tester, const VoicePage());
    // 自定义地址收在高级设置里，日常界面不露
    expect(find.text('自定义声音'), findsNothing);
    await tester.scrollUntilVisible(find.text('高级设置'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('高级设置'));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.scrollUntilVisible(find.text('自定义声音'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('自定义声音'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('自定义声音（高级）'), findsOneWidget);
    expect(find.text('服务器地址'), findsOneWidget);
    expect(find.text('钥匙'), findsOneWidget);
    expect(find.text('真发一小段试试'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-configure-tts.png');
  });

  testWidgets('voice custom asr offline says why, no fake dialog',
      (tester) async {
    await pump(tester, const VoicePage());
    await tester.scrollUntilVisible(find.text('自定义识别'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('自定义识别'));
    await tester.pump(const Duration(milliseconds: 600));
    // 离线没配过：说人话，不假开配置框；连上后点这里才填地址钥匙
    expect(find.text('引擎还没连上，配不了，先重试连接'), findsOneWidget);
    expect(find.text('自定义识别（高级）'), findsNothing);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/voice-configure-asr.png');
  });

  testWidgets('voice call not fake connected', (tester) async {
    await pump(tester, const VoiceCallPage());
    expect(find.textContaining('通话中'), findsNothing);
    expect(find.text('还没连上'), findsOneWidget);
    expect(find.text('重试连接'), findsOneWidget);
    expect(find.text('结束'), findsOneWidget);
    expect(find.text('挂断'), findsNothing);
    expect(find.text('连上后说话'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/voice-call.png');
  });
}
