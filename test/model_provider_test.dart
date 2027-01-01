import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/api/local_model_store.dart';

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
  test('实时列表档位只认接口元数据，未知不套通用档位', () {
    final ds = LocalModelStore.parseFetchedModel('deepseek', {
      'id': 'deepseek-flash', 'name': 'DeepSeek V4.1 Flash',
      'effort': {'supported_levels': ['low','high','max'], 'default_level': 'high'}});
    expect(ds.efforts, ['none','low','high','max']);
    expect(ds.defaultEffort, 'high');
    final unknown = LocalModelStore.parseFetchedModel('openai', {'id': 'future-model'});
    expect(unknown.efforts, isEmpty);
    expect(effortChoicesForOption(unknown).map((e)=>e.$1), ['']);
    final claude = LocalModelStore.parseFetchedModel('anthropic', {
      'id': 'claude-sonnet-5-6', 'display_name': 'Claude Sonnet 5.6',
      'capabilities': {'effort': {'low': {'supported': true}, 'medium': {'supported': true}, 'high': {'supported': true}, 'xhigh': {'supported': true}, 'max': {'supported': true}}}});
    expect(claude.efforts, ['low','medium','high','xhigh','max']);
    expect(providerOf('gemini').defaultModel, 'gemini-helium');
    expect(effortChoicesFor('gemini','gemini-helium').map((e)=>e.$1),
        ['', 'minimal', 'low', 'medium', 'high', 'xhigh']);
  });
  mergeTests();
}

void mergeTests() {
  test('三份清单收敛为单一来源', () {
    final ids = kAllProviderPresets.map((p) => p.id).toList();
    expect(ids.toSet().length, ids.length, reason: '服务商 id 不重复');
    // 高级常用服务只放上方表单没有的，不与上方选模型重复
    expect(kCommonChannelPresets.map((p) => p.id),
        ['openrouter', 'siliconflow', 'xai', 'groq', 'mistral', 'together']);
    expect(
        kCommonChannelPresets.any((p) => isMainFormProvider(p.id)), isFalse);
    expect(kCommonChannelPresets.any((p) => p.id == 'custom'), isFalse);
    expect(kLocalChannelPresets.map((p) => p.id),
        ['ollama', 'lmstudio', 'vllm']);
    expect(providerOf('openrouter').baseUrl, 'https://openrouter.ai/api/v1');
    expect(providerOf('anthropic').channelApi, 'anthropic-messages');
    expect(providerOf('gemini').channelApi, 'google-generative-ai');
    expect(providerOf('gemini').engineBaseUrl,
        'https://generativelanguage.googleapis.com/v1beta');
    expect(isMainFormProvider('deepseek'), isTrue);
    expect(isMainFormProvider('openrouter'), isFalse);
  });
  test('真实名：副标题不甩原始 id', () {
    expect(providerDisplayName('deepseek-official'), 'DeepSeek');
    expect(providerDisplayName('deepseek-account'), 'DeepSeek 账号');
    expect(modelDisplayName('deepseek-flash', providerId: 'deepseek-official'),
        'DeepSeek V4.1 Flash');
    expect(modelDisplayName('claude-opus-5-6'), 'Claude Opus 5.6');
    expect(modelDisplayName('unknown-x'), 'Unknown X');
    // 引擎默认原始 id 不原样露：归一对上预置真实名 / 通用美化
    expect(modelDisplayName('DeepSeek-V4.1-Flash', providerId: 'deepseek-official'),
        'DeepSeek V4.1 Flash');
    expect(friendlyModelName('DeepSeek-V4.1-Flash'), 'DeepSeek V4.1 Flash');
    expect(friendlyModelName('some-new_model-v2'), 'Some New Model V2');
    expect(friendlyModelName('Claude Sonnet 5.6'), 'Claude Sonnet 5.6');
    expect(providerOf('deepseek').displayNameOf('deepseek-v9-ultra'),
        'DeepSeek V9 Ultra');
    expect(channelApiLabel('openai-completions'), 'OpenAI 兼容');
    // 内部渠道 id 不露给小白
    expect(providerDisplayName('custom-qr7jjr'), '自定义服务');
    expect(providerDisplayName('local-abc123'), '本地模型');
    expect(isInternalChannelId('custom-qr7jjr'), isTrue);
    expect(isInternalChannelId('deepseek-official'), isFalse);
    expect(channelDisplayName(name: 'custom-qr7jjr', id: 'custom-qr7jjr'),
        '自定义服务');
    expect(channelDisplayName(name: '我的中转', id: 'custom-qr7jjr'), '我的中转');
    expect(channelApiLabel('weird-internal-api'), '其他类型');
  });
  test('不补假不想思考，引擎真给了才有', () {
    expect(engineEffortChoices(['low', 'high']).map((e) => e.$1),
        ['', 'low', 'high']);
    expect(engineEffortChoices(['low', 'high']).map((e) => e.$2),
        isNot(contains('不思考')));
    expect(engineEffortChoices(['off', 'low']).map((e) => e.$2),
        contains('不思考'));
    expect(engineEffortChoices(const []), isEmpty);
    expect(effortChoicesFor('kimi', 'kimi-k3').map((e) => e.$1),
        isNot(contains('none')));
  });
  test('测试连接不静默换模型，档位失效明说', () {
    final fetched = [const ModelOption('other', 'Other', ['low'], 'low')];
    final r = applyFetchedModels(
        currentModel: 'deepseek-flash', currentEffort: 'high', fetched: fetched);
    expect(r.model, 'deepseek-flash');
    expect(r.message, contains('没替你换'));
    final r2 = applyFetchedModels(
        currentModel: 'other', currentEffort: 'high', fetched: fetched);
    expect(r2.effort, '');
    expect(r2.message, contains('已改跟随默认'));
    final r3 = applyFetchedModels(
        currentModel: 'other', currentEffort: 'low', fetched: fetched);
    expect(r3.effort, 'low');
    expect(r3.message, contains('连接成功'));
  });
  test('反复保存复用已有服务并保留真实档位', () {
    final c = ModelConfig(
        providerId: 'openai',
        baseUrl: 'https://api.openai.com/v1',
        model: 'future-model',
        apiKey: 'k',
        reasoningEffort: 'high',
        modelDisplayName: 'Future Model',
        efforts: ['low', 'high'],
        defaultEffort: 'high');
    final channels = <Map<String, dynamic>>[
      {
        'id': 'custom-old',
        'name': 'OpenAI',
        'category': 'custom',
        'baseURL': 'https://api.openai.com/v1/',
        'models': ['future-model', 'keep-me']
      },
      {
        'id': 'custom-other',
        'name': '我的',
        'category': 'custom',
        'baseURL': 'https://api.openai.com/v1',
        'models': []
      },
    ];
    final reuse = findReusableChannel(channels, c);
    expect(reuse?['id'], 'custom-old');
    final payload = channelPayloadFor(c, existing: reuse);
    expect(payload['id'], 'custom-old');
    final models = payload['models'] as List;
    expect(models.first['name'], 'Future Model');
    expect(models.first['reasoningEfforts'], ['low', 'high']);
    expect(models.map((m) => m['id']), contains('keep-me'));
    // channelId 优先
    c.channelId = 'custom-other';
    expect(findReusableChannel(channels, c)?['id'], 'custom-other');
    // 配置往返保留 channelId/档位
    final back = ModelConfig.fromJson(c.toJson(includeKey: true));
    expect(back.channelId, 'custom-other');
    expect(back.efforts, ['low', 'high']);
    expect(back.modelDisplayName, 'Future Model');
  });
  test('DeepSeek 只走一条路', () {
    final groups = <Map<String, dynamic>>[
      {
        'id': 'deepseek-official',
        'models': [
          {'id': 'deepseek-flash'}
        ]
      }
    ];
    expect(deepSeekUseOfficialChannel(groups, 'deepseek-flash'), isTrue);
    expect(deepSeekUseOfficialChannel(groups, 'deepseek-v4-pro'), isFalse);
    expect(deepSeekUseOfficialChannel(const [], 'deepseek-flash'), isFalse);
    expect(
        isOfficialDeepSeekConfig(ModelConfig(
            providerId: 'deepseek',
            baseUrl: 'https://api.deepseek.com/',
            model: 'm')),
        isTrue);
    expect(
        isOfficialDeepSeekConfig(ModelConfig(
            providerId: 'deepseek', baseUrl: 'https://proxy.example.com', model: 'm')),
        isFalse);
  });
  test('沿用上次不拿默认冒充当前', () {
    final remember = modelHeadline(
        fixed: false,
        defaultProvider: 'custom-1',
        defaultModel: 'm1',
        currentProvider: 'deepseek-official',
        currentModel: 'deepseek-flash');
    expect(remember.model, 'deepseek-flash');
    expect(remember.subtitle, contains('当前聊天在用'));
    expect(remember.subtitle, contains('DeepSeek'));
    final fixed = modelHeadline(
        fixed: true,
        defaultProvider: 'custom-1',
        defaultModel: 'm1',
        currentProvider: 'deepseek-official',
        currentModel: 'deepseek-flash');
    expect(fixed.model, 'm1');
    expect(fixed.subtitle, contains('固定默认'));
    expect(fixed.subtitle, isNot(contains('custom-1')));
    final noCurrent = modelHeadline(
        fixed: false,
        defaultProvider: 'custom-1',
        defaultModel: 'm1',
        currentProvider: '',
        currentModel: '');
    expect(noCurrent.subtitle, contains('当前还没确认'));
  });

  test('思考等级默认高、跟随默认单独存、换模型带档', () {
    const efforts = ['off', 'low', 'high', 'max'];
    // 旧数据没存过（空）-> 默认高
    expect(
        resolveSummaryEffort(stored: '', efforts: efforts, modelDefault: 'high'),
        'high');
    // 明确选过跟随默认（auto）不被默认高盖掉
    expect(resolveSummaryEffort(stored: 'auto', efforts: efforts), 'auto');
    // 存过的不思考两种写法认成一档，显示用模型自己的写法
    expect(resolveSummaryEffort(stored: 'none', efforts: efforts), 'off');
    expect(resolveSummaryEffort(stored: 'max', efforts: efforts), 'max');
    // 模型不支持高时用它自己的默认，再没有就跟随默认
    expect(
        resolveSummaryEffort(
            stored: '', efforts: ['low', 'medium'], modelDefault: 'medium'),
        'medium');
    expect(resolveSummaryEffort(stored: '', efforts: const []), 'auto');
    // 换模型：当前档有就带，没有就默认高，跟随默认原样保留
    expect(effortForTargetModel(current: 'max', targetEfforts: efforts), 'max');
    expect(
        effortForTargetModel(current: 'max', targetEfforts: ['low', 'high']),
        'high');
    expect(effortForTargetModel(current: 'auto', targetEfforts: efforts),
        'auto');
    expect(effortForTargetModel(current: 'high', targetEfforts: const []),
        'auto');
  });

  test('回读判定：官方未配不遮住同名已配自建，清单没钥匙判没有', () {
    final c = ModelConfig(
        providerId: 'deepseek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-flash',
        apiKey: 'sk-test');
    // 截图形态：官方渠道在清单里但没钥匙
    expect(
        engineHasLocalKey([
          {'id': 'deepseek-official', 'name': 'DeepSeek', 'category': 'official', 'baseURL': '', 'keyConfigured': false},
        ], c),
        isFalse);
    expect(engineHasLocalKey(const [], c), isFalse);
    // 官方已配
    expect(
        engineHasLocalKey([
          {'id': 'deepseek-official', 'name': 'DeepSeek', 'category': 'official', 'baseURL': '', 'keyConfigured': true},
        ], c),
        isTrue);
    // 同步走自建渠道：官方未配 + 同名同地址自建已配，判有
    expect(
        engineHasLocalKey([
          {'id': 'deepseek-official', 'name': 'DeepSeek', 'category': 'official', 'baseURL': '', 'keyConfigured': false},
          {'id': 'custom-abc123', 'name': 'DeepSeek', 'category': 'custom', 'baseURL': 'https://api.deepseek.com/', 'keyConfigured': true},
        ], c),
        isTrue);
    // 存下的 channelId 对上且已配
    c.channelId = 'custom-xyz';
    expect(
        engineHasLocalKey([
          {'id': 'custom-xyz', 'name': '改过名', 'category': 'custom', 'baseURL': 'https://other.example.com', 'keyConfigured': true},
        ], c),
        isTrue);
    // 别人家的钥匙不算这家的
    expect(
        engineHasLocalKey([
          {'id': 'custom-other', 'name': 'OpenAI', 'category': 'custom', 'baseURL': 'https://api.openai.com/v1', 'keyConfigured': true},
        ], ModelConfig(providerId: 'deepseek', baseUrl: 'https://api.deepseek.com', model: 'deepseek-flash', apiKey: 'sk-test')),
        isFalse);
  });
}
