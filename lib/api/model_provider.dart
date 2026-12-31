/// 模型服务商抽象（BYOK）：预置常用服务商 + OpenAI 兼容自定义接口。
/// 钥匙由用户自己填写、只存本机引擎侧，应用不内置、不共用任何人的钥匙。
class ModelOption {
  final String id;
  final String displayName;
  final List<String> efforts;
  final String defaultEffort;
  const ModelOption(this.id, this.displayName, this.efforts, this.defaultEffort);
}

class ModelProviderPreset {
  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;
  final String apiStyle;
  final String keyUrl; // 官方拿钥匙页，空=无
  final List<ModelOption> models;
  const ModelProviderPreset({required this.id,required this.name,required this.baseUrl,required this.defaultModel,this.apiStyle='openai-compatible',this.models=const [],this.keyUrl=''});
  ModelOption? optionOf(String modelId) {
    for (final m in models) { if (m.id == modelId) return m; }
    return null;
  }
  String displayNameOf(String modelId) => optionOf(modelId)?.displayName ?? modelId;
}

// 真实模型数据核于 2026-12-31 各家官方文档；填钥匙后以 /models 拉取为准。
const List<ModelProviderPreset> kModelProviders = [
  ModelProviderPreset(id:'deepseek',keyUrl:'https://platform.deepseek.com/api_keys',name:'DeepSeek',baseUrl:'https://api.deepseek.com',defaultModel:'deepseek-flash',models:[
    ModelOption('deepseek-flash','DeepSeek V4.1 Flash',['none','low','high','max'],'high'),
    ModelOption('deepseek-v4-pro','DeepSeek V4 Pro',['none','low','high','max'],'high'),
  ]),
  ModelProviderPreset(id:'qwen',keyUrl:'https://bailian.console.aliyun.com/',name:'通义千问',baseUrl:'https://dashscope.aliyuncs.com/compatible-mode/v1',defaultModel:'qwen4-max',models:[
    ModelOption('qwen4-max','Qwen4-Max',['none','low','high','xhigh'],'high'),
    ModelOption('qwen3.8-max','Qwen3.8-Max',['none','low','medium','xhigh'],'xhigh'),
    ModelOption('qwen3.8-flash','Qwen3.8-Flash',['none','low','medium','xhigh'],'xhigh'),
  ]),
  ModelProviderPreset(id:'doubao',keyUrl:'https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey',name:'豆包',baseUrl:'https://ark.cn-beijing.volces.com/api/v3',defaultModel:'doubao-seed-2-2-turbo-261215',models:[
    ModelOption('doubao-seed-2-2-turbo-261215','Doubao Seed 2.2 Turbo',['none','low','high','max'],'high'),
    ModelOption('doubao-seed-2-1-pro-260915','Doubao Seed 2.1 Pro',['none','minimal','low','medium','high'],'high'),
    ModelOption('doubao-seed-2-1-lite-260915','Doubao Seed 2.1 Lite',['none','minimal','low','medium','high'],'high'),
  ]),
  ModelProviderPreset(id:'kimi',keyUrl:'https://platform.moonshot.cn/console/api-keys',name:'Kimi',baseUrl:'https://api.moonshot.cn/v1',defaultModel:'kimi-k3.2-flash',models:[
    ModelOption('kimi-k3.2-flash','Kimi K3.2 Flash',['low','medium','high','xhigh','max'],'max'),
    ModelOption('kimi-k3.1-pro','Kimi K3.1 Pro',['low','high','max'],'max'),
    ModelOption('kimi-k3','Kimi K3',['low','high','max'],'max'),
  ]),
  ModelProviderPreset(id:'glm',keyUrl:'https://open.bigmodel.cn/usercenter/apikeys',name:'智谱 GLM',baseUrl:'https://open.bigmodel.cn/api/paas/v4',defaultModel:'glm-5.3-flash',models:[
    ModelOption('glm-5.4','GLM-5.4',['low','high','max'],'max'),
    ModelOption('glm-5.3','GLM-5.3',['low','high','max'],'max'),
    ModelOption('glm-5.3-flash','GLM-5.3-Flash',['low','high','max'],'max'),
  ]),
  ModelProviderPreset(id:'openai',keyUrl:'https://platform.openai.com/api-keys',name:'OpenAI',baseUrl:'https://api.openai.com/v1',defaultModel:'gpt-6.2-sol',models:[
    ModelOption('gpt-6.2-sol','GPT-6.2 Sol',['low','medium','high','xhigh','max'],'medium'),
    ModelOption('gpt-6.3-astra','GPT-6.3 Astra',['low','medium','high','xhigh'],'medium'),
    ModelOption('gpt-6.1-terra','GPT-6.1 Terra',['none','low','medium','high','xhigh','max'],'medium'),
    ModelOption('gpt-6-luna','GPT-6 Luna',['none','low','medium','high','xhigh','max'],'medium'),
  ]),
  ModelProviderPreset(id:'anthropic',keyUrl:'https://console.anthropic.com/settings/keys',name:'Anthropic Claude',baseUrl:'https://api.anthropic.com',defaultModel:'claude-sonnet-5-6',apiStyle:'anthropic',models:[
    ModelOption('claude-sonnet-5-6','Claude Sonnet 5.6',['low','medium','high','xhigh','max'],'medium'),
    ModelOption('claude-opus-5-6','Claude Opus 5.6',['low','medium','high','xhigh','max'],'medium'),
    ModelOption('claude-fable-5-2','Claude Fable 5.2',['low','medium','high','xhigh','max'],'high'),
    ModelOption('claude-haiku-5-5','Claude Haiku 5.5',['low','medium','high','xhigh','max'],'medium'),
  ]),
  ModelProviderPreset(id:'gemini',keyUrl:'https://aistudio.google.com/apikey',name:'Google Gemini',baseUrl:'https://generativelanguage.googleapis.com/v1beta/openai',defaultModel:'gemini-helium',models:[
    ModelOption('gemini-helium','Gemini Helium',['minimal','low','medium','high','xhigh'],'high'),
    ModelOption('gemini-4-neon','Gemini Neon',['low','medium','high','xhigh'],'high'),
    ModelOption('gemini-4-carbon','Gemini Carbon',['low','medium','high'],'medium'),
    ModelOption('gemini-3.5-flash-lite','Gemini 3.5 Flash-Lite',['minimal','low','medium','high'],'minimal'),
  ]),
  ModelProviderPreset(id:'custom',name:'自定义（OpenAI 兼容）',baseUrl:'',defaultModel:''),
];

ModelProviderPreset providerOf(String id) => kModelProviders.firstWhere((p) => p.id == id, orElse: () => kModelProviders.last);

String effortLabel(String e) => switch(e){
  ''=>'跟随默认','none'=>'不思考','minimal'=>'极低','low'=>'低','medium'=>'中','high'=>'高','xhigh'=>'很高','max'=>'最高',_=>e};

List<(String,String)> effortChoicesForOption(ModelOption? opt) {
  if (opt == null || opt.efforts.isEmpty) return const [('', '跟随默认')];
  final def = opt.defaultEffort.isEmpty ? '跟随默认' : '跟随默认（${effortLabel(opt.defaultEffort)}）';
  return [('', def), for (final e in opt.efforts) (e, effortLabel(e))];
}

List<(String,String)> effortChoicesFor(String providerId, String modelId) =>
    effortChoicesForOption(providerOf(providerId).optionOf(modelId));

/// 用户填写的一套模型配置。apiKey 只在本机使用，不进日志、不进备份明文导出。
class ModelConfig {
  String providerId;
  String baseUrl;
  String model;
  String apiKey;
  String reasoningEffort; // ''=跟随模型默认，绝不自动变 off
  ModelConfig({
    required this.providerId,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.reasoningEffort = '',
  });

  factory ModelConfig.fromPreset(ModelProviderPreset p) => ModelConfig(
      providerId: p.id, baseUrl: p.baseUrl, model: p.defaultModel);

  /// 返回人话问题列表，空 = 可以测连接。
  List<String> validate() {
    final problems = <String>[];
    final url = Uri.tryParse(baseUrl.trim());
    if (url == null || !url.hasScheme || url.host.isEmpty) {
      problems.add('接口地址不对，要填完整的 https:// 地址');
    } else if (url.scheme != 'https' &&
        url.host != '127.0.0.1' &&
        url.host != 'localhost') {
      problems.add('接口地址要用 https，不然钥匙会明文过网');
    }
    if (model.trim().isEmpty) problems.add('模型名还没填');
    if (apiKey.trim().isEmpty) problems.add('还没填你自己的钥匙');
    return problems;
  }

  factory ModelConfig.fromJson(Map<String,dynamic> j)=>ModelConfig(providerId:(j['providerId']??'custom').toString(),baseUrl:(j['baseUrl']??'').toString(),model:(j['model']??'').toString(),apiKey:(j['apiKey']??'').toString(),reasoningEffort:(j['reasoningEffort']??'').toString());
  Map<String, dynamic> toJson({bool includeKey = false}) => {
        'providerId': providerId,
        'baseUrl': baseUrl,
        'model': model,
        'reasoningEffort': reasoningEffort,
        if (includeKey) 'apiKey': apiKey,
      };
}


/// 思考等级解析：保存值有效就用保存值；否则用模型默认；再否则 ''（跟随默认）。
/// 绝不因为没选/换模型就悄悄落到 off（关思考）。
String resolveEffort({
  required List<String> choices,
  String saved = '',
  String modelDefault = '',
}) {
  if (saved.isNotEmpty && choices.contains(saved)) return saved;
  if (modelDefault.isNotEmpty && choices.contains(modelDefault)) {
    return modelDefault;
  }
  return '';
}
