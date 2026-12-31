// 聊天/角色/记忆/动态剩余按钮查修：复制带记忆头像独立、删除清孤儿、
// 记忆召回、自定义声音应用口径。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/character/character_switch.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/our_days/our_days_cache.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  late Directory dir;
  final store = CharacterStore.I;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_chat_rest_');
    XiPaths.dirOverride = dir.path;
    store.resetForTest([CharacterProfile.initial()], '');
    await LocalMemoryStore.load();
    for (final e in LocalMemoryStore.items.toList()) {
      await LocalMemoryStore.remove(e.id);
    }
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('复制角色带记忆和独立头像，之后互不影响', () async {
    final a = await store.createFromTemplate(kCharacterTemplates[0], name: '原版');
    final avatarDir = Directory('${dir.path}/avatars');
    await avatarDir.create(recursive: true);
    final avatar = File('${avatarDir.path}/${a.id}.png');
    await avatar.writeAsBytes([1, 2, 3]);
    a.avatarPath = avatar.path;
    await store.persistOnly();
    await LocalMemoryStore.add('喜欢热美式', characterId: a.id);
    await LocalMemoryStore.add('周末去看海', characterId: a.id);

    final copy = await store.duplicate(a.id);
    expect(copy, isNotNull);
    // 头像独立文件
    expect(copy!.avatarPath, isNot(a.avatarPath));
    expect(await File(copy.avatarPath).readAsBytes(), [1, 2, 3]);
    // 记忆复制成独立一份
    final copied = LocalMemoryStore.forCharacter(copy.id);
    expect(copied.map((e) => e.text).toSet(), {'喜欢热美式', '周末去看海'});
    expect(
        copied.map((e) => e.id).toSet().intersection(
            LocalMemoryStore.forCharacter(a.id).map((e) => e.id).toSet()),
        isEmpty);
    // 删副本的记忆/头像不影响原版
    await LocalMemoryStore.remove(copied.first.id);
    expect(LocalMemoryStore.forCharacter(a.id).length, 2);
    await File(copy.avatarPath).delete();
    expect(await avatar.exists(), isTrue);
    // 重启加载后副本记忆还在
    await LocalMemoryStore.load();
    expect(LocalMemoryStore.forCharacter(copy.id).length, 1);
  });

  test('删除角色清孤儿：记忆/动态/日子/会话缓存/头像/草稿', () async {
    final a = await store.createFromTemplate(kCharacterTemplates[0], name: '甲');
    final b = await store.createFromTemplate(kCharacterTemplates[1], name: '乙');
    final avatarDir = Directory('${dir.path}/avatars');
    await avatarDir.create(recursive: true);
    final avatar = File('${avatarDir.path}/${b.id}.png');
    await avatar.writeAsBytes([9]);
    b.avatarPath = avatar.path;
    b.sessionIds = ['sess-b'];
    await store.persistOnly();
    await LocalMemoryStore.add('甲的记忆', characterId: a.id);
    await LocalMemoryStore.add('乙的记忆', characterId: b.id);
    await MomentsCache.save(b.id, [
      {'id': 'm1', 'text': '乙的动态', 'characterId': b.id}
    ]);
    await OurDaysCache.save(b.id, [
      {'id': 'd1', 'text': '乙的回忆', 'characterId': b.id}
    ]);
    await SessionCache.save(b.id, [
      {'sessionId': 'sess-b', 'title': '乙的聊天'}
    ]);
    await XiPaths.file('chat_draft_sess-b.txt').writeAsString('草稿');

    expect(await store.delete(b.id), isTrue);
    expect(LocalMemoryStore.forCharacter(b.id), isEmpty);
    expect(LocalMemoryStore.forCharacter(a.id).single.text, '甲的记忆');
    expect(await MomentsCache.load(b.id), isEmpty);
    expect(await OurDaysCache.load(b.id), isEmpty);
    expect(await SessionCache.load(b.id), isEmpty);
    expect(await avatar.exists(), isFalse);
    expect(await XiPaths.file('chat_draft_sess-b.txt').exists(), isFalse);
  });

  test('记忆召回：中文问题命中旧记忆，promptText 带召回', () async {
    // 先记一条旧的，再灌 35 条新的把它挤出最近 30 条
    await LocalMemoryStore.add('哥喜欢喝热美式，不吃香菜', characterId: 'c1');
    for (var i = 0; i < 35; i++) {
      await LocalMemoryStore.add('日常小事第$i件', characterId: 'c1');
    }
    final hits = LocalMemoryStore.recall('我喜欢喝什么咖啡', characterId: 'c1');
    expect(hits.map((e) => e.text), contains('哥喜欢喝热美式，不吃香菜'));
    // 不带 query 时旧记忆不在最近 30 条里；带 query 召回进来
    expect(LocalMemoryStore.promptText(characterId: 'c1'),
        isNot(contains('热美式')));
    expect(
        LocalMemoryStore.promptText(characterId: 'c1', query: '我喜欢喝什么咖啡'),
        contains('热美式'));
    // 不相关的不凑数、别的角色不串
    expect(LocalMemoryStore.recall('量子力学', characterId: 'c1'), isEmpty);
    expect(LocalMemoryStore.recall('热美式', characterId: 'c2'), isEmpty);
  });

  test('自定义声音标识应用口径', () async {
    expect(isCustomVoiceId('alloy'), isTrue);
    expect(isCustomVoiceId('openai'), isFalse);
    expect(isCustomVoiceId('system'), isFalse);
    expect(ttsModeForVoiceId('alloy'), 'openai');
    expect(customVoiceName('alloy'), 'alloy');
    expect(customVoiceName('breeze'), '');
    expect(voiceLabelOf('alloy'), contains('自定义声音'));
    final ch = CharacterProfile.initial()..voiceId = 'alloy';
    await applyCharacterVoice(ch);
    expect(AppPrefs.I.ttsMode, 'openai');
    ch.voiceId = 'system';
    await applyCharacterVoice(ch);
    expect(AppPrefs.I.ttsMode, 'system');
  });
}
