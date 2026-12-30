/// 模型服务商抽象（BYOK）：预置常用服务商 + OpenAI 兼容自定义接口。
/// 钥匙由用户自己填写、只存本机引擎侧，应用不内置、不共用任何人的钥匙。
class ModelProviderPreset {
  final String id;
  final String name;
  final String baseUrl;
  final String defaultModel;
  final String apiStyle; // openai-compatible / anthropic / custom
  const ModelProviderPreset({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.defaultModel,
    this.apiStyle = 'openai-compatible',
  });
}

const List<ModelProviderPreset> kModelProviders = [
  ModelProviderPreset(id:'deepseek',name:'DeepSeek',baseUrl:'https://api.deepseek.com',defaultModel:'deepseek-flash'),
  ModelProviderPreset(id:'qwen',name:'通义千问',baseUrl:'https://dashscope.aliyuncs.com/compatible-mode/v1',defaultModel:'qwen3.8-max'),
  ModelProviderPreset(id:'doubao',name:'豆包',baseUrl:'https://ark.cn-beijing.volces.com/api/v3',defaultModel:'doubao-seed-2-1-turbo-260628'),
  ModelProviderPreset(id:'kimi',name:'Kimi',baseUrl:'https://api.moonshot.cn/v1',defaultModel:'kimi-k3'),
  ModelProviderPreset(id:'glm',name:'智谱 GLM',baseUrl:'https://open.bigmodel.cn/api/paas/v4',defaultModel:'glm-4.7-flash'),
  ModelProviderPreset(id:'openai',name:'OpenAI',baseUrl:'https://api.openai.com/v1',defaultModel:'gpt-6.2-sol'),
  ModelProviderPreset(id:'anthropic',name:'Anthropic Claude',baseUrl:'https://api.anthropic.com',defaultModel:'claude-sonnet-5-6',apiStyle:'anthropic'),
  ModelProviderPreset(id:'gemini',name:'Google Gemini',baseUrl:'https://generativelanguage.googleapis.com/v1beta/openai/',defaultModel:'gemini-3.8-flash'),
  ModelProviderPreset(id:'custom',name:'自定义（OpenAI 兼容）',baseUrl:'',defaultModel:''),
];

ModelProviderPreset providerOf(String id) => kModelProviders.firstWhere(
    (p) => p.id == id,
    orElse: () => kModelProviders.last);

/// 用户填写的一套模型配置。apiKey 只在本机使用，不进日志、不进备份明文导出。
class ModelConfig {
  String providerId;
  String baseUrl;
  String model;
  String apiKey;
  ModelConfig({
    required this.providerId,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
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

  factory ModelConfig.fromJson(Map<String,dynamic> j)=>ModelConfig(providerId:(j['providerId']??'custom').toString(),baseUrl:(j['baseUrl']??'').toString(),model:(j['model']??'').toString(),apiKey:(j['apiKey']??'').toString());
  Map<String, dynamic> toJson({bool includeKey = false}) => {
        'providerId': providerId,
        'baseUrl': baseUrl,
        'model': model,
        if (includeKey) 'apiKey': apiKey,
      };
}
