import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/xi_paths.dart';

/// 菜单/弹窗/底部表统一深色玻璃的代表截图（真实页面触发，非样板拼图）。
/// 图存 goals 目录给人看；CI 上没有基准图时 golden_helper 自动跳过对比。
const _shotDir = '../../goals/xi-chat/files/screenshots-ui-fix';

Widget app(Widget child) {
  final base = xiTheme(true);
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      appBarTheme: base.appBarTheme.copyWith(
          titleTextStyle: base.appBarTheme.titleTextStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        textStyle:
            base.popupMenuTheme.textStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        labelTextStyle: WidgetStatePropertyAll(
            base.popupMenuTheme.textStyle?.copyWith(fontFamily: 'NotoSansCJK')),
      ),
    ),
    home: child,
  );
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
    ], '');
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const CharactersPage()));
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('角色菜单：图标行 + 危险项转红', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).last);
    await tester.pumpAndSettle();
    // 切换行内已有胶囊，菜单留设为主要/编辑/复制/导出/删除五项
    expect(find.byType(XiMenuRow), findsNWidgets(5));
    expect(find.text('设为主要'), findsOneWidget);
    expect(find.text('导出角色包'), findsWidgets); // 菜单项 + 页上胶囊
    expect(find.text('切换到这个角色'), findsNothing);
    expect(find.text('删除角色'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), '$_shotDir/01-character-menu-dark.png');
  });

  testWidgets('删除弹窗：危险图标块 + 胶囊按钮', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除角色'));
    await tester.pumpAndSettle();
    expect(find.byType(XiDialog), findsOneWidget);
    expect(find.textContaining('删除「'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), '$_shotDir/02-delete-dialog-dark.png');
  });

  testWidgets('新建角色底部表：实底玻璃 + 图标标题 + 选中勾', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.text('＋ 新建角色'));
    await tester.pumpAndSettle();
    expect(find.text('新建角色'), findsOneWidget);
    expect(find.byIcon(Icons.add_circle_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsWidgets);
    await expectGoldenFile(
        find.byType(MaterialApp), '$_shotDir/03-create-sheet-dark.png');
  });

  testWidgets('紧凑开关尺寸', (tester) async {
    await tester.pumpWidget(app(Scaffold(
      body: Center(child: XiSwitch(value: true, onChanged: (_) {})),
    )));
    final size = tester.getSize(find.byType(XiSwitch));
    expect(size.width, lessThan(52));
    expect(size.height, lessThan(32));
  });
}
