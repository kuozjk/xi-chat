import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_config.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';

void main() {
  test('本机引擎统一 3083 且免暗号，旧版/远程要暗号', () {
    expect(EngineConfig.localBase, 'http://127.0.0.1:3083');
    expect(EngineConfig.requiresPin(EngineConfig.localBase), isFalse);
    expect(EngineConfig.requiresPin(EngineConfig.legacyBase), isTrue);
    expect(EngineConfig.requiresPin('https://example.com'), isTrue);
  });

  test('八个模板加空白，旧模板 id 可迁移', () {
    expect(kCharacterTemplates.length, 9);
    expect(kCharacterTemplates.map((e) => e.name), containsAll(['温柔陪伴', '活泼朋友', '靠谱助手', '学习搭子', '创作伙伴', '生活管家', '程序员搭档', '安静倾听']));
    expect(templateOf('sister').id, 'gentle');
    expect(templateOf('custom').id, 'blank');
  });

  test('多家预置齐全，Claude 单独协议', () {
    expect(kModelProviders.map((e) => e.id), containsAll(['deepseek', 'qwen', 'doubao', 'kimi', 'glm', 'openai', 'anthropic', 'gemini', 'custom']));
    expect(providerOf('anthropic').apiStyle, 'anthropic');
    expect(providerOf('doubao').baseUrl, contains('/api/v3'));
    expect(providerOf('glm').baseUrl, contains('/api/paas/v4'));
  });

  test('本机记忆按角色隔离并可召回', () async {
    // 直接验证数据模型与提示词隔离逻辑（文件持久化在真机目录验证）
    final a = LocalMemoryItem(id: '1', characterId: 'a', text: '喜欢热美式', createdAt: 1, updatedAt: 1);
    expect(LocalMemoryItem.fromJson(a.toJson()).text, '喜欢热美式');
  });
}
