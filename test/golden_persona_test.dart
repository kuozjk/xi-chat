import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/theme/tokens.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc','/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']) {
      final f = File(path); if (!await f.exists()) continue; has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [if (root != null) '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf', '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'];
    for (final path in cand) { final f=File(path); if(!await f.exists()) continue; final i=FontLoader('MaterialIcons'); i.addFont(f.readAsBytes().then((b)=>ByteData.sublistView(b))); await i.load(); break; }
  });
  testWidgets('人设页占位符不漏', (tester) async {
    tester.view.physicalSize = const Size(390, 844); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: xiTheme(true).copyWith(textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')), home: const PersonaPage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('{name}'), findsNothing);
    expect(find.textContaining('{callUser}'), findsNothing);
    expect(find.textContaining('{selfCall}'), findsNothing);
    expect(find.text('定位'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('改人设'), 200,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    expect(find.text('改人设'), findsOneWidget);
    await expectGoldenFile(find.byType(PersonaPage), 'goldens/persona.png');
  });
  testWidgets('点改人设后弹窗', (tester) async {
    tester.view.physicalSize = const Size(390, 844); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final base = xiTheme(true);
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
    await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: theme, home: const PersonaPage()));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.text('改人设'), 200,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.text('改人设'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('改人设'));
    for (var i = 0; i < 30; i++) { await tester.pump(const Duration(milliseconds: 100)); } // 路由+列表懒构建
    expect(find.text('分段写，改哪段点哪段'), findsNothing);
    expect(find.textContaining('的人设'), findsOneWidget);
    expect(find.text('她是谁', skipOffstage: false), findsOneWidget);
    tester.state<ScrollableState>(find.byType(Scrollable).last).position.jumpTo(400); await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('怎么说话', skipOffstage: false), findsOneWidget); // 列表懒构建，滚到才建
    expect(find.text('算了'), findsOneWidget);
    expect(find.text('保存人设'), findsOneWidget);
    expect(find.textContaining('{name}'), findsNothing);
    expect(find.textContaining('{callUser}'), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/persona-edit.png');
  });
}
