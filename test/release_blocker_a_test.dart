import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/main.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/xi_paths.dart';

/// 发布阻断修复 A（原生/生命周期）Dart 侧回归：
/// characters.json.bak 真恢复、系统字号尊重、引擎失败态停止/重启可用。
void main() {
  late Directory dir;
  final store = CharacterStore.I;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_blocker_a_');
    XiPaths.dirOverride = dir.path;
    store.resetForTest([CharacterProfile.initial()], '');
    store.recoveredFromBackup = false;
    store.loadError = '';
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> seedSavedCharacter(String name) async {
    final p = CharacterProfile(
      id: 'char_keep',
      templateId: 'gentle',
      name: name,
      callUser: '哥',
      selfCall: '我',
      personaText: '人设文本',
      voiceId: 'breeze',
    );
    store.resetForTest([p], 'char_keep');
    expect(await store.persistOnly(), isTrue);
  }

  test('主文件损坏时从 .bak 真恢复，坏文件另存不丢', () async {
    await seedSavedCharacter('小满');
    // 保存后 .bak 应是最新一份
    expect(await File('${dir.path}/characters.json.bak').exists(), isTrue);
    await File('${dir.path}/characters.json')
        .writeAsString('{"characters": [损坏');
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.profile.name, '小满');
    expect(store.recoveredFromBackup, isTrue);
    expect(store.loadError, isNotEmpty);
    // 坏文件另存留证，主文件已被备份恢复
    final corrupt = dir
        .listSync()
        .where((e) => e.path.contains('characters.json.corrupt-'))
        .toList();
    expect(corrupt.length, 1);
    expect(await File('${dir.path}/characters.json').readAsString(),
        contains('小满'));
  });

  test('主文件丢失时从 .bak 恢复', () async {
    await seedSavedCharacter('阿澈');
    await File('${dir.path}/characters.json').delete();
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.profile.name, '阿澈');
    expect(store.recoveredFromBackup, isTrue);
  });

  test('主文件和备份都坏时明说，不静默', () async {
    await seedSavedCharacter('小满');
    await File('${dir.path}/characters.json').writeAsString('坏');
    await File('${dir.path}/characters.json.bak').writeAsString('也坏');
    store.resetForTest([CharacterProfile.initial()], '');
    await store.load();
    expect(store.recoveredFromBackup, isFalse);
    expect(store.loadError, contains('都读不出来'));
    // 坏主文件仍另存，没有被覆盖掉
    expect(
        dir
            .listSync()
            .any((e) => e.path.contains('characters.json.corrupt-')),
        isTrue);
  });

  test('坏主文件保存时不覆盖好备份', () async {
    await seedSavedCharacter('小满');
    final bakBefore =
        await File('${dir.path}/characters.json.bak').readAsString();
    await File('${dir.path}/characters.json').writeAsString('坏');
    // 内存里改名后保存：旧主文件是坏的，不能拿它覆盖 .bak；
    // 保存成功后 .bak 更新为新内容（含新名字），不是坏内容。
    store.profile.name = '新名字';
    expect(await store.persistOnly(), isTrue);
    final bakAfter =
        await File('${dir.path}/characters.json.bak').readAsString();
    expect(bakAfter, isNot('坏'));
    expect(bakAfter, contains('新名字'));
    expect(bakBefore, contains('小满'));
  });

  test('系统字号有限修正：没开简单模式不突然大字', () {
    expect(xiEffectiveTextScale(system: 1.3, app: 1.0, bigMode: false), 1.15);
    expect(xiEffectiveTextScale(system: 1.3, app: 1.1, bigMode: false),
        closeTo(1.265, 0.001));
    // 小字号保底 0.9，不叠到 0.765 把辅助字挤没
    expect(xiEffectiveTextScale(system: 0.85, app: 1.0, bigMode: false), 0.9);
    expect(xiEffectiveTextScale(system: 0.85, app: 0.9, bigMode: false), 0.9);
    // 简单/盲人模式保底一档，但系统更大时不压小
    expect(xiEffectiveTextScale(system: 1.0, app: 1.0, bigMode: true), 1.25);
    expect(xiEffectiveTextScale(system: 1.6, app: 1.0, bigMode: true), 1.6);
    // 系统倍率异常按 1 算
    expect(xiEffectiveTextScale(system: 0, app: 1.0, bigMode: false), 1.0);
  });

  test('引擎失败态停止/重启可用，已停止只给启动', () {
    for (final s in [
      '启动失败：引擎退出了（1），可在 设置 → 引擎 里重启',
      '引擎启动超时，正在重启…',
      '启动失败：缺少运行环境包',
      '解包失败（2），坏包已清理',
      '已就绪',
      '正在启动引擎，等待就绪…',
    ]) {
      expect(xiEngineCanStop(s), isTrue, reason: s);
      expect(xiEngineCanRestart(s), isTrue, reason: s);
    }
    expect(xiEngineCanStop('已停止'), isFalse);
    expect(xiEngineCanRestart('已停止'), isFalse);
    expect(xiEngineCanStop(''), isFalse);
    expect(xiEngineCanRestart(''), isFalse);
    expect(xiEngineFailed('启动失败：引擎退出了（1）'), isTrue);
  });
}
