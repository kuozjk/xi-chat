import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/pages/my_xi_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

Widget app(Widget child) => MaterialApp(
    theme: xiTheme(true).copyWith(
        textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
    home: child);

Future<void> expectGolden(Finder finder, String name) async {
  if (!File('test/goldens/$name').existsSync() &&
      Platform.environment['UPDATE_GOLDENS'] != '1') {
    markTestSkipped('golden 基准图未提交，跳过对比: $name');
    return;
  }
  await expectLater(finder, matchesGoldenFile('goldens/$name'));
}

void main() {
  setUpAll(() async {
    XiPaths.dirOverride = Directory.systemTemp.path;
    final loader = FontLoader('NotoSansCJK');
    var hasCjk = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final file = File(path);
      if (!await file.exists()) continue;
      hasCjk = true;
      loader.addFont(
          Future.value(ByteData.sublistView(await file.readAsBytes())));
    }
    if (hasCjk) await loader.load();
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <String>[
      if (flutterRoot != null)
        '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ];
    for (final path in candidates) {
      final file = File(path);
      if (!await file.exists()) continue;
      final icons = FontLoader('MaterialIcons');
      icons.addFont(file.readAsBytes().then((b) => ByteData.sublistView(b)));
      await icons.load();
      break;
    }
    CharacterStore.I.resetForTest([
      CharacterProfile.fromTemplate(kCharacterTemplates[0])
        ..name = '小满'
        ..voiceId = 'breeze',
      CharacterProfile.fromTemplate(kCharacterTemplates[3])
        ..name = '阿澈'
        ..voiceId = 'system',
      CharacterProfile.blank(name: '从零开始'),
    ], '');
  });

  Future<void> shot(WidgetTester tester, Widget page, String name) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(page));
    await tester.pump(const Duration(milliseconds: 400));
    await expectGolden(find.byType(page.runtimeType), name);
  }

  testWidgets('多角色列表真实渲染', (tester) async {
    await shot(tester, const CharactersPage(), 'characters-list.png');
    expect(find.text('正在陪伴'), findsOneWidget);
    expect(find.text('其他角色'), findsOneWidget);
    expect(find.text('当前角色'), findsOneWidget);
    expect(find.text('切换'), findsNWidgets(2));
    expect(find.text('编辑资料'), findsOneWidget);
    expect(find.text('小满'), findsOneWidget);
    expect(find.text('＋ 新建角色'), findsOneWidget);
  });

  testWidgets('我的角色合并为当前角色编辑页', (tester) async {
    await shot(tester, const MyXiPage(), 'my-character.png');
    expect(find.text('编辑当前角色'), findsOneWidget);
    expect(find.text('全部角色'), findsNothing);
    expect(find.text('其他角色'), findsNothing);
    expect(find.text('角色名字'), findsOneWidget);
    expect(find.text('人设'), findsOneWidget);
    expect(find.text('记忆'), findsOneWidget);
  });

  testWidgets('人设子页真实渲染', (tester) async {
    await shot(tester, const PersonaPage(), 'persona.png');
  });
}
