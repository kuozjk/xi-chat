// 回归：LocalMemoryStore.removeForCharacter / mergeBackup 落盘失败
// 只抛错不回滚 _items——界面以为删了/合了，文件里没变，重启复活/丢一半。
// 同文件 add/update/remove/copyForCharacter 都有回滚，这两处照补。
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_mem_rollback_');
    XiPaths.dirOverride = dir.path;
    await LocalMemoryStore.load();
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// 堵住落盘：临时文件路径占成目录，writeVerifiedSync 必失败，
  /// 原文件 local_memories.json 不动。
  Future<void> blockSave() =>
      Directory('${dir.path}/local_memories.json.tmp').create();

  Future<void> unblockSave() =>
      Directory('${dir.path}/local_memories.json.tmp').delete();

  List<String> texts(String cid) =>
      LocalMemoryStore.forCharacter(cid).map((e) => e.text).toList();

  test('removeForCharacter 落盘失败：抛错且内存回滚，重启不复活', () async {
    await LocalMemoryStore.add('甲的记忆', characterId: 'char-a');
    await LocalMemoryStore.add('乙的记忆', characterId: 'char-b');

    await blockSave();
    await expectLater(LocalMemoryStore.removeForCharacter('char-a'),
        throwsA(isA<StateError>()));
    expect(texts('char-a'), ['甲的记忆'], reason: '没落盘就退回旧的');
    expect(texts('char-b'), ['乙的记忆']);

    // 文件里也还是旧的：重新 load 不多不少
    await unblockSave();
    await LocalMemoryStore.load();
    expect(texts('char-a'), ['甲的记忆']);
    expect(texts('char-b'), ['乙的记忆']);

    // 落盘恢复后真删得掉
    expect(await LocalMemoryStore.removeForCharacter('char-a'), 1);
    expect(texts('char-a'), isEmpty);
    await LocalMemoryStore.load();
    expect(texts('char-a'), isEmpty);
    expect(texts('char-b'), ['乙的记忆']);
  });

  test('mergeBackup 落盘失败：整批回滚（新增+更新都不留）', () async {
    final old = await LocalMemoryStore.add('旧说法', characterId: 'char-a');

    await blockSave();
    await expectLater(
        LocalMemoryStore.mergeBackup([
          // 同 id 更新（更新时间更新）
          LocalMemoryItem(
              id: old.id,
              characterId: 'char-a',
              text: '新说法',
              createdAt: old.createdAt,
              updatedAt: old.updatedAt + 1000),
          // 新增一条
          const LocalMemoryItem(
              id: 'mem-incoming-1',
              characterId: 'char-a',
              text: '备份带进来的',
              createdAt: 1,
              updatedAt: 1),
        ]),
        throwsA(isA<StateError>()));
    expect(texts('char-a'), ['旧说法'], reason: '没落盘整批退回，不留一半');

    await unblockSave();
    await LocalMemoryStore.load();
    expect(texts('char-a'), ['旧说法']);

    // 落盘恢复后同一批真合得进去，重试不重复
    final changed = await LocalMemoryStore.mergeBackup([
      LocalMemoryItem(
          id: old.id,
          characterId: 'char-a',
          text: '新说法',
          createdAt: old.createdAt,
          updatedAt: old.updatedAt + 1000),
      const LocalMemoryItem(
          id: 'mem-incoming-1',
          characterId: 'char-a',
          text: '备份带进来的',
          createdAt: 1,
          updatedAt: 1),
    ]);
    expect(changed, 2);
    expect(texts('char-a'), containsAll(['新说法', '备份带进来的']));
    await LocalMemoryStore.load();
    expect(texts('char-a'), containsAll(['新说法', '备份带进来的']));
    expect(LocalMemoryStore.forCharacter('char-a').length, 2);
  });
}
