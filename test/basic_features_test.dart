import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/api/engine_config.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_basic_');
    XiPaths.dirOverride = dir.path;
    CharacterStore.I.resetForTest([CharacterProfile.initial()], '');
    await LocalMemoryStore.load();
  });
  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('启动引导基础：本机3083免暗号，远程要暗号，3082不认', () {
    expect(EngineConfig.localPort, 3083);
    expect(EngineConfig.requiresPin(EngineConfig.localBase), isFalse);
    expect(EngineConfig.requiresPin('http://127.0.0.1:3082'), isTrue);
    expect(EngineConfig.requiresPin('https://example.com'), isTrue);
    expect(kCharacterTemplates.length, 17); // 汐+八模板+空白
  });

  test('记忆增删召回持久化', () async {
    final a = await LocalMemoryStore.add('喜欢吃磷虾干', characterId: 'c1');
    await LocalMemoryStore.add('下周三考试', characterId: 'c1');
    await LocalMemoryStore.add('别人的记忆', characterId: 'c2');
    expect(LocalMemoryStore.forCharacter('c1').length, 2);
    expect(LocalMemoryStore.recall('磷虾', characterId: 'c1').length, 1);
    expect(LocalMemoryStore.recall('磷虾', characterId: 'c2'), isEmpty);
    await LocalMemoryStore.remove(a.id);
    expect(LocalMemoryStore.forCharacter('c1').length, 1);
    // 重启加载不丢、删了不复活
    await LocalMemoryStore.load();
    expect(LocalMemoryStore.forCharacter('c1').length, 1);
    expect(LocalMemoryStore.forCharacter('c1').first.text, '下周三考试');
  });

  test('模型配置校验与导出不带钥匙', () {
    final bad = ModelConfig(providerId: 'deepseek', baseUrl: '', model: '', apiKey: '');
    expect(bad.validate(), isNotEmpty);
    final ok = ModelConfig(
        providerId: 'deepseek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-flash',
        apiKey: 'sk-test');
    expect(ok.validate(), isEmpty);
    expect(ok.toJson().toString().contains('sk-test'), isFalse);
    expect(ModelConfig.fromJson(ok.toJson(includeKey: true)).apiKey, 'sk-test');
  });

  test('角色创建切换删除基础闭环', () async {
    final store = CharacterStore.I;
    final a = await store.createFromTemplate(kCharacterTemplates[1], name: '阿活');
    final b = await store.createBlank(name: '空白君');
    expect(store.characters.length, 3);
    await store.switchTo(a.id);
    expect(store.profile.name, '阿活');
    await store.delete(b.id);
    expect(store.characters.length, 2);
    expect(store.profile.name, '阿活');
  });

  testWidgets('创建角色卡片大字号不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(false),
      builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!),
      home: const WelcomePage(),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
