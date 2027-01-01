/// 模型服务商抽象（BYOK）：预置常用服务商 + OpenAI 兼容自定义接口。
/// 钥匙由用户自己填写、只存本机引擎侧，应用不内置、不共用任何人的钥匙。
class ModelOption {
  final String id;
  final String displayName;
  final List<String> efforts;
  final String defaultEffort;
  const ModelOption(
      this.id, this.displayName, this.efforts, this.defaultEffort);
}

/// 服务商预置的唯一来源：上方「选模型」表单、高级渠道的常用服务/本地
/// 预置、添加渠道弹窗的快捷填地址，全部读这里，不再各写一份清单。
class ModelProviderPreset {
  final String id;
  final String name;
  final String shortName; // 渠道网格等窄处用的短名，空=用 name
  final String baseUrl;
  final String defaultModel;
  final String apiStyle;
  final String keyUrl; // 官方拿钥匙页，空=无
  final List<ModelOption> models;
  final String category; // 引擎渠道分类：custom / local
  final String channelApi; // 同步成引擎渠道时的接口类型
  final String channelBaseUrl; // 引擎渠道地址与表单地址不同时填，空=用 baseUrl
  const ModelProviderPreset(
      {required this.id,
      required this.name,
      required this.baseUrl,
      required this.defaultModel,
      this.apiStyle = 'openai-compatible',
      this.models = const [],
      this.keyUrl = '',
      this.shortName = '',
      this.category = 'custom',
      this.channelApi = 'openai-completions',
      this.channelBaseUrl = ''});
  String get label => shortName.isEmpty ? name : shortName;
  String get engineBaseUrl => channelBaseUrl.isEmpty ? baseUrl : channelBaseUrl;
  ModelOption? optionOf(String modelId) {
    for (final m in models) {
      if (m.id == modelId) return m;
    }
    return null;
  }

  String displayNameOf(String modelId) =>
      optionOf(modelId)?.displayName ?? friendlyModelName(modelId);
}

// 真实模型数据核于 2026-12-31 各家官方文档；填钥匙后以 /models 拉取为准。
const List<ModelProviderPreset> kModelProviders = [
  ModelProviderPreset(
      id: 'deepseek',
      keyUrl: 'https://platform.deepseek.com/api_keys',
      name: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com',
      defaultModel: 'deepseek-flash',
      models: [
        ModelOption('deepseek-flash', 'DeepSeek V4.1 Flash',
            ['none', 'low', 'high', 'max'], 'high'),
        ModelOption('deepseek-v4-pro', 'DeepSeek V4 Pro',
            ['none', 'low', 'high', 'max'], 'high'),
      ]),
  ModelProviderPreset(
      id: 'qwen',
      keyUrl: 'https://bailian.console.aliyun.com/',
      name: '通义千问',
      shortName: '阿里云百炼',
      baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
      defaultModel: 'qwen4-max',
      models: [
        ModelOption(
            'qwen4-max', 'Qwen4-Max', ['none', 'low', 'high', 'xhigh'], 'high'),
        ModelOption('qwen3.8-max', 'Qwen3.8-Max',
            ['none', 'low', 'medium', 'xhigh'], 'xhigh'),
        ModelOption('qwen3.8-flash', 'Qwen3.8-Flash',
            ['none', 'low', 'medium', 'xhigh'], 'xhigh'),
      ]),
  ModelProviderPreset(
      id: 'doubao',
      keyUrl: 'https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey',
      name: '豆包',
      baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
      defaultModel: 'doubao-seed-2-2-turbo-261215',
      models: [
        ModelOption('doubao-seed-2-2-turbo-261215', 'Doubao Seed 2.2 Turbo',
            ['none', 'low', 'high', 'max'], 'high'),
        ModelOption('doubao-seed-2-1-pro-260915', 'Doubao Seed 2.1 Pro',
            ['none', 'minimal', 'low', 'medium', 'high'], 'high'),
        ModelOption('doubao-seed-2-1-lite-260915', 'Doubao Seed 2.1 Lite',
            ['none', 'minimal', 'low', 'medium', 'high'], 'high'),
      ]),
  ModelProviderPreset(
      id: 'kimi',
      keyUrl: 'https://platform.moonshot.cn/console/api-keys',
      name: 'Kimi',
      baseUrl: 'https://api.moonshot.cn/v1',
      defaultModel: 'kimi-k3.2-flash',
      models: [
        ModelOption('kimi-k3.2-flash', 'Kimi K3.2 Flash',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'max'),
        ModelOption(
            'kimi-k3.1-pro', 'Kimi K3.1 Pro', ['low', 'high', 'max'], 'max'),
        ModelOption('kimi-k3', 'Kimi K3', ['low', 'high', 'max'], 'max'),
      ]),
  ModelProviderPreset(
      id: 'glm',
      keyUrl: 'https://open.bigmodel.cn/usercenter/apikeys',
      name: '智谱 GLM',
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      defaultModel: 'glm-5.3-flash',
      models: [
        ModelOption('glm-5.4', 'GLM-5.4', ['low', 'high', 'max'], 'max'),
        ModelOption('glm-5.3', 'GLM-5.3', ['low', 'high', 'max'], 'max'),
        ModelOption(
            'glm-5.3-flash', 'GLM-5.3-Flash', ['low', 'high', 'max'], 'max'),
      ]),
  ModelProviderPreset(
      id: 'openai',
      keyUrl: 'https://platform.openai.com/api-keys',
      name: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      defaultModel: 'gpt-6.2-sol',
      models: [
        ModelOption('gpt-6.2-sol', 'GPT-6.2 Sol',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
        ModelOption('gpt-6.3-astra', 'GPT-6.3 Astra',
            ['low', 'medium', 'high', 'xhigh'], 'medium'),
        ModelOption('gpt-6.1-terra', 'GPT-6.1 Terra',
            ['none', 'low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
        ModelOption('gpt-6-luna', 'GPT-6 Luna',
            ['none', 'low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
      ]),
  ModelProviderPreset(
      id: 'anthropic',
      keyUrl: 'https://console.anthropic.com/settings/keys',
      name: 'Anthropic Claude',
      baseUrl: 'https://api.anthropic.com',
      defaultModel: 'claude-sonnet-5-6',
      apiStyle: 'anthropic',
      shortName: 'Anthropic',
      channelApi: 'anthropic-messages',
      models: [
        ModelOption('claude-sonnet-5-6', 'Claude Sonnet 5.6',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
        ModelOption('claude-opus-5-6', 'Claude Opus 5.6',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
        ModelOption('claude-fable-5-2', 'Claude Fable 5.2',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'high'),
        ModelOption('claude-haiku-5-5', 'Claude Haiku 5.5',
            ['low', 'medium', 'high', 'xhigh', 'max'], 'medium'),
      ]),
  ModelProviderPreset(
      id: 'gemini',
      keyUrl: 'https://aistudio.google.com/apikey',
      name: 'Google Gemini',
      shortName: 'Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      channelBaseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      channelApi: 'google-generative-ai',
      defaultModel: 'gemini-helium',
      models: [
        ModelOption('gemini-helium', 'Gemini Helium',
            ['minimal', 'low', 'medium', 'high', 'xhigh'], 'high'),
        ModelOption('gemini-4-neon', 'Gemini Neon',
            ['low', 'medium', 'high', 'xhigh'], 'high'),
        ModelOption('gemini-4-carbon', 'Gemini Carbon',
            ['low', 'medium', 'high'], 'medium'),
        ModelOption('gemini-3.5-flash-lite', 'Gemini 3.5 Flash-Lite',
            ['minimal', 'low', 'medium', 'high'], 'minimal'),
      ]),
  ModelProviderPreset(
      id: 'custom', name: '自定义（OpenAI 兼容）', baseUrl: '', defaultModel: ''),
];

/// 只在高级渠道里出现的服务（上方表单不摆，避免胶囊太长）：
/// 没有核过的预置模型，填钥匙后拉 /models 或手填模型名。
const List<ModelProviderPreset> kChannelOnlyProviders = [
  ModelProviderPreset(
      id: 'openrouter',
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      defaultModel: ''),
  ModelProviderPreset(
      id: 'siliconflow',
      name: '硅基流动',
      baseUrl: 'https://api.siliconflow.cn/v1',
      defaultModel: ''),
  ModelProviderPreset(
      id: 'xai',
      name: 'xAI Grok',
      baseUrl: 'https://api.x.ai/v1',
      defaultModel: ''),
  ModelProviderPreset(
      id: 'groq',
      name: 'Groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      defaultModel: ''),
  ModelProviderPreset(
      id: 'mistral',
      name: 'Mistral',
      baseUrl: 'https://api.mistral.ai/v1',
      defaultModel: ''),
  ModelProviderPreset(
      id: 'together',
      name: 'Together',
      baseUrl: 'https://api.together.xyz/v1',
      defaultModel: ''),
];

/// 本地模型服务预置（高级渠道「本地」网格与添加弹窗共用这一份）。
const List<ModelProviderPreset> kLocalChannelPresets = [
  ModelProviderPreset(
      id: 'ollama',
      name: 'Ollama',
      baseUrl: 'http://127.0.0.1:11434/v1',
      defaultModel: '',
      category: 'local'),
  ModelProviderPreset(
      id: 'lmstudio',
      name: 'LM Studio',
      baseUrl: 'http://127.0.0.1:1234/v1',
      defaultModel: '',
      category: 'local'),
  ModelProviderPreset(
      id: 'vllm',
      name: 'vLLM',
      baseUrl: 'http://127.0.0.1:8000/v1',
      defaultModel: '',
      category: 'local'),
];

/// 高级渠道「常用服务」只放上方表单没有的服务，避免和上方选模型重复。
const List<ModelProviderPreset> kCommonChannelPresets = kChannelOnlyProviders;

/// 全部已知服务商（表单 + 渠道专用 + 本地），查真实名/档位时用。
List<ModelProviderPreset> get kAllProviderPresets =>
    [...kModelProviders, ...kChannelOnlyProviders, ...kLocalChannelPresets];

bool isMainFormProvider(String id) =>
    kModelProviders.any((p) => p.id == id && p.id != 'custom');

ModelProviderPreset providerOf(String id) => kAllProviderPresets
    .firstWhere((p) => p.id == id, orElse: () => kModelProviders.last);

String effortLabel(String e) => switch (e) {
      '' => '跟随默认',
      'auto' => '跟随默认',
      'none' => '不思考',
      'off' => '不思考',
      'minimal' => '极低',
      'low' => '低',
      'medium' => '中',
      'high' => '高',
      'xhigh' => '很高',
      'ultra' => '极高',
      'extreme' => '极高',
      'max' => '最高',
      'adaptive' => '自动适应',
      _ => e
    };

/// 不思考在不同来源有两种写法（预置 none / 引擎 off），比较时认成一档。
String normalizeEffortId(String e) => e.trim() == 'none' ? 'off' : e.trim();

bool effortSupported(List<String> efforts, String e) {
  if (e == 'auto' || e.isEmpty) return true;
  return efforts.any((x) => normalizeEffortId(x) == normalizeEffortId(e));
}

/// 顶部汇总卡显示哪一档：存过的优先；没存过（旧数据空字符串）
/// 默认高（模型支持才算），不支持就用模型自己的默认，再没有就跟随默认。
/// 明确选过跟随默认存的是 auto，不会被默认高盖掉。
String resolveSummaryEffort({
  required String stored,
  required List<String> efforts,
  String modelDefault = '',
}) {
  final st = stored.trim();
  if (st == 'auto') return 'auto';
  if (st.isNotEmpty && effortSupported(efforts, st)) {
    // 显示用模型自己那档的写法（none/off 不混）
    for (final e in efforts) {
      if (normalizeEffortId(e) == normalizeEffortId(st)) return e;
    }
    return st;
  }
  if (effortSupported(efforts, 'high') && efforts.isNotEmpty) return 'high';
  if (modelDefault.isNotEmpty && effortSupported(efforts, modelDefault)) {
    return modelDefault;
  }
  return 'auto';
}

/// 换到另一个模型时带哪一档：当前档它有就带过去，没有就默认高，
/// 再没有就跟随默认；明确的跟随默认（auto）原样保留。
String effortForTargetModel({
  required String current,
  required List<String> targetEfforts,
  String targetDefault = '',
}) {
  if (current == 'auto') return 'auto';
  if (current.isNotEmpty && effortSupported(targetEfforts, current)) {
    for (final e in targetEfforts) {
      if (normalizeEffortId(e) == normalizeEffortId(current)) return e;
    }
    return current;
  }
  return resolveSummaryEffort(
      stored: '', efforts: targetEfforts, modelDefault: targetDefault);
}

List<(String, String)> effortChoicesForOption(ModelOption? opt) {
  if (opt == null || opt.efforts.isEmpty) return const [('', '跟随默认')];
  final def = opt.defaultEffort.isEmpty
      ? '跟随默认'
      : '跟随默认（${effortLabel(opt.defaultEffort)}）';
  return [('', def), for (final e in opt.efforts) (e, effortLabel(e))];
}

List<(String, String)> effortChoicesFor(String providerId, String modelId) =>
    effortChoicesForOption(providerOf(providerId).optionOf(modelId));

/// 用户填写的一套模型配置。apiKey 只在本机使用，不进日志、不进备份明文导出。
class ModelConfig {
  String providerId;
  String baseUrl;
  String model;
  String apiKey;
  String reasoningEffort; // ''=跟随模型默认，绝不自动变 off
  String channelId; // 已同步到的引擎渠道 id，反复保存复用它、不堆新渠道
  String modelDisplayName; // 拉到的真实显示名，空=按预置查
  List<String> efforts; // 拉到的真实思考档位，空=按预置查，未知不套通用档位
  String defaultEffort;
  ModelConfig({
    required this.providerId,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
    this.reasoningEffort = '',
    this.channelId = '',
    this.modelDisplayName = '',
    this.efforts = const [],
    this.defaultEffort = '',
  });

  factory ModelConfig.fromPreset(ModelProviderPreset p) =>
      ModelConfig(providerId: p.id, baseUrl: p.baseUrl, model: p.defaultModel);

  /// 返回人话问题列表，空 = 可以测连接。
  List<String> validate() {
    final problems = <String>[];
    final url = Uri.tryParse(baseUrl.trim());
    if (url == null || !url.hasScheme || url.host.isEmpty) {
      problems.add('服务地址不对，要填完整的 https:// 地址');
    } else if (url.scheme != 'https' &&
        url.host != '127.0.0.1' &&
        url.host != 'localhost') {
      problems.add('服务地址要用 https，不然钥匙会明文过网');
    }
    if (model.trim().isEmpty) problems.add('模型名还没填');
    if (apiKey.trim().isEmpty) problems.add('还没填你自己的钥匙');
    return problems;
  }

  factory ModelConfig.fromJson(Map<String, dynamic> j) => ModelConfig(
      providerId: (j['providerId'] ?? 'custom').toString(),
      baseUrl: (j['baseUrl'] ?? '').toString(),
      model: (j['model'] ?? '').toString(),
      apiKey: (j['apiKey'] ?? '').toString(),
      reasoningEffort: (j['reasoningEffort'] ?? '').toString(),
      channelId: (j['channelId'] ?? '').toString(),
      modelDisplayName: (j['modelDisplayName'] ?? '').toString(),
      efforts: [
        for (final e in (j['efforts'] as List? ?? const [])) e.toString()
      ],
      defaultEffort: (j['defaultEffort'] ?? '').toString());
  Map<String, dynamic> toJson({bool includeKey = false}) => {
        'providerId': providerId,
        'baseUrl': baseUrl,
        'model': model,
        'reasoningEffort': reasoningEffort,
        'channelId': channelId,
        'modelDisplayName': modelDisplayName,
        'efforts': efforts,
        'defaultEffort': defaultEffort,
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

/// 引擎渠道接口类型的人话名（副标题不用甩原始 id）。
String channelApiLabel(String api) => switch (api) {
      'openai-completions' => 'OpenAI 兼容',
      'openai-responses' => 'OpenAI Responses 兼容',
      'anthropic-messages' => 'Anthropic 兼容',
      'google-generative-ai' => 'Gemini（Google）',
      'deepseek' => 'DeepSeek 官方',
      '' => '',
      _ => '其他类型',
    };

/// 一家服务配没配好的三态（加待同步）：引擎渠道清单还没确认到时
/// 是 [unknown]，界面必须明说「没确认到」，不许落成「未配置」——
/// 引擎里可能早有钥匙，只是这会儿查不了。
enum ModelConfigState { configured, pendingSync, unconfigured, unknown }

ModelConfigState resolveModelConfigState({
  required bool configured,
  required bool pendingSync,
  required bool summaryKnown,
}) {
  if (configured) return ModelConfigState.configured;
  if (pendingSync) return ModelConfigState.pendingSync;
  return summaryKnown
      ? ModelConfigState.unconfigured
      : ModelConfigState.unknown;
}

/// 状态胶囊文案：未知就是没确认到，不冒充未配置。
String modelConfigStateLabel(ModelConfigState s) => switch (s) {
      ModelConfigState.configured => '已配置',
      ModelConfigState.pendingSync => '待同步',
      ModelConfigState.unconfigured => '未配置',
      ModelConfigState.unknown => '没确认到',
    };

/// 引擎自动生成的渠道编号（custom-xxxxxx / local-xxxxxx），
/// 是内部 id，绝不直接显示给用户。
bool isInternalChannelId(String id) =>
    RegExp(r'^(custom|local|sub)-[a-z0-9]{4,}$').hasMatch(id.trim());

/// 渠道显示名：用户起的名字优先；名字就是内部 id 或没名字时，
/// 按分类说人话（自定义服务 / 本地模型），不甩编号。
String channelDisplayName(
    {String name = '', String id = '', String category = ''}) {
  final n = name.trim();
  if (n.isNotEmpty && !isInternalChannelId(n)) {
    // 名字和已知服务 id 一样时换真实名（如 openai -> OpenAI）
    if (n == id.trim()) return providerDisplayName(id);
    return n;
  }
  if (category == 'local' || id.trim().startsWith('local-')) return '本地模型';
  return providerDisplayName(id);
}

/// 引擎 provider id 的真实名：内置渠道映射回预置，其余查预置表。
/// 查不到的一律说人话，不把内部 id（如 custom-qr7jjr）甩给用户。
String providerDisplayName(String id) {
  final v = id.trim();
  if (v == 'deepseek-official') return 'DeepSeek';
  if (v == 'deepseek-account') return 'DeepSeek 账号';
  for (final p in kAllProviderPresets) {
    if (p.id == v) return p.label;
  }
  if (v.startsWith('local-')) return '本地模型';
  if (v.isEmpty) return '';
  return '自定义服务';
}

/// 原始模型 id 美化成人看的名字：连字符/下划线转空格、首字母大写、
/// 已知品牌保留官方大小写（如 DeepSeek-V4.1-Flash → DeepSeek V4.1
/// Flash）。通用规则，不写死某一家；已经是带空格的真实名原样返回。
String friendlyModelName(String modelId) {
  var v = modelId.trim();
  if (v.isEmpty) return '';
  if (v.contains('/')) v = v.split('/').last.trim();
  if (v.contains(' ') && !v.contains('-') && !v.contains('_')) return v;
  final tokens = v.split(RegExp(r'[-_\s]+')).where((t) => t.isNotEmpty);
  return tokens.map(_friendlyToken).join(' ');
}

String _friendlyToken(String token) {
  // 已知品牌/服务 id 保留官方写法（deepseek→DeepSeek、openai→OpenAI）
  for (final p in kAllProviderPresets) {
    if (p.id.toLowerCase() == token.toLowerCase()) {
      for (final cand in [p.shortName, p.name]) {
        if (cand.isNotEmpty &&
            RegExp(r'^[\x00-\x7F]+$').hasMatch(cand) &&
            !cand.contains(' ')) {
          return cand;
        }
      }
      break;
    }
  }
  if (RegExp(r'^[vV]\d').hasMatch(token)) {
    return 'V${token.substring(1)}';
  }
  if (token == token.toLowerCase() &&
      RegExp(r'^[a-z]').hasMatch(token)) {
    return token[0].toUpperCase() + token.substring(1);
  }
  return token;
}

/// 模型真实名：先按 provider 查预置，再全表按模型 id 查（含大小写/
/// 连字符写法不同但归一后与预置 id 或真实名相同的，如引擎默认的
/// DeepSeek-V4.1-Flash 对预置真实名），都没有才用美化后的 id，
/// 绝不把原始 id 原样甩给用户。
String modelDisplayName(String modelId, {String providerId = ''}) {
  final pid = providerId == 'deepseek-official' ? 'deepseek' : providerId;
  String norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[-_\s]+'), '');
  ModelOption? lookup(ModelProviderPreset p) {
    final exact = p.optionOf(modelId);
    if (exact != null) return exact;
    final n = norm(modelId);
    for (final m in p.models) {
      if (norm(m.id) == n || norm(m.displayName) == n) return m;
    }
    return null;
  }

  if (pid.isNotEmpty) {
    final hit = lookup(providerOf(pid));
    if (hit != null) return hit.displayName;
  }
  for (final p in kAllProviderPresets) {
    final hit = lookup(p);
    if (hit != null) return hit.displayName;
  }
  return friendlyModelName(modelId);
}

/// 引擎返回的思考档位 → 选项：''（跟随默认）排第一，其余只认引擎给的，
/// 绝不无条件补「不想思考」；引擎真给了 off/none 才出现。
List<(String, String)> engineEffortChoices(List<String> engineEffortIds,
    {String defaultEffort = ''}) {
  final seen = <String>{};
  final ids = <String>[];
  for (final e in engineEffortIds) {
    final id = e.trim();
    if (id.isEmpty || !seen.add(id)) continue;
    ids.add(id);
  }
  if (ids.isEmpty) return const [];
  final def =
      defaultEffort.isEmpty ? '跟随默认' : '跟随默认（${effortLabel(defaultEffort)}）';
  return [('', def), for (final e in ids) (e, effortLabel(e))];
}

/// 测试连接拉到真实列表后怎么处理当前选择：不静默换模型。
/// 当前模型不在列表里就原样保留并明确提示；档位失效改跟随默认也明说。
({String model, String effort, String message}) applyFetchedModels({
  required String currentModel,
  required String currentEffort,
  required List<ModelOption> fetched,
}) {
  final cur = currentModel.trim();
  ModelOption? hit;
  for (final m in fetched) {
    if (m.id == cur) hit = m;
  }
  if (hit == null) {
    return (
      model: cur,
      effort: currentEffort,
      message:
          '连上了，拉到 ${fetched.length} 个真实模型，但你选的「${modelDisplayName(cur)}」不在这把钥匙的列表里，没替你换——点上面选一个，或核对模型名再保存',
    );
  }
  var effort = currentEffort;
  var note = '';
  if (effort.isNotEmpty && !hit.efforts.contains(effort)) {
    effort = '';
    note = '，原来的思考档位这个模型没有，已改跟随默认';
  }
  return (
    model: cur,
    effort: effort,
    message: '连接成功，「${hit.displayName}」可用$note，保存就行',
  );
}

String normalizeBaseUrl(String url) =>
    url.trim().replaceAll(RegExp(r'/+$'), '').toLowerCase();

/// 两条地址是不是同一家：含 Gemini 表单地址与渠道地址的等价写法。
bool sameBaseUrl(String a, String b) {
  String canon(String u) =>
      normalizeBaseUrl(u).replaceAll('/v1beta/openai', '/v1beta');
  return canon(a) == canon(b) && canon(a).isNotEmpty;
}

/// 反复保存时找可复用的已有渠道：先认存下的 channelId，
/// 再认「同名 + 同地址」的旧渠道（修复前堆出来的那种），不新建。
Map<String, dynamic>? findReusableChannel(
    List<Map<String, dynamic>> channels, ModelConfig c) {
  if (c.channelId.isNotEmpty) {
    for (final ch in channels) {
      if ((ch['id'] ?? '').toString() == c.channelId) return ch;
    }
  }
  final preset = providerOf(c.providerId);
  for (final ch in channels) {
    if ((ch['category'] ?? 'custom').toString() != preset.category) continue;
    if ((ch['name'] ?? '').toString() != preset.name) continue;
    if (sameBaseUrl((ch['baseURL'] ?? '').toString(), preset.engineBaseUrl) ||
        sameBaseUrl((ch['baseURL'] ?? '').toString(), c.baseUrl)) {
      return ch;
    }
  }
  return null;
}

/// 同步成引擎渠道的请求体：真实名与真实档位优先用拉到的，
/// 其次预置；已有渠道里的其它模型 id 保留，不被这次保存冲掉。
Map<String, dynamic> channelPayloadFor(ModelConfig c,
    {Map<String, dynamic>? existing}) {
  final preset = providerOf(c.providerId);
  final modelId = c.model.trim();
  final known = preset.optionOf(modelId);
  final efforts = c.efforts.isNotEmpty
      ? c.efforts
      : (known?.efforts ??
          (c.reasoningEffort.isEmpty ? const <String>[] : [c.reasoningEffort]));
  final display = c.modelDisplayName.isNotEmpty
      ? c.modelDisplayName
      : (known?.displayName ?? friendlyModelName(modelId));
  final models = <Map<String, dynamic>>[
    {
      'id': modelId,
      'name': display,
      'reasoningEfforts': efforts,
      'defaultEffort': c.defaultEffort.isNotEmpty
          ? c.defaultEffort
          : (known?.defaultEffort ?? ''),
    },
    for (final m in (existing?['models'] as List? ?? const []))
      if (m.toString().isNotEmpty && m.toString() != modelId)
        channelModelMeta(m.toString()),
  ];
  return {
    'id': (existing?['id'] ?? '').toString(),
    'category': preset.category,
    'name': preset.name,
    'api': preset.channelApi,
    'baseURL':
        c.providerId == 'gemini' && sameBaseUrl(c.baseUrl, preset.baseUrl)
            ? preset.engineBaseUrl
            : c.baseUrl.trim(),
    'apiKey': c.apiKey.trim(),
    'models': models,
  };
}

/// 单个模型 id 同步到引擎时的元数据：已知模型带真实名与真实档位。
Map<String, dynamic> channelModelMeta(String modelId) {
  for (final p in kAllProviderPresets) {
    final hit = p.optionOf(modelId);
    if (hit != null) {
      return {
        'id': modelId,
        'name': hit.displayName,
        'reasoningEfforts': hit.efforts,
        'defaultEffort': hit.defaultEffort,
      };
    }
  }
  return {'id': modelId, 'name': friendlyModelName(modelId)};
}

/// 引擎渠道清单里有没有本机这套配置的钥匙（回读判定，唯一口径）。
/// 认三种对应关系，任一渠道对上且 keyConfigured 才算引擎真有：
/// 存下的 channelId、DeepSeek 官方渠道、同名+同地址的旧渠道。
/// 以前只认本机 pendingSync 标记：引擎重启/凭据丢了之后标记还是
/// 「已同步」，界面永远停在待同步、也没人自动重新同步。
bool engineHasLocalKey(List<Map<String, dynamic>> channels, ModelConfig c) {
  final preset = providerOf(c.providerId);
  for (final ch in channels) {
    if (ch['keyConfigured'] != true) continue;
    final id = (ch['id'] ?? '').toString();
    if (c.channelId.isNotEmpty && id == c.channelId) return true;
    if (id == 'deepseek-official' && isOfficialDeepSeekConfig(c)) {
      return true;
    }
    if ((ch['category'] ?? 'custom').toString() == preset.category &&
        (ch['name'] ?? '').toString() == preset.name &&
        (sameBaseUrl((ch['baseURL'] ?? '').toString(), preset.engineBaseUrl) ||
            sameBaseUrl((ch['baseURL'] ?? '').toString(), c.baseUrl))) {
      return true;
    }
  }
  return false;
}

/// DeepSeek 钥匙只存一处：官方目录里有这个模型就走官方渠道
/// （DEEPSEEK_API_KEY 一份凭据），没有才走自建渠道（二选一，不双写）。
bool deepSeekUseOfficialChannel(
    List<Map<String, dynamic>> groups, String modelId) {
  for (final g in groups) {
    if ((g['id'] ?? '').toString() != 'deepseek-official') continue;
    for (final m in (g['models'] as List? ?? const [])) {
      if (m is Map && (m['id'] ?? '').toString() == modelId.trim()) {
        return true;
      }
    }
    return false;
  }
  return false;
}

bool isOfficialDeepSeekConfig(ModelConfig c) =>
    c.providerId == 'deepseek' &&
    sameBaseUrl(c.baseUrl, providerOf('deepseek').baseUrl);

/// 顶部那张卡显示谁：固定默认显示默认、沿用上次显示当前，
/// 缺的一边才拿另一边顶并在副标题说清，不拿默认冒充当前。
({String provider, String model, String subtitle}) modelHeadline({
  required bool fixed,
  required String defaultProvider,
  required String defaultModel,
  required String currentProvider,
  required String currentModel,
  String defaultProviderLabel = '',
  String currentProviderLabel = '',
}) {
  String label(String override, String id) =>
      override.trim().isNotEmpty ? override.trim() : providerDisplayName(id);
  if (fixed) {
    if (defaultModel.isNotEmpty) {
      final l = label(defaultProviderLabel, defaultProvider);
      return (
        provider: defaultProvider,
        model: defaultModel,
        subtitle: l.isEmpty ? '固定默认' : '固定默认 · $l',
      );
    }
    if (currentModel.isNotEmpty) {
      return (
        provider: currentProvider,
        model: currentModel,
        subtitle: '当前聊天在用 · 还没固定默认',
      );
    }
  } else {
    if (currentModel.isNotEmpty) {
      final l = label(currentProviderLabel, currentProvider);
      return (
        provider: currentProvider,
        model: currentModel,
        subtitle: l.isEmpty ? '当前聊天在用' : '当前聊天在用 · $l',
      );
    }
    if (defaultModel.isNotEmpty) {
      return (
        provider: defaultProvider,
        model: defaultModel,
        subtitle: '上次的默认 · 当前还没确认',
      );
    }
  }
  return (provider: '', model: '', subtitle: '点一下选');
}
