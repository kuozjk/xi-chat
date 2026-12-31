import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';

void main() {
  test('预置多家服务商且含自定义 OpenAI 兼容', () {
    expect(kModelProviders.length, greaterThanOrEqualTo(6));
    expect(providerOf('custom').apiStyle, 'openai-compatible');
    expect(providerOf('不存在').id, 'custom');
  });
  test('配置校验说人话：地址/模型/钥匙', () {
    final c = ModelConfig(providerId: 'custom', baseUrl: 'http://example.com', model: '');
    final p = c.validate();
    expect(p.join(), contains('https'));
    expect(p.join(), contains('模型名'));
    expect(p.join(), contains('钥匙'));
  });
  test('合法配置通过，导出默认不带钥匙', () {
    final c = ModelConfig.fromPreset(providerOf('deepseek'))..apiKey = 'user-own-key';
    expect(c.validate(), isEmpty);
    expect(c.toJson().containsKey('apiKey'), isFalse);
  });
  test('真实模型名与思考等级', () {
    expect(providerOf('deepseek').displayNameOf('deepseek-flash'), 'DeepSeek V4.1 Flash');
    expect(providerOf('deepseek').displayNameOf('deepseek-v4-pro'), 'DeepSeek V4 Pro');
    expect(effortChoicesFor('deepseek','deepseek-flash').map((e)=>e.$1), containsAll(['','none','low','high','max']));
    expect(effortChoicesFor('kimi','kimi-k3.2-flash').map((e)=>e.$1), isNot(contains('none')));
    for (final p in kModelProviders.where((e)=>e.id!='custom')) {
      expect(p.models, isNotEmpty, reason: p.id);
      expect(p.optionOf(p.defaultModel), isNotNull, reason: p.id);
    }
  });
}
