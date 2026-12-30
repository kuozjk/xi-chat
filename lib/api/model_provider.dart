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
  ModelProviderPreset(
      id: 'deepseek',
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      defaultModel: 'deepseek-chat'),
  ModelProviderPreset(
      id: 'openai',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-4o-mini'),
  ModelProviderPreset(
      id: 'qwen',
      name: '通义千问',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      defaultModel: 'qwen-plus'),
  ModelProviderPreset(
      id: 'kimi',
      name: 'Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      defaultModel: 'moonshot-v1-8k'),
  ModelProviderPreset(
      id: 'glm',
      name: '智谱 GLM',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      defaultModel: 'glm-4-flash'),
  ModelProviderPreset(
      id: 'anthropic',
      name: 'Anthropic Claude',
      baseUrl: 'https://api.anthropic.com',
      defaultModel: 'claude-sonnet-4-5',
      apiStyle: 'anthropic'),
  ModelProviderPreset(
      id: 'custom',
      name: '自定义（OpenAI 兼容）',
      baseUrl: '',
      defaultModel: ''),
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

  Map<String, dynamic> toJson({bool includeKey = false}) => {
        'providerId': providerId,
        'baseUrl': baseUrl,
        'model': model,
        if (includeKey) 'apiKey': apiKey,
      };
}
