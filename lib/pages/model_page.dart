import 'dart:async';
import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/model_provider.dart';
import '../api/local_model_store.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'account_page.dart';

/// 模型与渠道（潮汐玻璃定稿 g04b/g04c）。
class ModelPage extends StatefulWidget {
  const ModelPage({super.key});

  @override
  State<ModelPage> createState() => _ModelPageState();
}

class _ModelPageState extends State<ModelPage> {
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _groups = const [];
  List<Map<String, dynamic>> _channels = const [];
  List<Map<String, dynamic>> _flows = const [];
  Map<String, dynamic> _default = const {};
  Map<String, dynamic>? _current;
  // 渠道五段与顶部选模型重复，默认折叠成一个高级入口，展开后功能全在。
  bool _channelsExpanded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      setState(() {
        _loading = false;
        _error = XiApi.isLocalEngine
            ? '本机引擎还没连上，可以先在这里配模型，保存后连上会自动同步。'
            : '远程引擎还没连接，可以先在这里配模型。';
      });
      return;
    }
    try {
      await LocalModelStore.syncToEngineIfPending();
    } catch (_) {}
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final j = await XiApi.I.models();
      final cur = await XiApi.I.currentModel();
      Map<String, dynamic> ch = const {};
      Map<String, dynamic> fl = const {};
      try {
        ch = await XiApi.I.channels();
      } catch (_) {}
      try {
        fl = await XiApi.I.channelAuthFlows();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _groups = (j['groups'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final sel = cur['selected'];
        _current = sel is Map ? Map<String, dynamic>.from(sel) : null;
        _channels = (ch['channels'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _default = ch['default'] is Map
            ? Map<String, dynamic>.from(ch['default'] as Map)
            : const {};
        _flows = (fl['flows'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  String _effortLabel(String id) {
    final k = id.toLowerCase();
    const map = {
      'off': '不想（关）',
      'none': '不想（关）',
      'minimal': '最低',
      'low': '低',
      'medium': '中',
      'high': '高',
      'max': '最高',
      'xhigh': '超高',
    };
    return map[k] ?? id;
  }

  String _providerLabel(String id) {
    if (id == 'deepseek-official') return 'DeepSeek 官方';
    if (id == 'deepseek-account') return 'DeepSeek 账号';
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() == id) return (g['name'] ?? id).toString();
    }
    for (final c in _channels) {
      if ((c['id'] ?? '').toString() == id) return (c['name'] ?? id).toString();
    }
    return id;
  }

  String _modelLabel(String provider, String model) {
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() == provider) {
        for (final m in (g['models'] as List? ?? const [])) {
          if (m is Map && (m['id'] ?? '').toString() == model) {
            return (m['name'] ?? model).toString();
          }
        }
      }
    }
    return model;
  }

  String? _findEffortDefault(String provider, String model) {
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() != provider) continue;
      for (final m in (g['models'] as List? ?? const [])) {
        if (m is Map && (m['id'] ?? '').toString() == model) {
          final r = m['reasoning'];
          if (r is Map) return (r['defaultEffort'] ?? '').toString();
        }
      }
    }
    return null;
  }

  Future<String?> _chooseEffort(String provider, String model) async {
    List<Map<String, dynamic>> efforts = const [];
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() != provider) continue;
      for (final m in (g['models'] as List? ?? const [])) {
        if (m is Map && (m['id'] ?? '').toString() == model) {
          final r = m['reasoning'];
          if (r is Map && r['efforts'] is List) {
            efforts = (r['efforts'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          }
        }
      }
    }
    if (efforts.isEmpty) return '';
    final picked = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        title: const Text('想多久'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in [
              <String, dynamic>{'id': '', 'name': '跟随模型默认'},
              ...efforts,
            ])
              ListTile(
                dense: true,
                title: Text((e['name'] ?? e['id'] ?? '').toString()),
                onTap: () => Navigator.pop(ctx, (e['id'] ?? '').toString()),
              ),
          ],
        ),
      ),
    );
    return picked;
  }

  bool _isCurrent(String provider, String model) {
    final c = _current;
    if (c == null) return false;
    return (c['provider'] ?? c['providerId'] ?? '').toString() == provider &&
        (c['model'] ?? c['modelId'] ?? c['id'] ?? '').toString() == model;
  }

  Future<void> _pickModel(String provider, String model,
      {bool alsoDefault = false, String? effortChosen}) async {
    final effort = effortChosen ?? await _chooseEffort(provider, model);
    if (effort == null) return;
    try {
      await XiApi.I.setModel(provider, model,
          reasoningEffort: effort.isEmpty ? null : effort);
      if (alsoDefault || _default['rememberLastSelection'] != true) {
        try {
          await XiApi.I.channelDefault({
            'provider': provider,
            'model': model,
            'reasoningEffort': effort,
          });
        } catch (_) {}
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('换好了')));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没换成：$e')));
      }
    }
  }

  String _effortShort(String id) {
    if (id.isEmpty) return '跟随默认';
    const map = {
      'off': '不想思考',
      'none': '不想思考',
      'minimal': '最低',
      'low': '低',
      'medium': '中',
      'high': '高',
      'max': '最高',
      'xhigh': '超高',
    };
    return map[id.toLowerCase()] ?? id;
  }

  Widget _effortChip(
      BuildContext context, String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          gradient:
              selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: selected ? xi.onMine.withValues(alpha: 0.5) : xi.line,
              width: 1),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? xi.onMine : xi.text)),
      ),
    );
  }

  Widget _modelCard(BuildContext context, Map<String, dynamic> m, bool selected,
      VoidCallback onTap) {
    final xi = context.xi;
    final hasReasoning = m['reasoning'] is Map;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? xi.soft : null,
          gradient: selected
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [xi.soft, xi.soft.withValues(alpha: 0.35)],
                ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: selected ? xi.primary : xi.line,
              width: selected ? 1.4 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text((m['name'] ?? m['id'] ?? '').toString(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: xi.text)),
                ),
                Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 18,
                    color: selected ? xi.primary : xi.muted),
              ],
            ),
            const Spacer(),
            Text(hasReasoning ? '可选思考档位' : '不支持思考档位',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: xi.muted)),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAnyModel() async {
    if (_groups.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没有可用模型，先添加渠道')));
      return;
    }
    String curP =
        (_current?['provider'] ?? _current?['providerId'] ?? '').toString();
    if (curP.isEmpty) curP = (_default['provider'] ?? '').toString();
    String selProvider = _groups.any((g) => (g['id'] ?? '').toString() == curP)
        ? curP
        : (_groups.first['id'] ?? '').toString();
    String selModel = '';
    String selEffort = '';
    final curM =
        (_current?['model'] ?? _current?['modelId'] ?? _current?['id'] ?? '')
            .toString();
    if (curM.isNotEmpty &&
        (_current?['provider'] ?? _current?['providerId'] ?? '').toString() ==
            selProvider) {
      selModel = curM;
    }
    if ((_default['provider'] ?? '').toString() == selProvider) {
      if (selModel.isEmpty) selModel = (_default['model'] ?? '').toString();
      selEffort = (_default['reasoningEffort'] ?? '').toString();
    }
    final ok = await showGlassSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final xi = ctx.xi;
          final g = _groups.firstWhere(
              (x) => (x['id'] ?? '').toString() == selProvider,
              orElse: () => _groups.first);
          final models = (g['models'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          if (models.isNotEmpty &&
              !models.any((m) => (m['id'] ?? '').toString() == selModel)) {
            selModel = (models.first['id'] ?? '').toString();
          }
          List<String> efforts = const [];
          for (final m in models) {
            if ((m['id'] ?? '').toString() == selModel &&
                m['reasoning'] is Map) {
              final r = m['reasoning'] as Map;
              if (r['efforts'] is List) {
                efforts = (r['efforts'] as List)
                    .whereType<Map>()
                    .map((e) => (e['id'] ?? '').toString())
                    .where((e) => e.isNotEmpty)
                    .toList();
              }
            }
          }
          // ''=跟随模型默认排第一；off 只能用户手动选，绝不自动落到关思考
          final effortChoices = efforts.isEmpty
              ? const <String>[]
              : <String>['', ...efforts.where((e) => e != 'off'), 'off'];
          selEffort = resolveEffort(
            choices: effortChoices,
            saved: selEffort,
            modelDefault: _findEffortDefault(selProvider, selModel) ?? '',
          );
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('选择模型',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final x in _groups)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _effortChip(
                                  ctx,
                                  (x['name'] ?? x['id'] ?? '').toString(),
                                  (x['id'] ?? '').toString() == selProvider,
                                  () => setS(() {
                                        selProvider =
                                            (x['id'] ?? '').toString();
                                      })),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (models.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text('这个渠道还没有可用模型',
                            style: TextStyle(fontSize: 12, color: xi.muted)),
                      )
                    else
                      GridView(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: 96 *
                                MediaQuery.textScalerOf(context)
                                    .scale(1)
                                    .clamp(1.0, 1.6)),
                        children: [
                          for (final m in models)
                            _modelCard(
                                ctx,
                                m,
                                (m['id'] ?? '').toString() == selModel,
                                () => setS(() {
                                      selModel = (m['id'] ?? '').toString();
                                    })),
                        ],
                      ),
                    if (effortChoices.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text('思考深度',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final e in effortChoices)
                            _effortChip(ctx, _effortShort(e), e == selEffort,
                                () => setS(() => selEffort = e)),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, true),
                      child: Container(
                        width: double.infinity,
                        height: 46,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          gradient:
                              LinearGradient(colors: [xi.primary, xi.accent]),
                        ),
                        child: Text('保存',
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: xi.onMine)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (ok == true && selModel.isNotEmpty) {
      await _pickModel(selProvider, selModel, effortChosen: selEffort);
    }
  }

  Future<void> _setRemember(bool remember) async {
    setState(() => _default = {..._default, 'rememberLastSelection': remember});
    try {
      await XiApi.I.channelDefault({'rememberLastSelection': remember});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    }
  }

  Future<void> _editDeepSeekKey() async {
    final ctl = TextEditingController();
    bool busy = false;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => XiDialog(
          title: const Text('DeepSeek API Key'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Key 只保存在本机凭据里，不进聊天、记忆和备份。',
                  style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
              const SizedBox(height: 10),
              TextField(
                controller: ctl,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'sk-...'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('算了')),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final key = ctl.text.trim();
                      if (key.isEmpty) return;
                      setS(() => busy = true);
                      try {
                        await XiApi.I.channelAdd({
                          'category': 'official',
                          'providerId': 'deepseek-official',
                          'apiKey': key,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Key 存好了')));
                        }
                        await _load();
                      } catch (e) {
                        setS(() => busy = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx)
                              .showSnackBar(SnackBar(content: Text('没存成：$e')));
                        }
                      }
                    },
              child: Text(busy ? '保存中…' : '保存'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addChannelDialog({
    required String category,
    Map<String, dynamic>? channel,
    String? presetName,
    String? presetApi,
    String? presetBase,
  }) async {
    final nameCtl = TextEditingController(
        text: (channel?['name'] ?? presetName ?? '').toString());
    var api = (channel?['api'] ?? presetApi ?? '').toString();
    if (api.isEmpty) api = 'openai-completions';
    final baseCtl = TextEditingController(
        text: (channel?['baseURL'] ?? presetBase ?? '').toString());
    final keyCtl = TextEditingController();
    final modelsCtl = TextEditingController(
        text: ((channel?['models'] as List?) ?? const [])
            .map((e) => e.toString())
            .join('\n'));
    bool busy = false;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          Future<void> fetchModels() async {
            if (baseCtl.text.trim().isEmpty) return;
            setS(() => busy = true);
            try {
              final j = await XiApi.I.channelModels(
                api: api,
                baseURL: baseCtl.text.trim(),
                apiKey: keyCtl.text.trim(),
                providerId: channel?['id']?.toString() ?? '',
              );
              final list = (j['models'] as List? ?? const [])
                  .map((e) => e.toString())
                  .toList();
              modelsCtl.text = list.join('\n');
              if (mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text('拉到 ${list.length} 个模型')));
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(ctx)
                    .showSnackBar(SnackBar(content: Text('拉不到模型：$e')));
              }
            } finally {
              setS(() => busy = false);
            }
          }

          Future<void> save() async {
            if (nameCtl.text.trim().isEmpty || baseCtl.text.trim().isEmpty) {
              ScaffoldMessenger.of(ctx)
                  .showSnackBar(const SnackBar(content: Text('名字和地址都要填')));
              return;
            }
            setS(() => busy = true);
            try {
              await XiApi.I.channelAdd({
                'id': channel?['id']?.toString() ?? '',
                'category': category,
                'name': nameCtl.text.trim(),
                'api': api,
                'baseURL': baseCtl.text.trim(),
                'apiKey': keyCtl.text.trim(),
                'modelIds': modelsCtl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('渠道加好了')));
              }
              await _load();
            } catch (e) {
              setS(() => busy = false);
              if (mounted) {
                ScaffoldMessenger.of(ctx)
                    .showSnackBar(SnackBar(content: Text('没加成：$e')));
              }
            }
          }

          return XiDialog(
            title: Text(category == 'local' ? '添加本地模型' : '添加自定义渠道'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (category == 'local') ...[
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in [
                            ('Ollama', 'Ollama', 'http://127.0.0.1:11434/v1'),
                            (
                              'LM Studio',
                              'LM Studio',
                              'http://127.0.0.1:1234/v1'
                            ),
                            ('vLLM', 'vLLM', 'http://127.0.0.1:8000/v1'),
                          ])
                            ActionChip(
                              label: Text(p.$1),
                              onPressed: () {
                                nameCtl.text = p.$2;
                                baseCtl.text = p.$3;
                                api = 'openai-completions';
                                setS(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ] else ...[
                      Text('常见服务（点一下自动填地址）',
                          style: TextStyle(fontSize: 11, color: ctx.xi.muted)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final p in [
                            (
                              'OpenAI',
                              'OpenAI',
                              'openai-completions',
                              'https://api.openai.com/v1'
                            ),
                            (
                              'Anthropic',
                              'Anthropic',
                              'anthropic-messages',
                              'https://api.anthropic.com'
                            ),
                            (
                              'Gemini',
                              'Gemini',
                              'google-generative-ai',
                              'https://generativelanguage.googleapis.com/v1beta'
                            ),
                            (
                              'OpenRouter',
                              'OpenRouter',
                              'openai-completions',
                              'https://openrouter.ai/api/v1'
                            ),
                            (
                              '硅基流动',
                              '硅基流动',
                              'openai-completions',
                              'https://api.siliconflow.cn/v1'
                            ),
                            (
                              '阿里云百炼',
                              '阿里云百炼',
                              'openai-completions',
                              'https://dashscope.aliyuncs.com/compatible-mode/v1'
                            ),
                            (
                              'Kimi',
                              'Kimi',
                              'openai-completions',
                              'https://api.moonshot.cn/v1'
                            ),
                            (
                              '智谱 GLM',
                              '智谱 GLM',
                              'openai-completions',
                              'https://open.bigmodel.cn/api/paas/v4'
                            ),
                            (
                              'xAI Grok',
                              'xAI Grok',
                              'openai-completions',
                              'https://api.x.ai/v1'
                            ),
                          ])
                            ActionChip(
                              label: Text(p.$1),
                              onPressed: () {
                                nameCtl.text = p.$2;
                                baseCtl.text = p.$4;
                                api = p.$3;
                                setS(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                        controller: nameCtl,
                        decoration: const InputDecoration(hintText: '名字')),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: api,
                      decoration: const InputDecoration(hintText: '接口类型'),
                      items: const [
                        DropdownMenuItem(
                            value: 'openai-completions',
                            child: Text('OpenAI 兼容（常用）')),
                        DropdownMenuItem(
                            value: 'anthropic-messages',
                            child: Text('Anthropic 兼容')),
                        DropdownMenuItem(
                            value: 'openai-responses',
                            child: Text('OpenAI Responses 兼容')),
                        DropdownMenuItem(
                            value: 'google-generative-ai',
                            child: Text('Gemini（Google）')),
                      ],
                      onChanged: (v) => setS(() => api = v ?? api),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: baseCtl,
                      decoration: const InputDecoration(
                          hintText: 'Base URL（如 https://api.openai.com/v1）'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyCtl,
                      obscureText: true,
                      decoration: InputDecoration(
                          hintText: category == 'local'
                              ? 'API Key（本地一般不用填）'
                              : 'API Key'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text('模型',
                            style:
                                TextStyle(fontSize: 12, color: ctx.xi.muted)),
                        const Spacer(),
                        TextButton(
                            onPressed: busy ? null : fetchModels,
                            child: Text(busy ? '拉取中…' : '从服务拉取模型')),
                      ],
                    ),
                    TextField(
                      controller: modelsCtl,
                      minLines: 2,
                      maxLines: 4,
                      decoration:
                          const InputDecoration(hintText: '每行一个模型名（也可以点上面拉取）'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: busy ? null : () => Navigator.pop(ctx),
                  child: const Text('算了')),
              FilledButton(
                  onPressed: busy ? null : save,
                  child: Text(busy ? '保存中…' : '保存')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteChannel(Map<String, dynamic> c) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        title: Text('删掉「${c['name'] ?? c['id']}」？'),
        content: Text('渠道和它的 Key 会一起删掉，不影响别的渠道。',
            style: TextStyle(fontSize: 13, color: ctx.xi.muted)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: ctx.xi.danger),
              child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await XiApi.I.channelDelete((c['id'] ?? '').toString());
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没删成：$e')));
      }
    }
  }

  Future<void> _channelSheet(Map<String, dynamic> c) async {
    final isLocal = c['category'] == 'local';
    await showGlassSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text((c['name'] ?? '').toString(),
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: ctx.xi.text)),
              const SizedBox(height: 2),
              Text('${c['api'] ?? ''} · ${c['baseURL'] ?? ''}',
                  style: TextStyle(fontSize: 11, color: ctx.xi.muted)),
              const SizedBox(height: 10),
              for (final m
                  in (c['models'] as List? ?? const []).whereType<String>())
                TideCard(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: TideListTile(
                    leading: TideIconCircle(
                        child: Icon(Icons.diamond_outlined,
                            size: 16, color: ctx.xi.primary)),
                    title: m,
                    subtitle: _isCurrent((c['id'] ?? '').toString(), m)
                        ? '当前聊天在用'
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _pickModel((c['id'] ?? '').toString(), m);
                    },
                  ),
                ),
              if (isLocal) const SizedBox(height: 2),
              Row(
                children: [
                  TidePillButton(
                      label: '改渠道',
                      primary: false,
                      small: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        _addChannelDialog(
                            category: isLocal ? 'local' : 'custom', channel: c);
                      }),
                  const SizedBox(width: 8),
                  TidePillButton(
                      label: '删掉',
                      primary: false,
                      danger: true,
                      small: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        _deleteChannel(c);
                      }),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startAuth(Map<String, dynamic> flow) async {
    final key = (flow['key'] ?? '').toString();
    final methods =
        (flow['methods'] as List? ?? const []).whereType<Map>().toList();
    final method = methods.isNotEmpty
        ? (methods.first['id'] ?? 'oauth').toString()
        : 'oauth';
    try {
      await XiApi.I.channelAuthStart(key, method);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('登录没起来：$e')));
      }
      return;
    }
    final ctl = TextEditingController();
    Timer? timer;
    bool running = true;
    String status = '';
    List<Map<String, dynamic>> notices = [];
    Map<String, dynamic>? prompt;
    await showGlassDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          Future<void> poll() async {
            try {
              final st = await XiApi.I.channelAuthState(key);
              if (!ctx.mounted) return;
              setS(() {
                running = st['running'] == true;
                status = (st['status'] ?? '').toString();
                notices = ((st['notifications'] as List?) ?? const [])
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList();
                final p = st['prompt'];
                prompt = p is Map ? Map<String, dynamic>.from(p) : null;
              });
              if (!running) {
                timer?.cancel();
                if (status == 'ok') {
                  Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('登录好了')));
                  }
                  await _load();
                }
              }
            } catch (_) {}
          }

          if (timer == null) {
            timer = Timer.periodic(
                const Duration(milliseconds: 1500), (_) => poll());
            Future<void>.delayed(const Duration(milliseconds: 200), poll);
          }
          final fkey = key;
          final title = fkey.contains('openai-codex')
              ? 'ChatGPT（订阅）'
              : (fkey.contains('anthropic')
                  ? 'Claude（订阅）'
                  : (flow['label'] ?? '登录').toString());
          String zhLabel(String raw) {
            final r = raw.toLowerCase();
            if (r.contains('browser')) return '浏览器登录（推荐）';
            if (r.contains('copy code')) return '复制登录码（无浏览器）';
            if (r.contains('device code')) return '设备码登录（无浏览器）';
            return raw;
          }

          String zhText(String raw) {
            if (raw.contains('login method')) return '选择登录方式：';
            if (raw.contains('Paste code') || raw.contains('paste'))
              return '把页面上显示的登录码粘贴到这里';
            return raw;
          }

          String zhNotice(String raw) {
            final r = raw.toLowerCase();
            if (r.contains('open this page')) return '打开这个页面继续登录';
            if (r.contains('verification page') ||
                r.contains('enter this code')) return '在验证页面输入下面的码完成登录';
            if (r.contains('signing in')) return '正在登录…';
            if (r.contains('enter the code')) return '把下面这个码填到页面里';
            return raw;
          }

          return XiDialog(
            title: Text(title),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...notices.map((n) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(zhNotice((n['message'] ?? '').toString()),
                                  style: TextStyle(
                                      fontSize: 13, color: ctx.xi.text)),
                              if ((n['code'] ?? '').toString().isNotEmpty)
                                SelectableText((n['code']).toString(),
                                    style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: ctx.xi.primary)),
                              if ((n['url'] ?? '').toString().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: TidePillButton(
                                      label: '打开登录页',
                                      small: true,
                                      onTap: () => XiAudio.openUrl(
                                          (n['url']).toString())),
                                ),
                            ],
                          ),
                        )),
                    if (prompt != null) ...[
                      const SizedBox(height: 4),
                      Text(zhText((prompt!['message'] ?? '').toString()),
                          style: TextStyle(fontSize: 13, color: ctx.xi.text)),
                      const SizedBox(height: 8),
                      if ((prompt!['kind'] ?? '') == 'select' &&
                          prompt!['options'] is List &&
                          (prompt!['options'] as List).isNotEmpty) ...[
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final o in (prompt!['options'] as List)
                                .whereType<Map>())
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: GestureDetector(
                                  onTap: () async {
                                    final oid = (o['id'] ?? o['value'] ?? '')
                                        .toString();
                                    try {
                                      await XiApi.I.channelAuthAnswer(key, oid);
                                    } catch (_) {}
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 12),
                                    decoration: BoxDecoration(
                                      color: ctx.xi.soft,
                                      borderRadius: BorderRadius.circular(24),
                                      border: Border.all(color: ctx.xi.line),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                              zhLabel(
                                                  (o['label'] ?? o['id'] ?? '')
                                                      .toString()),
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: ctx.xi.text)),
                                        ),
                                        Icon(Icons.chevron_right,
                                            size: 18, color: ctx.xi.primary),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ] else ...[
                        TextField(
                          controller: ctl,
                          obscureText: (prompt!['kind'] ?? '') == 'secret',
                          decoration: const InputDecoration(hintText: '填这里'),
                        ),
                        const SizedBox(height: 6),
                        TidePillButton(
                            label: '确定',
                            small: true,
                            onTap: () async {
                              try {
                                await XiApi.I
                                    .channelAuthAnswer(key, ctl.text.trim());
                                ctl.clear();
                              } catch (_) {}
                            }),
                      ],
                    ],
                    if (!running && status == 'failed')
                      Text('这个登录方式暂时没走通，可以改用 API Key 添加自定义渠道。',
                          style: TextStyle(fontSize: 12, color: ctx.xi.danger)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () async {
                    timer?.cancel();
                    try {
                      await XiApi.I.channelAuthCancel(key);
                    } catch (_) {}
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('关')),
            ],
          );
        },
      ),
    );
    timer?.cancel();
  }

  Widget _presetGrid(BuildContext context, String category,
      List<(String, String, String)> presets) {
    final xi = context.xi;
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          mainAxisExtent:
              64 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6)),
      children: [
        for (final p in presets)
          GestureDetector(
            onTap: () => _addChannelDialog(
                category: category,
                presetName: p.$1,
                presetApi: p.$2,
                presetBase: p.$3),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [xi.soft, xi.soft.withValues(alpha: 0.35)],
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: xi.line),
              ),
              child: Row(
                children: [
                  TideIconCircle(
                    child: Text(p.$1.substring(0, 1),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: xi.primary)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: xi.text)),
                        Text(p.$3.replaceFirst(RegExp(r'^https?://'), ''),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: xi.muted)),
                      ],
                    ),
                  ),
                  Icon(Icons.add_circle_outline, size: 16, color: xi.primary),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _div(BuildContext context) =>
      Divider(height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  Widget _addTile(BuildContext context, String label, VoidCallback onTap) {
    return TideCard(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.add, size: 18, color: context.xi.primary),
              const SizedBox(width: 8),
              Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.xi.primary)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final channels = _channels;
    List<Map<String, dynamic>> byCat(String cat) =>
        channels.where((c) => c['category'] == cat).toList();
    final official = byCat('official');
    final custom = byCat('custom');
    final local = byCat('local');
    final avail = channels
        .where(
            (c) => c['keyConfigured'] == true || c['id'] == 'deepseek-account')
        .length;
    final fixed = _default['rememberLastSelection'] != true;
    final dProvider = (_default['provider'] ?? '').toString();
    final dModel = (_default['model'] ?? '').toString();
    final cur = _current;
    final curProvider =
        (cur?['provider'] ?? cur?['providerId'] ?? '').toString();
    final curModel =
        (cur?['model'] ?? cur?['modelId'] ?? cur?['id'] ?? '').toString();
    final showProvider = dProvider.isNotEmpty ? dProvider : curProvider;
    final showModel = dModel.isNotEmpty ? dModel : curModel;
    // 订阅入口只在引擎真的提供了登录流程时才显示，不摆伪入口
    final subRows = _flows.where((f) {
      final k = (f['key'] ?? '').toString();
      return k.contains('openai-codex') || k.contains('anthropic');
    }).map((f) {
      final key = (f['key'] ?? '').toString();
      final nm = key.contains('openai-codex') ? 'ChatGPT（订阅）' : 'Claude（订阅）';
      return (nm, key, '');
    }).toList();

    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('模型')),
        body: _loading
            ? ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                    Row(children: [
                      const TideCapsuleTag('确认中 · 本机配置',
                          icon: Icons.cloud_off_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('正在确认引擎连接，可以先在这里配模型。',
                              style: TextStyle(fontSize: 12, color: xi.muted))),
                    ]),
                    const SizedBox(height: 14),
                    _OfflineModelForm(onSaved: _load),
                  ])
            : _error.isNotEmpty
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                        Text(_error, style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 14),
                        _OfflineModelForm(onSaved: _load),
                        const SizedBox(height: 12),
                        TidePillButton(
                            label: '重新连接引擎', small: true, onTap: _load),
                      ])
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      Text('模型',
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: xi.text)),
                      const SizedBox(height: 4),
                      Text('新对话默认 · ${channels.length} 个渠道 · $avail 个可用',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                      const SizedBox(height: 12),
                      _OfflineModelForm(onSaved: _load),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: xi.soft,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: xi.line),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => _setRemember(true),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: !fixed ? null : Colors.transparent,
                                    gradient: !fixed ? null : null,
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                  child: Text('沿用上次',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: !fixed ? xi.text : xi.muted)),
                                ),
                              ),
                            ),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => _setRemember(false),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    gradient: fixed
                                        ? LinearGradient(
                                            colors: [xi.primary, xi.accent])
                                        : null,
                                    color: fixed ? null : Colors.transparent,
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                  child: Text('固定默认',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: fixed
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: fixed ? xi.onMine : xi.text)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TideCard(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        onTap: _pickAnyModel,
                        child: TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.diamond_outlined,
                                  size: 16, color: xi.primary)),
                          title: showModel.isEmpty
                              ? '还没选模型'
                              : _modelLabel(showProvider, showModel),
                          subtitle: showProvider.isEmpty
                              ? '点一下选'
                              : (fixed ? '固定默认' : '当前聊天在用'),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: _pickAnyModel,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
                        child: Text('保存在当前主机，只影响新对话的模型与思考深度',
                            style: TextStyle(fontSize: 11, color: xi.muted)),
                      ),
                      const SizedBox(height: 6),
                      TideCard(
                        key: const ValueKey('model-channels-advanced'),
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: TideListTile(
                          showChevron: false,
                          leading: TideIconCircle(
                              child: Icon(Icons.tune_rounded,
                                  size: 16, color: xi.primary)),
                          title: '高级：渠道与登录',
                          subtitle:
                              '${channels.length} 个渠道 · $avail 个可用 · 官方 / 订阅 / 常用服务 / 自定义 / 本地',
                          trailing: Icon(
                              _channelsExpanded
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 20,
                              color: xi.muted),
                          onTap: () => setState(
                              () => _channelsExpanded = !_channelsExpanded),
                        ),
                      ),
                      if (_channelsExpanded) ...[
                        TideSectionTitle('官方',
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6)),
                        TideCard(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Column(
                            children: [
                              if (official
                                  .where((c) => c['id'] == 'deepseek-official')
                                  .isNotEmpty)
                                for (final c in official.where(
                                    (c) => c['id'] == 'deepseek-official'))
                                  TideListTile(
                                    leading: TideIconCircle(
                                        child: Text('D',
                                            style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: xi.primary))),
                                    title: 'DeepSeek',
                                    subtitle: c['keyConfigured'] == true
                                        ? '已配置'
                                        : '还没填 API Key',
                                    trailing: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: c['keyConfigured'] == true
                                            ? xi.accent
                                            : xi.muted,
                                      ),
                                    ),
                                    onTap: _editDeepSeekKey,
                                  ),
                              _div(context),
                              TideListTile(
                                leading: TideIconCircle(
                                    child: Text('D',
                                        style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: xi.primary))),
                                title: 'DeepSeek 账号',
                                subtitle: '用账号登录（网页授权）',
                                trailing: TidePillButton(
                                    label: '登录',
                                    small: true,
                                    primary: false,
                                    onTap: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                            builder: (_) =>
                                                const AccountPage()))),
                                onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (_) => const AccountPage())),
                              ),
                            ],
                          ),
                        ),
                        if (subRows.isNotEmpty) ...[
                          TideSectionTitle('订阅',
                              padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                          TideCard(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Column(
                              children: [
                                for (var i = 0; i < subRows.length; i++) ...[
                                  if (i > 0) _div(context),
                                  TideListTile(
                                    leading: TideIconCircle(
                                        child: Text(
                                            subRows[i].$1.startsWith('C')
                                                ? 'C'
                                                : 'G',
                                            style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: xi.primary))),
                                    title: subRows[i].$1,
                                    trailing: TidePillButton(
                                        label: '登录',
                                        small: true,
                                        primary: false,
                                        onTap: () {
                                          Map<String, dynamic>? f;
                                          for (final x in _flows) {
                                            if ((x['key'] ?? '').toString() ==
                                                subRows[i].$2) {
                                              f = x;
                                              break;
                                            }
                                          }
                                          if (f != null) _startAuth(f);
                                        }),
                                    onTap: () {
                                      Map<String, dynamic>? f;
                                      for (final x in _flows) {
                                        if ((x['key'] ?? '').toString() ==
                                            subRows[i].$2) {
                                          f = x;
                                          break;
                                        }
                                      }
                                      if (f != null) _startAuth(f);
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        TideSectionTitle('常用服务',
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                          child: Text('点一下填好地址，再填 Key 就能用（Gemini、OpenAI 等）',
                              style: TextStyle(fontSize: 11, color: xi.muted)),
                        ),
                        _presetGrid(context, 'custom', const [
                          (
                            'DeepSeek',
                            'openai-completions',
                            'https://api.deepseek.com'
                          ),
                          (
                            '豆包',
                            'openai-completions',
                            'https://ark.cn-beijing.volces.com/api/v3'
                          ),
                          (
                            'OpenAI',
                            'openai-completions',
                            'https://api.openai.com/v1'
                          ),
                          (
                            'Gemini',
                            'google-generative-ai',
                            'https://generativelanguage.googleapis.com/v1beta'
                          ),
                          (
                            'Anthropic',
                            'anthropic-messages',
                            'https://api.anthropic.com'
                          ),
                          (
                            'OpenRouter',
                            'openai-completions',
                            'https://openrouter.ai/api/v1'
                          ),
                          (
                            '硅基流动',
                            'openai-completions',
                            'https://api.siliconflow.cn/v1'
                          ),
                          (
                            '阿里云百炼',
                            'openai-completions',
                            'https://dashscope.aliyuncs.com/compatible-mode/v1'
                          ),
                          (
                            'Kimi',
                            'openai-completions',
                            'https://api.moonshot.cn/v1'
                          ),
                          (
                            '智谱 GLM',
                            'openai-completions',
                            'https://open.bigmodel.cn/api/paas/v4'
                          ),
                          (
                            'xAI Grok',
                            'openai-completions',
                            'https://api.x.ai/v1'
                          ),
                          (
                            'Groq',
                            'openai-completions',
                            'https://api.groq.com/openai/v1'
                          ),
                          (
                            'Mistral',
                            'openai-completions',
                            'https://api.mistral.ai/v1'
                          ),
                          (
                            'Together',
                            'openai-completions',
                            'https://api.together.xyz/v1'
                          ),
                        ]),
                        TideSectionTitle('自定义',
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                        if (custom.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                            child: Text('还没有自定义渠道',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                          )
                        else
                          TideCard(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Column(
                              children: [
                                for (var i = 0; i < custom.length; i++) ...[
                                  if (i > 0) _div(context),
                                  TideListTile(
                                    leading: TideIconCircle(
                                        child: Text(
                                            ((custom[i]['name'] ?? '?')
                                                    .toString())
                                                .substring(0, 1),
                                            style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: xi.primary))),
                                    title: (custom[i]['name'] ?? '').toString(),
                                    subtitle:
                                        '${custom[i]['api'] ?? ''} · ${custom[i]['baseURL'] ?? ''}',
                                    onTap: () => _channelSheet(custom[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        _addTile(context, '添加渠道',
                            () => _addChannelDialog(category: 'custom')),
                        TideSectionTitle('本地',
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                        if (local.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                            child: Text('还没有本地渠道（Ollama / LM Studio / vLLM）',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                          )
                        else
                          TideCard(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Column(
                              children: [
                                for (var i = 0; i < local.length; i++) ...[
                                  if (i > 0) _div(context),
                                  TideListTile(
                                    leading: TideIconCircle(
                                        child: Icon(Icons.computer_rounded,
                                            size: 16, color: xi.primary)),
                                    title: (local[i]['name'] ?? '').toString(),
                                    subtitle:
                                        '${local[i]['api'] ?? ''} · ${local[i]['baseURL'] ?? ''}',
                                    onTap: () => _channelSheet(local[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        _presetGrid(context, 'local', const [
                          (
                            'Ollama',
                            'openai-completions',
                            'http://127.0.0.1:11434/v1'
                          ),
                          (
                            'LM Studio',
                            'openai-completions',
                            'http://127.0.0.1:1234/v1'
                          ),
                          (
                            'vLLM',
                            'openai-completions',
                            'http://127.0.0.1:8000/v1'
                          ),
                        ]),
                        const SizedBox(height: 8),
                        _addTile(context, '添加本地模型',
                            () => _addChannelDialog(category: 'local')),
                      ],
                    ],
                  ),
      ),
    );
  }
}

class _OfflineModelForm extends StatefulWidget {
  final VoidCallback onSaved;
  const _OfflineModelForm({required this.onSaved});
  @override
  State<_OfflineModelForm> createState() => _OfflineModelFormState();
}

class _OfflineModelFormState extends State<_OfflineModelForm> {
  String _providerId = kModelProviders.first.id;
  final _base = TextEditingController(text: kModelProviders.first.baseUrl);
  final _model =
      TextEditingController(text: kModelProviders.first.defaultModel);
  final _key = TextEditingController();
  bool _busy = false;
  bool _advanced = false;
  String _effort = '';
  String _msg = '';
  List<ModelOption> _fetched = [];

  @override
  void initState() {
    super.initState();
    LocalModelStore.load().then((loaded) {
      if (!mounted || loaded == null) return;
      final c = loaded.$1;
      setState(() {
        _providerId = c.providerId;
        _base.text = c.baseUrl;
        _model.text = c.model;
        _key.text = c.apiKey;
        _effort = c.reasoningEffort;
        _msg = loaded.$2 ? '已保存到本机，等引擎连上自动同步' : '已保存并同步到引擎';
      });
    });
  }

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  ModelConfig _config() => ModelConfig(
      providerId: _providerId,
      baseUrl: _base.text.trim(),
      model: _model.text.trim(),
      apiKey: _key.text.trim(),
      reasoningEffort: _effort);

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _msg = '正在拉真实模型列表…';
    });
    final (models, msg) = await LocalModelStore.fetchModels(_config());
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (models.isNotEmpty) {
        _fetched = models;
        if (!models.any((m) => m.id == _model.text.trim()))
          _model.text = models.first.id;
        final cur = models.where((m) => m.id == _model.text.trim()).firstOrNull;
        if (_effort.isNotEmpty && !(cur?.efforts.contains(_effort) ?? false))
          _effort = '';
        _msg = '$msg，选一个保存';
      } else {
        _msg = msg;
      }
    });
  }

  Future<void> _save() async {
    final c = _config();
    final problems = c.validate();
    if (problems.isNotEmpty) {
      setState(() => _msg = problems.join('；'));
      return;
    }
    setState(() {
      _busy = true;
      _msg = '正在保存…';
    });
    try {
      await LocalModelStore.save(c);
      var synced = false;
      try {
        synced = await LocalModelStore.syncToEngineIfPending();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = synced ? '保存好了，也同步到引擎了' : '保存到本机了，引擎连上后自动同步';
      });
      if (synced) widget.onSaved();
    } catch (e) {
      if (mounted)
        setState(() {
          _busy = false;
          _msg = '没存成：$e';
        });
    }
  }

  Widget _capsule(String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          gradient:
              selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? Colors.transparent : xi.line),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? xi.onMine : xi.text)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final preset = providerOf(_providerId);
    ModelOption? curOpt;
    for (final m in (_fetched.isNotEmpty ? _fetched : preset.models)) {
      if (m.id == _model.text.trim()) curOpt = m;
    }
    return TideCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('选模型',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('选一家、填你的钥匙，一步保存。钥匙只加密存在这台手机。',
          style: TextStyle(fontSize: 12, color: xi.muted)),
      const SizedBox(height: 14),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final p in kModelProviders)
          _capsule(p.name, p.id == _providerId, () {
            setState(() {
              _providerId = p.id;
              _base.text = p.baseUrl;
              _model.text = p.defaultModel;
              _fetched = [];
              _effort = '';
              if (p.id == 'custom') _advanced = true;
            });
          }),
      ]),
      const SizedBox(height: 14),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
            color: xi.soft, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          Icon(Icons.auto_awesome_rounded, size: 18, color: xi.primary),
          const SizedBox(width: 8),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                    _model.text.isEmpty
                        ? '自定义模型'
                        : (curOpt?.displayName ?? _model.text.trim()),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                if (_model.text.isNotEmpty)
                  Text(_model.text.trim(),
                      style: TextStyle(fontSize: 11, color: xi.muted)),
              ])),
          Text(preset.name, style: TextStyle(fontSize: 12, color: xi.muted)),
        ]),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final m in (_fetched.isNotEmpty ? _fetched : preset.models))
          _capsule(
              m.displayName,
              m.id == _model.text.trim(),
              () => setState(() {
                    _model.text = m.id;
                    if (_effort.isNotEmpty && !m.efforts.contains(_effort))
                      _effort = '';
                  })),
      ]),
      if (preset.models.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                _fetched.isNotEmpty
                    ? '上面是你钥匙能用的真实模型'
                    : '预置真实模型，填钥匙点测试连接拉你能用的列表',
                style: TextStyle(fontSize: 11, color: xi.muted))),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
            child: TextField(
                controller: _key,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: '你自己的钥匙', hintText: '粘贴 API Key'))),
        if (preset.keyUrl.isNotEmpty) ...[
          const SizedBox(width: 10),
          _capsule('去拿钥匙 ↗', false, () => XiAudio.openUrl(preset.keyUrl)),
        ],
      ]),
      const SizedBox(height: 14),
      Text('思考深度', style: TextStyle(fontSize: 12, color: xi.muted)),
      if (curOpt == null || curOpt.efforts.isEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('这家没返回这个模型的档位，只跟随默认，不乱猜',
                style: TextStyle(fontSize: 11, color: xi.muted))),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in effortChoicesForOption(curOpt))
          _capsule(e.$2, e.$1 == _effort, () => setState(() => _effort = e.$1)),
      ]),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => setState(() => _advanced = !_advanced),
          child: Text(_advanced ? '收起高级设置' : '高级设置（接口地址 / 模型名）'),
        ),
      ),
      if (_advanced) ...[
        TextField(
            controller: _base,
            decoration: const InputDecoration(labelText: '接口地址')),
        const SizedBox(height: 10),
        TextField(
            controller: _model,
            decoration: const InputDecoration(labelText: '模型名')),
      ],
      if (_msg.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_msg, style: TextStyle(color: xi.muted))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(
            child: OutlinedButton(
                onPressed: _busy ? null : _test, child: const Text('测试连接'))),
        const SizedBox(width: 10),
        Expanded(
            child: FilledButton(
                onPressed: _busy ? null : _save, child: const Text('保存'))),
      ]),
    ]));
  }
}
