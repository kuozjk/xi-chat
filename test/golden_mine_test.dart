import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_mine').path;
    final cid = CharacterStore.I.profile.id;
    await LocalMemoryStore.add('喜欢热美式', characterId: cid);
    await LocalMemoryStore.add('周末去看海', characterId: cid);
    await LocalMemoryStore.add('别人的记忆', characterId: 'other');
    final loader = FontLoader('NotoSansCJK');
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
  testWidgets('mine offline real counts', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(
              textTheme:
                  theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
          home: const HomePage()));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.tap(find.text('我的').last);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('离线 · 本机数据'), findsOneWidget);
    expect(find.text('刷新'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('本机 2 条'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本机 2 条'), findsOneWidget);
    expect(find.text('2 条（本机）'), findsOneWidget);
    expect(find.text('正在'), findsNothing);
    expect(find.textContaining('在一起 1 天'), findsOneWidget);
    expect(find.text('日常设置'), findsNothing);
    // 模型只归设置，「我的」不再重复放
    expect(find.text('模型'), findsNothing);
    expect(find.text('角色与记忆'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/mine.png');
  });
}
