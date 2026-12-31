import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/memory_page.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_mem').path;
    final cid = CharacterStore.I.profile.id;
    await LocalMemoryStore.add('哥喜欢喝热美式，不吃香菜。', characterId: cid);
    await LocalMemoryStore.add('晚自习后想吃热乎的面。', characterId: cid);
    await LocalMemoryStore.add('别的角色的记忆不该出现', characterId: 'other');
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

  Future<void> pumpMemory(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final base = xiTheme(true);
    final theme = base.copyWith(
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
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: const MemoryPage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('memory offline local', (tester) async {
    await pumpMemory(tester);
    expect(find.textContaining('哥喜欢喝热美式'), findsOneWidget);
    expect(find.textContaining('别的角色'), findsNothing);
    expect(find.text('离线 · 本机记忆'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    // 我让记的筛选应包含本机记忆
    await tester.tap(find.text('我让记的'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('哥喜欢喝热美式'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/memory-offline.png'));
  });

  testWidgets('memory add dialog', (tester) async {
    await pumpMemory(tester);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('让角色记住一件事'), findsOneWidget);
    expect(find.text('记住'), findsOneWidget);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/memory-add.png'));
  });

  testWidgets('memory edit dialog', (tester) async {
    await pumpMemory(tester);
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('改这条记忆'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/memory-edit.png'));
  });

  testWidgets('memory delete dialog', (tester) async {
    await pumpMemory(tester);
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    expect(find.text('忘了这条？'), findsOneWidget);
    expect(find.text('删掉'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/memory-delete.png'));
  });
}
