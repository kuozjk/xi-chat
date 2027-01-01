import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  late Directory dir;
  final store = CharacterStore.I;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_chars_');
    XiPaths.dirOverride = dir.path;
    store.resetForTest([CharacterProfile.initial()], '');
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('const sessionIds 传入后可原地增删，不崩不可变列表', () {
    final p = CharacterProfile(
      id: 'char_const',
      templateId: 'gentle',
      name: '甲',
      callUser: '你',
      selfCall: '我',
      personaText: 'x',
      sessionIds: const ['sess-1'],
      activeSessionId: 'sess-1',
    );
    store.resetForTest([p], 'char_const');
    p.sessionIds.add('sess-2');
    p.sessionIds.removeWhere((id) => id == 'sess-1');
    expect(p.sessionIds, ['sess-2']);
  });

  test('迁移旧 character.json 不丢数据且不删旧文件', () async {
    final legacy = CharacterProfile(
      id: 'char_old',
      templateId: 'study',
      name: '阿澈',
      callUser: '朋友',
      selfCall: '我',
      personaText: '你是{name}，陪{callUser}学习',
      avatarPath: '/tmp/a.png',
      voiceId: 'breeze',
    );
    await File('${dir.path}/character.json')
        .writeAsString(jsonEncode(legacy.toJson()));
    await store.load();
    expect(store.characters.length, 1);
    expect(store.profile.name, '阿澈');
    expect(store.profile.callUser, '朋友');
    expect(store.profile.voiceId, 'breeze');
    expect(await File('${dir.path}/character.json').exists(), isTrue);
    expect(await File('${dir.path}/characters.json').exists(), isTrue);
  });

  test('创建模板与空白，模板名不等于角色名可改名', () async {
    expect(kCharacterTemplates.length, 10);
    expect(kCharacterTemplates.first.name, '汐');
    final a = await store.createFromTemplate(templateOf('gentle'), name: '小满');
    expect(a.name, '小满');
    expect(a.template.name, '温柔陪伴');
    expect(store.profile.id, a.id);
    final b = await store.createBlank(name: '从零开始');
    expect(b.templateId, 'blank');
    await store.rename(b.id, '新名字');
    expect(store.profile.name, '新名字');
    // 重启加载不丢
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.characters.length, 3);
    expect(store.profile.name, '新名字');
  });

  test('切换不销毁旧角色，删除至少保留一个且删当前自动切', () async {
    final a = await store.createFromTemplate(kCharacterTemplates[1], name: '甲');
    final b = await store.createFromTemplate(kCharacterTemplates[2], name: '乙');
    await store.switchTo(a.id);
    expect(store.profile.name, '甲');
    expect(store.characters.any((c) => c.id == b.id), isTrue);
    await store.delete(a.id);
    expect(store.profile.id, isNot(a.id));
    expect(store.characters.length, 2);
    // 删到只剩一个后拒绝再删
    await store.delete(store.characters.last.id);
    expect(store.characters.length, 1);
    expect(await store.delete(store.characters.first.id), isFalse);
    expect(store.characters.length, 1);
  });

  test('复制角色不带会话，头像声音按角色存取', () async {
    final a = await store.createFromTemplate(kCharacterTemplates[0], name: '原版');
    a.avatarPath = '/tmp/avatar.png';
    a.voiceId = 'deepseek';
    await store.registerSession('sess-1');
    await store.save();
    final copy = await store.duplicate(a.id);
    expect(copy, isNotNull);
    expect(copy!.name, '原版 副本');
    // 头像源文件不存在时不共用原路径，宁可没头像也不串
    expect(copy.avatarPath, isEmpty);
    expect(copy.voiceId, 'deepseek');
    expect(copy.sessionIds, isEmpty);
    expect(copy.id, isNot(a.id));
  });

  test('会话隔离：登记后只归当前角色，旧会话只迁移一次', () async {
    final a = store.profile;
    await store.claimLegacySessions(['old-1', 'old-2']);
    expect(store.ownsSession('old-1'), isTrue);
    final b = await store.createBlank(name: '乙');
    expect(store.ownsSession('old-1'), isFalse);
    await store.claimLegacySessions(['old-3']);
    expect(store.ownsSession('old-3'), isFalse);
    await store.registerSession('sess-b');
    expect(store.ownsSession('sess-b'), isTrue);
    await store.switchTo(a.id);
    expect(store.ownsSession('sess-b'), isFalse);
    expect(store.sessionClaimed('sess-b'), isTrue);
    expect(b.activeSessionId, 'sess-b');
  });

  test('记忆按角色隔离，召回只看当前角色', () async {
    await LocalMemoryStore.load();
    await LocalMemoryStore.add('喜欢热美式', characterId: 'char-a');
    await LocalMemoryStore.add('喜欢冰美式', characterId: 'char-b');
    expect(LocalMemoryStore.forCharacter('char-a').single.text, '喜欢热美式');
    expect(
        LocalMemoryStore.recall('美式', characterId: 'char-b').single.text,
        '喜欢冰美式');
    expect(LocalMemoryStore.promptText(characterId: 'char-a'),
        contains('热美式'));
    expect(LocalMemoryStore.promptText(characterId: 'char-a'),
        isNot(contains('冰美式')));
  });
}
