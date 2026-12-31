import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/backup/xi_backup.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-main-character。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-main-character/$name.png'));
}

void main() {
  late Directory dir;
  final store = CharacterStore.I;

  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_main_');
    XiPaths.dirOverride = dir.path;
    store.resetForTest([CharacterProfile.initial()], '');
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('设为主要：置顶、落盘、重启默认打开主角色', () async {
    final main =
        await store.createFromTemplate(kCharacterTemplates[0], name: '小满');
    final helper =
        await store.createFromTemplate(kCharacterTemplates[3], name: '阿澈');
    expect(await store.setMain(main.id), isTrue);
    expect(store.mainCharacter.name, '小满');
    expect(store.isMain(main.id), isTrue);
    // 列表置顶：主角色排第一，其余顺序不变
    expect(store.characters.first.id, main.id);
    // 设为主要不强行切换当前聊天
    expect(store.profile.id, helper.id);
    // 切到辅助角色后重启：默认打开主角色
    await store.switchTo(helper.id);
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.mainCharacter.name, '小满');
    expect(store.profile.name, '小满');
    expect(store.characters.first.name, '小满');
    // 不存在的角色设不了主要
    expect(await store.setMain('nope'), isFalse);
  });

  test('旧数据没设过主角色：当前角色就是主角色，不突然换人', () async {
    final a = CharacterProfile.fromTemplate(kCharacterTemplates[0])..name = '甲';
    final b = CharacterProfile.fromTemplate(kCharacterTemplates[1])..name = '乙';
    await File('${dir.path}/characters.json').writeAsString(jsonEncode({
      'activeId': b.id,
      'characters': [a.toJson(), b.toJson()],
    }));
    await store.load();
    expect(store.mainCharacter.name, '乙');
    expect(store.profile.name, '乙');
  });

  test('没显式设主要：重启跟随上次用的角色，不拽回默认模板', () async {
    final a =
        await store.createFromTemplate(kCharacterTemplates[0], name: '小满');
    await store.switchTo(a.id);
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.profile.name, '小满');
    expect(store.mainCharacter.name, '小满');
  });

  test('删掉主角色：主要自动落到剩余角色，当前也回主要', () async {
    final main =
        await store.createFromTemplate(kCharacterTemplates[0], name: '小满');
    final helper =
        await store.createFromTemplate(kCharacterTemplates[3], name: '阿澈');
    await store.setMain(main.id);
    await store.delete(main.id);
    expect(store.mainCharacter.id, isNot(main.id));
    // 当前聊天不被拽走；下次打开默认回新的主角色
    expect(store.profile.id, helper.id);
    expect(store.characters.any((c) => c.id == helper.id), isTrue);
  });

  test('完整备份带主角色，恢复后主要跟着回来', () async {
    final main =
        await store.createFromTemplate(kCharacterTemplates[0], name: '小满');
    await store.createFromTemplate(kCharacterTemplates[3], name: '阿澈');
    await store.setMain(main.id);
    final backup = XiBackup.compose(null);
    // 换一台“新机”：只剩默认角色，恢复备份
    store.resetForTest([CharacterProfile.initial()], '');
    final r = await XiBackup.restoreLocal(backup);
    expect(r, isNotNull);
    expect(store.mainCharacter.name, '小满');
    expect(store.characters.first.name, '小满');
  });

  testWidgets('全部角色页：主角色标记与设为主要入口', (tester) async {
    final main = CharacterProfile.fromTemplate(kCharacterTemplates[0])
      ..name = '小满'
      ..voiceId = 'system';
    final helper = CharacterProfile.fromTemplate(kCharacterTemplates[3])
      ..name = '阿澈'
      ..voiceId = 'system';
    final blank = CharacterProfile.blank(name: '从零开始');
    // 当前是辅助角色，主角色在其他角色里置顶并带标记
    store.resetForTest([helper, blank, main], helper.id, mainId: main.id);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: const CharactersPage(),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('主角色'), findsOneWidget);
    expect(find.text('设为主要'), findsOneWidget); // 当前角色卡上的入口
    // 其他角色顺序：主角色置顶在辅助前面
    final mainY = tester.getTopLeft(find.text('小满')).dy;
    final blankY = tester.getTopLeft(find.text('从零开始')).dy;
    expect(mainY, lessThan(blankY));
    await _shot(tester, 'characters-main');
    // 点「设为主要」：当前角色变成主角色，标记跟着走
    await tester.tap(find.text('设为主要'));
    await tester.pump();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.mainCharacter.name, '阿澈');
    expect(find.text('主角色'), findsOneWidget);
    expect(find.textContaining('主要就是他'), findsOneWidget);
    await _shot(tester, 'characters-main-active');
  });
}
