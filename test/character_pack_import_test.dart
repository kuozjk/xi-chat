import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/backup/character_pack.dart';
import 'package:xi_chat/backup/import_export_ui.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/characters_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/xi_paths.dart';

/// 本批：角色包导入导出 + 旧软件备份/人设/记忆兼容导入 + 纯文本识别。
/// 一步操作：选文件 → 预览 → 导入；不支持明确提示，不假报。
void main() {
  // 1x1 png
  final pngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');

  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_pack').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      return switch (c.method) {
        'saveText' => true,
        'reminderGate' => null,
        _ => null,
      };
    });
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
  });

  setUp(() async {
    CharacterStore.I.resetForTest([
      CharacterProfile(
          id: 'char_cur',
          templateId: 'gentle',
          name: '当前角色',
          callUser: '你',
          selfCall: '我',
          personaText: '当前人设',
          voiceId: 'system'),
    ], 'char_cur');
    await LocalMemoryStore.load();
    for (final e in LocalMemoryStore.items.toList()) {
      await LocalMemoryStore.remove(e.id);
    }
    await AppPrefs.I.setTtsSpeed(1.0);
  });

  test('角色包导出：人设+记忆+头像+声音齐，不含钥匙/密码/会话', () async {
    final avatar = File('${XiPaths.dir}/src-avatar.png');
    await avatar.writeAsBytes(pngBytes);
    final ch = CharacterProfile(
        id: 'char_a',
        templateId: 'lively',
        name: '小满',
        callUser: '哥',
        selfCall: '我',
        personaText: '你是小满，活泼开朗。',
        avatarPath: avatar.path,
        voiceId: 'breeze',
        sessionIds: ['sess_secret_session']);
    await LocalMemoryStore.add('喜欢热美式', characterId: 'char_a');
    await LocalMemoryStore.add('别人的记忆', characterId: 'char_cur');
    await AppPrefs.I.setTtsSpeed(1.2);

    final pack = await CharacterPack.exportPack(ch);
    final text = jsonEncode(pack);
    expect(pack['kind'], 'character-pack');
    expect(text.contains('sess_secret_session'), isFalse);
    expect(text.toLowerCase().contains('apikey'), isFalse);
    expect(text.toLowerCase().contains('password'), isFalse);
    final c = pack['character'] as Map;
    expect((c['avatar'] as Map)['base64'], isNotEmpty);
    expect((c['voice'] as Map)['voiceId'], 'breeze');
    expect((c['voice'] as Map)['speed'], 1.2);
    expect((pack['memories'] as List).length, 1);
    expect(CharacterPack.fileNameFor(ch), '小满-角色包.json');

    // 解析预览
    final preview = ImportParser.parse('小满-角色包.json', utf8.encode(text));
    expect(preview.canImport, isTrue);
    expect(preview.formatLabel, '角色包');
    expect(preview.characters.single.name, '小满');
    expect(preview.characters.single.avatarBytes, isNotNull);
    expect(preview.memories.single.text, '喜欢热美式');

    // 导入：新建不覆盖、切换过去、记忆与头像落盘、语速跟随
    final r = await ImportApplier.apply(preview);
    expect(r.charactersAdded, 1);
    expect(r.memoriesAdded, 1);
    expect(r.switchedToName, '小满');
    expect(CharacterStore.I.characters.length, 2);
    expect(CharacterStore.I.profile.name, '小满');
    expect(CharacterStore.I.profile.callUser, '哥');
    expect(File(CharacterStore.I.profile.avatarPath).existsSync(), isTrue);
    expect(
        LocalMemoryStore.forCharacter(CharacterStore.I.profile.id)
            .map((e) => e.text),
        ['喜欢热美式']);
    expect(AppPrefs.I.ttsSpeed, 1.2);
  });

  test('导入套用到现有汐模板：替换人设记忆，不新建角色', () async {
    final xi =
        CharacterProfile.fromTemplate(kCharacterTemplates.first, callUser: '哥')
          ..id = 'char_xi';
    CharacterStore.I.resetForTest([xi], 'char_xi');
    final preview = ImportParser.parse(
        '旧备份.json',
        utf8.encode(jsonEncode({
          'app': 'xicore',
          'kind': 'character-pack',
          'version': 1,
          'character': {
            'name': 'xiaoxi',
            'personaText': '旧软件里的人设，导入后替换模板人设。',
          },
          'memories': [
            {'text': '旧记忆一条'}
          ],
        })));
    // 解析形态若不是单角色，至少保证预览可导入
    expect(preview.canImport, isTrue);
    final r = await ImportApplier.apply(preview, applyToExistingId: 'char_xi');
    expect(r.charactersAdded, 0);
    expect(CharacterStore.I.characters.length, 1);
    expect(CharacterStore.I.profile.id, 'char_xi');
    expect(CharacterStore.I.profile.name, '汐');
    expect(CharacterStore.I.profile.callUser, '哥');
    expect(CharacterStore.I.profile.templateId, 'xi');
    expect(LocalMemoryStore.forCharacter('char_xi'), isNotEmpty);
  });

  test('头像文件没了如实写明，不假装带上', () async {
    final ch = CharacterProfile(
        id: 'char_b',
        templateId: 'gentle',
        name: '阿澈',
        callUser: '你',
        selfCall: '我',
        personaText: '人设',
        avatarPath: '${XiPaths.dir}/不存在.png');
    final pack = await CharacterPack.exportPack(ch);
    final c = pack['character'] as Map;
    expect(c['avatar'], isNull);
    expect(c['avatarNote'], contains('没带上'));
    final preview = ImportParser.parse('x.json', utf8.encode(jsonEncode(pack)));
    expect(preview.warnings.join(), contains('没带上'));
    expect(preview.characters.single.avatarBytes, isNull);
  });

  test('旧格式：多角色档案 / 单角色 / 旧人设文件 / 旧记忆文件', () async {
    // characters.json 形态 + 同文件本机记忆按角色归位
    var p = ImportParser.parse(
        'characters.json',
        utf8.encode(jsonEncode({
          'activeId': 'old1',
          'characters': [
            {
              'id': 'old1',
              'templateId': 'gentle',
              'name': '旧甲',
              'callUser': '你',
              'selfCall': '我',
              'personaText': '旧甲人设',
              'avatarPath': '/somewhere/a.png',
              'voiceId': 'system',
              'sessionIds': ['s1'],
            },
            {
              'id': 'old2',
              'name': '旧乙',
              'personaText': '旧乙人设',
            },
          ],
          'localMemories': [
            {
              'id': 'm1',
              'characterId': 'old2',
              'text': '旧乙的记忆',
              'createdAt': 1,
              'updatedAt': 1
            },
          ],
        })));
    expect(p.formatLabel, '旧角色文件');
    expect(p.characters.map((e) => e.name), ['旧甲', '旧乙']);
    expect(p.memories.single.ownerIndex, 1);
    expect(p.warnings.join(), contains('头像带不过来'));
    var r = await ImportApplier.apply(p, switchToFirst: false);
    expect(r.charactersAdded, 2);
    expect(CharacterStore.I.profile.name, '当前角色'); // 没切换
    final yi = CharacterStore.I.characters.firstWhere((e) => e.name == '旧乙');
    expect(LocalMemoryStore.forCharacter(yi.id).single.text, '旧乙的记忆');
    expect(yi.sessionIds, isEmpty); // 旧会话不带进来

    // character.json 单角色形态
    p = ImportParser.parse(
        'character.json',
        utf8.encode(jsonEncode({
          'name': '单角色',
          'callUser': '哥',
          'personaText': '单角色人设，写得够长一点点。',
        })));
    expect(p.characters.single.name, '单角色');
    expect(p.characters.single.callUser, '哥');

    // personas.json：current 排第一
    p = ImportParser.parse(
        'personas.json',
        utf8.encode(jsonEncode({
          'mode': 'x',
          'current': 'p2',
          'personas': [
            {'id': 'p1', 'name': '甲人设', 'text': '甲的人设文本'},
            {'id': 'p2', 'name': '乙人设', 'text': '乙的人设文本'},
          ],
        })));
    expect(p.formatLabel, '旧人设文件');
    expect(p.characters.map((e) => e.name), ['乙人设', '甲人设']);

    // fish-memory 形态：已删条目不复活，记到当前角色，重复导入不翻倍
    final fish = jsonEncode({
      'memories': [
        {
          'id': 'a',
          'text': '爱吃辣',
          'at': '2026-12-01T00:00:00Z',
          'category': '',
          'tags': ['手动']
        },
        {'id': 'b', 'text': '已删的', 'deletedAt': '2026-12-02T00:00:00Z'},
        {'id': 'c', 'text': '怕冷'},
      ],
    });
    p = ImportParser.parse('ws.json', utf8.encode(fish));
    expect(p.formatLabel, '旧记忆文件');
    expect(p.memories.map((e) => e.text), ['爱吃辣', '怕冷']);
    r = await ImportApplier.apply(p);
    expect(r.memoriesAdded, 2);
    r = await ImportApplier.apply(
        ImportParser.parse('ws.json', utf8.encode(fish)));
    expect(r.memoriesAdded, 0);
    expect(LocalMemoryStore.forCharacter('char_cur').length, 2);
  });

  test('完整备份 v2 / 旧版备份 v1 走合并恢复预览；只有聊天存留档并明说', () {
    var p = ImportParser.parse(
        'xi-chat-full-backup-20261231.json',
        utf8.encode(jsonEncode({
          'ok': true,
          'app': 'xi-chat',
          'version': 2,
          'data': {
            'chat': [
              {'role': 'user', 'text': 'hi'}
            ],
            'memories': [
              {'text': '引擎记忆'}
            ],
            'moments': [],
            'persona': {'name': '甲', 'text': '人设'},
            'local': {
              'characters': {
                'activeId': 'c1',
                'list': [
                  {'id': 'c1', 'name': '甲', 'personaText': '人设'}
                ]
              },
              'localMemories': [],
              'settings': {'ttsSpeed': 1.1},
            },
          },
        })));
    expect(p.isFullBackup, isTrue);
    expect(p.formatLabel, '完整备份');
    expect(p.warnings.join(), contains('存成本机留档'));
    expect(p.warnings.join(), contains('不能变回可继续聊'));

    p = ImportParser.parse(
        'backup.json',
        utf8.encode(jsonEncode({
          'ok': true,
          'app': 'xi-chat',
          'version': 1,
          'data': {
            'chat': [],
            'memories': [
              {'text': '旧记忆'}
            ],
            'moments': [
              {'id': 'm', 'text': '动态'}
            ],
            'persona': {'name': '甲', 'text': '人设'},
          },
        })));
    expect(p.isFullBackup, isFalse);
    expect(p.formatLabel, '旧版备份');
    expect(p.characters.single.name, '甲');
    expect(p.memories.single.ownerIndex, 0);
    expect(p.legacyMoments.length, 1);

    p = ImportParser.parse(
        'xi-chat-backup.json',
        utf8.encode(jsonEncode({
          'data': {
            'chat': [
              {'role': 'user', 'text': 'hi'}
            ]
          },
        })));
    expect(p.canImport, isTrue);
    expect(p.formatLabel, '聊天留档');
    expect(p.legacyChat.length, 1);
    expect(p.warnings.join(), contains('只有聊天记录'));
    expect(p.warnings.join(), contains('不能变回可继续聊'));
  });

  test('旧版备份结构（合成数据）：建角色、162条记忆归她、切换明确、重复导入只更新', () async {
    final bytes = utf8.encode(jsonEncode({
      'ok': true,
      'app': 'xi-chat',
      'version': 1,
      'data': {
        'chat': [
          {'role': 'user', 'text': '合成聊天'}
        ],
        'memories': [
          for (var i = 0; i < 162; i++) {'id': 'm$i', 'text': '合成记忆 $i'}
        ],
        'moments': [
          {'id': 'p1', 'text': '合成动态一'},
          {'id': 'p2', 'text': '合成动态二'},
        ],
        'persona': {'name': '小满', 'text': '你是小满，温柔活泼，陪哥聊天。'},
      },
    }));
    var p = ImportParser.parse('xiaoxi-导入备份.json', bytes);
    expect(p.characters.single.name, '小满');
    expect(p.memories.length, 162);
    expect(p.legacyMoments.length, 2);
    var r = await ImportApplier.apply(p);
    expect(r.charactersAdded, 1);
    expect(r.memoriesAdded, 162);
    expect(r.switchedToName, '小满');
    expect(CharacterStore.I.profile.name, '小满');
    expect(CharacterStore.I.profile.composedPersona(), contains('温柔活泼'));
    expect(CharacterStore.I.characters.length, 2);
    expect(LocalMemoryStore.forCharacter(r.characterIds.single).length, 162);
    expect(LocalMemoryStore.forCharacter('char_cur'), isEmpty);

    p = ImportParser.parse('xiaoxi-导入备份.json', bytes);
    r = await ImportApplier.apply(p);
    expect(r.charactersAdded, 0);
    expect(r.charactersUpdated, 1);
    expect(r.memoriesAdded, 0);
    expect(CharacterStore.I.characters.length, 2);
    expect(CharacterStore.I.profile.name, '小满');
  });

  test('纯文本：人设识别名字/称呼，记忆识别条目，可改判，钥匙去掉', () async {
    var p = ImportParser.parse(
        '小汐人设.txt',
        utf8.encode('名字：小汐\n称呼你：哥\n自称：我\n'
            '你是小汐，温柔活泼，说话短句。钥匙 sk-abcdefghijklmnop1234 不要记。'));
    expect(p.formatLabel, '文本人设');
    expect(p.characters.single.name, '小汐');
    expect(p.characters.single.callUser, '哥');
    expect(p.characters.single.personaText.contains('sk-'), isFalse);
    expect(p.warnings.join(), contains('像钥匙'));

    p = ImportParser.parse(
        '记忆.txt', utf8.encode('- 喜欢热美式\n- 不吃香菜\n1. 怕冷\n# 标题不算\n'));
    expect(p.formatLabel, '文本记忆');
    expect(p.memories.map((e) => e.text), ['喜欢热美式', '不吃香菜', '怕冷']);

    // 改判：同一份文本当记忆 / 当人设
    final asMemory = p.reparsePlain(asMemory: false);
    expect(asMemory.characters, isNotEmpty);
    final back = asMemory.reparsePlain(asMemory: true);
    expect(back.memories.length, 3);

    // 文件名就是名字
    p = ImportParser.parse('阿澈.md', utf8.encode('你是阿澈，安静倾听，多听少说，先接住情绪再说事。'));
    expect(p.characters.single.name, '阿澈');
  });

  test('不支持明确提示：压缩包/网页/看不懂/空文件/损坏', () {
    var p = ImportParser.parse('backup.zip', [0x50, 0x4B, 0x03, 0x04, 1, 2]);
    expect(p.canImport, isFalse);
    expect(p.unsupported, contains('压缩包'));

    p = ImportParser.parse(
        'xi-chat.html', utf8.encode('<html><body>hi</body></html>'));
    expect(p.canImport, isFalse);
    expect(p.unsupported, contains('网页'));

    p = ImportParser.parse('x.json', utf8.encode('{"foo": 1}'));
    expect(p.canImport, isFalse);
    expect(p.unsupported, contains('能导入的是'));

    p = ImportParser.parse('x.txt', const []);
    expect(p.canImport, isFalse);

    p = ImportParser.parse('x.json', utf8.encode('{"kind": "character-pack",'));
    expect(p.canImport, isFalse);
    expect(p.unsupported, contains('损坏'));
  });

  test('文件里混了钥匙字段：警告且不导入', () {
    final p = ImportParser.parse(
        'personas.json',
        utf8.encode(jsonEncode({
          'apiKey': 'SECRET_VALUE',
          'personas': [
            {'id': 'p1', 'name': '甲', 'text': '甲人设', 'password': 'hunter2'},
          ],
        })));
    expect(p.canImport, isTrue);
    expect(p.warnings.join(), contains('钥匙/密码'));
    expect(p.characters.single.personaText.contains('SECRET'), isFalse);
  });

  // ---------------------------------------------------------- 截图
  Widget app(Widget child) => MaterialApp(
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: child);

  Future<void> shotSheet(
      WidgetTester tester, ImportPreview preview, String name) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(GlassRoot(
        child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Builder(
                builder: (ctx) => Center(
                    child: ElevatedButton(
                        onPressed: () async {
                          final message = await showGlassSheet<String>(
                              context: ctx,
                              isScrollControlled: true,
                              builder: (_) => ImportPreviewSheet(
                                  preview: preview, fileName: '小满-角色包.json'));
                          if (message != null && ctx.mounted) {
                            ScaffoldMessenger.of(ctx)
                                .showSnackBar(SnackBar(content: Text(message)));
                          }
                        },
                        child: const Text('打开预览'))))))));
    await tester.tap(find.text('打开预览'));
    await tester.pump(const Duration(milliseconds: 600));
    await expectGoldenFile(find.byType(ImportPreviewSheet), 'goldens/$name');
  }

  testWidgets('导入预览弹层：角色包看清再导入，无术语', (tester) async {
    final preview = ImportParser.parse(
        '小满-角色包.json',
        utf8.encode(jsonEncode({
          'app': 'xicore',
          'kind': 'character-pack',
          'version': 1,
          'character': {
            'name': '小满',
            'callUser': '哥',
            'personaText': '你是小满，活泼开朗，爱聊天爱开玩笑。',
            'voice': {'voiceId': 'breeze', 'speed': 1.2},
          },
          'memories': [
            {'text': '喜欢热美式'},
            {'text': '不吃香菜'},
          ],
        })));
    await shotSheet(tester, preview, 'import-preview-pack.png');
    expect(find.text('导入预览'), findsOneWidget);
    expect(find.textContaining('新角色「小满」'), findsWidgets);
    expect(find.text('就导入'), findsOneWidget);
    expect(find.textContaining('JSON'), findsNothing);
    expect(find.textContaining('http'), findsNothing);
    expect(find.textContaining('DSH'), findsNothing);
  });

  testWidgets('旧版备份预览与导入后角色页：名字和162条看得见', (tester) async {
    final preview = ImportParser.parse(
        'xiaoxi-导入备份.json',
        utf8.encode(jsonEncode({
          'ok': true,
          'version': 1,
          'data': {
            'memories': [
              for (var i = 0; i < 162; i++) {'text': '合成记忆 $i'}
            ],
            'moments': [
              {'id': 'p1', 'text': '合成动态一'},
              {'id': 'p2', 'text': '合成动态二'},
            ],
            'persona': {'name': '小满', 'text': '你是小满，温柔活泼，陪哥聊天。'},
          },
        })));
    await shotSheet(tester, preview, 'import-preview-legacy-backup.png');
    expect(find.textContaining('新角色「小满」'), findsWidgets);
    expect(find.textContaining('记忆 162 条'), findsOneWidget);
    expect(find.textContaining('动态 2 条'), findsOneWidget);
    expect(find.textContaining('导入后切换到「小满」'), findsOneWidget);
    await tester.ensureVisible(find.text('就导入'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('就导入'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('导入好了').evaluate().isNotEmpty) break;
    }
    expect(CharacterStore.I.profile.name, '小满');
    expect(find.textContaining('导入好了'), findsOneWidget);
    expect(find.textContaining('现在陪你的是「小满」'), findsOneWidget);

    await tester.pumpWidget(app(const CharactersPage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('小满'), findsOneWidget);
    expect(find.textContaining('记忆 162 条'), findsOneWidget);
    expect(find.text('当前角色'), findsWidgets);
    await expectGoldenFile(find.byType(CharactersPage),
        'goldens/characters-after-legacy-import.png');
  });

  testWidgets('导入预览弹层：不支持明确说清，不给导入按钮', (tester) async {
    final preview = ImportParser.parse('backup.zip', [0x50, 0x4B, 3, 4]);
    await shotSheet(tester, preview, 'import-preview-unsupported.png');
    expect(find.text('这个文件导不了'), findsOneWidget);
    expect(find.text('就导入'), findsNothing);
    expect(find.text('知道了'), findsOneWidget);
  });

  testWidgets('导入预览：可套用到现有汐，不新建', (tester) async {
    final xi =
        CharacterProfile.fromTemplate(kCharacterTemplates.first, callUser: '哥')
          ..id = 'char_xi';
    CharacterStore.I.resetForTest([xi], 'char_xi');
    final preview = ImportParser.parse(
        '旧备份.json',
        utf8.encode(jsonEncode({
          'app': 'xicore',
          'kind': 'character-pack',
          'version': 1,
          'character': {
            'name': 'xiaoxi',
            'personaText': '旧软件里的人设，导入后替换模板人设。',
          },
          'memories': [
            {'text': '旧记忆一条'}
          ],
        })));
    await shotSheet(tester, preview, 'import-apply-to-xi.png');
    expect(find.text('套用到现有「汐」'), findsOneWidget);
    expect(find.text('新建角色'), findsOneWidget);
    expect(find.textContaining('不新建'), findsWidgets);
  });

  testWidgets('角色页只指路导入去设置（唯一权威入口）', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const CharactersPage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('导入角色 / 记忆去设置里'), findsOneWidget);
    expect(find.textContaining('导入只有一处'), findsOneWidget);
    await expectGoldenFile(
        find.byType(CharactersPage), 'goldens/characters-import-entry.png');
  });
}
