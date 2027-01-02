import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/splash_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/tide_x_badge.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_perf').path;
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

  testWidgets('首次准备界面显示真实阶段且不跳过', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final base = xiTheme(true);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: const SplashPage(),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(TideXBadge), findsOneWidget);
    expect(find.text('正在准备运行环境…'), findsOneWidget);
    expect(find.text('点一下跳过'), findsNothing);
    expect(find.text('准备环境'), findsOneWidget);
    expect(find.text('连接确认'), findsOneWidget);
    expect(find.textContaining('只等这一次'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp),
        '../../goals/xi-chat/files/screenshots-perf-voice-startup/preparation.png');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('头像按显示尺寸解码，图没了回退首字', (tester) async {
    // 1x1 PNG
    final png = File('${XiPaths.dirOverride}/avatar.png');
    png.writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII='));
    CharacterProfile profile(String path) => CharacterProfile(
        templateId: 't',
        name: '小满',
        callUser: '你',
        selfCall: '我',
        personaText: '',
        avatarPath: path);
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(body: CharacterAvatar(character: profile(png.path))),
    ));
    final box = tester.widget<Container>(find.byType(Container).first);
    final deco = box.decoration as BoxDecoration;
    final img = deco.image!.image;
    expect(img, isA<ResizeImage>());
    expect((img as ResizeImage).width, 156); // 52 显示宽 x3，不整图解码

    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(
          body: CharacterAvatar(character: profile('/no/such/avatar.png'))),
    ));
    expect(find.text('小'), findsOneWidget);
  });

  test('图标 A 优化版：自适应前景背景单色与启动 logo 一致', () {
    for (final f in [
      'assets/logo/xicore-icon.png',
      'android/app/src/main/res/drawable-nodpi/ic_tide_x_background.png',
      'android/app/src/main/res/drawable-nodpi/ic_tide_x_foreground.png',
      'android/app/src/main/res/drawable-nodpi/ic_tide_x_monochrome.png',
      'android/app/src/main/res/drawable-nodpi/ic_tide_x_launch_logo.png',
      'android/app/src/main/res/mipmap-mdpi/ic_tide_x_launcher.png',
      'android/app/src/main/res/mipmap-hdpi/ic_tide_x_launcher.png',
      'android/app/src/main/res/mipmap-xhdpi/ic_tide_x_launcher.png',
      'android/app/src/main/res/mipmap-xxhdpi/ic_tide_x_launcher.png',
      'android/app/src/main/res/mipmap-xxxhdpi/ic_tide_x_launcher.png',
    ]) {
      expect(File(f).existsSync(), isTrue, reason: f);
      expect(File(f).lengthSync(), greaterThan(1000), reason: f);
    }
    final adaptive = File(
            'android/app/src/main/res/mipmap-anydpi-v26/ic_tide_x_launcher.xml')
        .readAsStringSync();
    expect(adaptive, contains('@drawable/ic_tide_x_background'));
    expect(adaptive, contains('@drawable/ic_tide_x_foreground'));
    expect(adaptive, contains('@drawable/ic_tide_x_monochrome'));
    final launch =
        File('android/app/src/main/res/drawable/launch_background.xml')
            .readAsStringSync();
    expect(launch, contains('@drawable/ic_tide_x_launch_logo'));
    final stat = File('android/app/src/main/res/drawable/ic_stat_tide_x.xml')
        .readAsStringSync();
    expect(stat, contains('M54,54'));
  });
}
