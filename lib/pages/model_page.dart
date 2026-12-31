import 'dart:async';
import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../api/model_provider.dart';
import '../api/local_model_store.dart';
import '../api/key_status.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'account_page.dart';

/// 模型页：上方一步选模型，高级区折叠更多服务与登录。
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
  // 高级区与顶部选模型重复，默认折叠成一个入口，展开后功能全在。
  bool _channelsExpanded = false;
  final _formKey = GlobalKey<_OfflineModelFormState>();
  final _scroll = ScrollController();
  ModelConfig? _localConfig; // 本机已存配置（钥匙单一来源）

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    _scroll.dispose();
    super.dispose();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    // 刚连上而本页还停在离线配模型：自动拉引擎模型列表。
    if (EngineStatus.I.isConnected && _error.isNotEmpty && !_fetching) {
      _load();
    }
  }

  /// 高级区点一家主服务：回到顶部表单选它，不再开第二套填钥匙。
  void _focusFormProvider(String providerId) {
    _formKey.currentState?.selectProvider(providerId);
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
    }
  }

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _load();
  }

  bool _fetching = false;

  Future<void> _load() async {
    if (_fetching) return;
    _fetching = true;
    try {
      await _loadInner();
    } finally {
      _fetching = false;
    }
  }

  Future<void> _loadInner() async {
    final local = await LocalModelStore.load();
    if (mounted && local != null) _localConfig = local.$1;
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
    return modelDisplayName(model, providerId: provider);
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
    List<String> effortIds = const [];
    String defaultEffort = '';
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() != provider) continue;
      for (final m in (g['models'] as List? ?? const [])) {
        if (m is Map && (m['id'] ?? '').toString() == model) {
          final r = m['reasoning'];
          if (r is Map) {
            defaultEffort = (r['defaultEffort'] ?? '').toString();
            if (r['efforts'] is List) {
              effortIds = (r['efforts'] as List)
                  .whereType<Map>()
                  .map((e) => (e['id'] ?? '').toString())
                  .where((e) => e.isNotEmpty)
                  .toList();
            }
          }
        }
      }
    }
    final choices =
        engineEffortChoices(effortIds, defaultEffort: defaultEffort);
    if (choices.isEmpty) return '';
    // 高亮上次选的（默认里存的），没有就高亮跟随默认，不冒充已选档位。
    final saved = (_default['provider'] ?? '').toString() == provider &&
            (_default['model'] ?? '').toString() == model
        ? (_default['reasoningEffort'] ?? '').toString()
        : '';
    final current = choices.any((e) => e.$1 == saved) ? saved : '';
    final picked = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        title: const Text('想多久'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in choices)
              ListTile(
                dense: true,
                title: Text(e.$2),
                trailing: e.$1 == current
                    ? Icon(Icons.check_rounded, size: 18, color: ctx.xi.primary)
                    : null,
                onTap: () => Navigator.pop(ctx, e.$1),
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
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没换成，还用原来的：$e')));
      }
      await _load(); // 回滚显示：以引擎实际当前为准
      return;
    }
    var defaultSaved = true;
    if (alsoDefault || _default['rememberLastSelection'] != true) {
      try {
        await XiApi.I.channelDefault({
          'provider': provider,
          'model': model,
          'reasoningEffort': effort,
        });
      } catch (e) {
        defaultSaved = false;
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('当前聊天换好了，但固定默认没存上：$e')));
        }
      }
    }
    if (defaultSaved && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('换好了')));
    }
    await _load();
  }

  Widget _effortChip(
      BuildContext context, String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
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

  Widget _modelCard(BuildContext context, String provider,
      Map<String, dynamic> m, bool selected, VoidCallback onTap) {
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
                  child: Text(_modelLabel(provider, (m['id'] ?? '').toString()),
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
          .showSnackBar(const SnackBar(content: Text('还没有可用模型，先在上面选一家填钥匙')));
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
          // 只认引擎给的档位，不无条件补「不想思考」
          final effortChoices = engineEffortChoices(efforts,
              defaultEffort: _findEffortDefault(selProvider, selModel) ?? '');
          selEffort = resolveEffort(
            choices: [for (final e in effortChoices) e.$1],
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
                                        final ms =
                                            (x['models'] as List? ?? const [])
                                                .whereType<Map>()
                                                .map((e) =>
                                                    (e['id'] ?? '').toString())
                                                .toList();
                                        selModel = ms.contains(curM) &&
                                                curP == selProvider
                                            ? curM
                                            : (ms.isNotEmpty ? ms.first : '');
                                        selEffort = (_default['provider'] ?? '')
                                                    .toString() ==
                                                selProvider
                                            ? (_default['reasoningEffort'] ??
                                                    '')
                                                .toString()
                                            : '';
                                      })),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (models.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text('这家还没有可用模型',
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
                                selProvider,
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
                      GridView.count(
                        crossAxisCount: 3,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 2.9,
                        children: [
                          for (final e in effortChoices)
                            _effortChip(ctx, e.$2, e.$1 == selEffort,
                                () => setS(() => selEffort = e.$1)),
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
    final prev = _default['rememberLastSelection'] == true;
    if (prev == remember) return;
    setState(() => _default = {..._default, 'rememberLastSelection': remember});
    try {
      await XiApi.I.channelDefault({'rememberLastSelection': remember});
    } catch (e) {
      if (mounted) {
        setState(() => _default = {..._default, 'rememberLastSelection': prev});
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成，还是原来的：$e')));
      }
    }
  }

  /// 高级区添加/改服务：预置只读 model_provider.dart 那一份清单。
  Future<void> _addChannelDialog({
    required String category,
    Map<String, dynamic>? channel,
    ModelProviderPreset? preset,
  }) async {
    final nameCtl = TextEditingController(
        text: (channel?['name'] ?? preset?.label ?? '').toString());
    var api = (channel?['api'] ?? preset?.channelApi ?? '').toString();
    if (api.isEmpty) api = 'openai-completions';
    final baseCtl = TextEditingController(
        text: (channel?['baseURL'] ?? preset?.engineBaseUrl ?? '').toString());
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
              final ids = modelsCtl.text
                  .split(RegExp(r'[\n,，、]+'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
              await XiApi.I.channelAdd({
                'id': channel?['id']?.toString() ?? '',
                'category': category,
                'name': nameCtl.text.trim(),
                'api': api,
                'baseURL': baseCtl.text.trim(),
                'apiKey': keyCtl.text.trim(),
                // 已知模型带真实名与真实档位，不被这次保存冲掉
                'models': [for (final id in ids) channelModelMeta(id)],
              });
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(channel == null ? '加好了' : '存好了')));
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
            title: Text(channel != null
                ? '改一下'
                : (category == 'local' ? '添加本地模型' : '添加服务')),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(category == 'local' ? '点一下自动填好' : '常见服务（点一下自动填好）',
                        style: TextStyle(fontSize: 11, color: ctx.xi.muted)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in (category == 'local'
                            ? kLocalChannelPresets
                            : kCommonChannelPresets))
                          ActionChip(
                            label: Text(p.label),
                            onPressed: () {
                              nameCtl.text = p.label;
                              baseCtl.text = p.engineBaseUrl;
                              api = p.channelApi;
                              setS(() {});
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                        controller: nameCtl,
                        decoration: const InputDecoration(hintText: '名字')),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: api,
                      // 大字号下不自适应宽度会溢出黄黑条（真机已现）
                      isExpanded: true,
                      decoration: const InputDecoration(hintText: '类型'),
                      items: const [
                        DropdownMenuItem(
                            value: 'openai-completions',
                            child: Text('OpenAI 兼容（常用）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'anthropic-messages',
                            child: Text('Anthropic 兼容',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'openai-responses',
                            child: Text('OpenAI Responses 兼容',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'google-generative-ai',
                            child: Text('Gemini（Google）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setS(() => api = v ?? api),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: baseCtl,
                      decoration: const InputDecoration(
                          hintText: '服务地址（如 https://api.openai.com/v1）'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyCtl,
                      obscureText: true,
                      decoration: InputDecoration(
                          hintText:
                              category == 'local' ? '钥匙（本地一般不用填）' : '你自己的钥匙'),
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
        content: Text('它和它的钥匙会一起删掉，不影响别的。',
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
      await LocalModelStore.clearChannelId((c['id'] ?? '').toString());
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
              Text(c['keyConfigured'] == true ? '钥匙已填好' : '还没填钥匙',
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
                    title: _modelLabel((c['id'] ?? '').toString(), m),
                    subtitle: _isCurrent((c['id'] ?? '').toString(), m)
                        ? '当前聊天在用'
                        : (_modelLabel((c['id'] ?? '').toString(), m) != m
                            ? m
                            : null),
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
                      label: '改一下',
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
                            label: '就这样',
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
                      Text('这个登录方式暂时没走通，可以改在上方选一家填钥匙。',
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

  Widget _presetGrid(BuildContext context, List<ModelProviderPreset> presets,
      void Function(ModelProviderPreset) onTap) {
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
            onTap: () => onTap(p),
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
                    child: Text(p.label.substring(0, 1),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: xi.primary)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(p.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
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
    final fixed = _default['rememberLastSelection'] != true;
    final cur = _current;
    final headline = modelHeadline(
      fixed: fixed,
      defaultProvider: (_default['provider'] ?? '').toString(),
      defaultModel: (_default['model'] ?? '').toString(),
      currentProvider:
          (cur?['provider'] ?? cur?['providerId'] ?? '').toString(),
      currentModel:
          (cur?['model'] ?? cur?['modelId'] ?? cur?['id'] ?? '').toString(),
    );
    final deepSeekReady = _localConfig?.providerId == 'deepseek' &&
        (_localConfig?.apiKey.trim().isNotEmpty ?? false);
    // 订阅入口只在引擎真的提供了登录流程时才显示，不摆伪入口
    final subRows = _flows.where((f) {
      final k = (f['key'] ?? '').toString();
      return k.contains('openai-codex') || k.contains('anthropic');
    }).map((f) {
      final key = (f['key'] ?? '').toString();
      final nm = key.contains('openai-codex') ? 'ChatGPT（订阅）' : 'Claude（订阅）';
      return (nm, key, '');
    }).toList();

    // 已拉到过模型列表后，保存触发的重载/失败不顶掉整页：
    // 高级入口和滚动位置都在，列表在后台刷新。
    final hasData = _groups.isNotEmpty || _channels.isNotEmpty;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('模型')),
        body: _loading && !hasData
            ? ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                    Row(children: [
                      TideCapsuleTag(
                          EngineStatus.I.isChecking
                              ? '确认中 · 本机配置'
                              : EngineStatus.I.label(offlineSuffix: '本机配置'),
                          filled: EngineStatus.I.isConnected,
                          icon: EngineStatus.I.isConnected
                              ? Icons.cloud_done_outlined
                              : Icons.cloud_off_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(
                              EngineStatus.I.isConnected
                                  ? '已连接，正在拉模型列表，可以先在这里配模型。'
                                  : '正在确认引擎连接，可以先在这里配模型。',
                              style: TextStyle(fontSize: 12, color: xi.muted))),
                    ]),
                    const SizedBox(height: 14),
                    _OfflineModelForm(key: _formKey, onSaved: _load),
                  ])
            : _error.isNotEmpty && !hasData
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                        Text(
                            EngineStatus.I.isConnected
                                ? '已连接，但模型列表刚才没拉到，下面是本机配置。$_error'
                                : _error,
                            style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 14),
                        _OfflineModelForm(key: _formKey, onSaved: _load),
                        const SizedBox(height: 12),
                        TidePillButton(
                            label: '重试连接', small: true, onTap: _load),
                      ])
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      Text('模型',
                          style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              color: xi.text)),
                      const SizedBox(height: 4),
                      Text('选一家、填你的钥匙，保存就能聊',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                      const SizedBox(height: 12),
                      _OfflineModelForm(key: _formKey, onSaved: _load),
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
                                    gradient: !fixed
                                        ? LinearGradient(
                                            colors: [xi.primary, xi.accent])
                                        : null,
                                    color: !fixed ? null : Colors.transparent,
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                  child: Text('沿用上次',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: !fixed
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: !fixed ? xi.onMine : xi.text)),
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
                        child: TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.diamond_outlined,
                                  size: 16, color: xi.primary)),
                          title: headline.model.isEmpty
                              ? '还没选模型'
                              : _modelLabel(headline.provider, headline.model),
                          subtitle: headline.subtitle,
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: _pickAnyModel,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
                        child: Text('新对话用哪个模型，在这里定',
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
                          title: '高级：更多服务与登录',
                          subtitle: '官方 / 订阅 / 常用服务 / 自定义 / 本地',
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
                                    subtitle: (deepSeekReady ||
                                            c['keyConfigured'] == true)
                                        ? '已填好（在上方选模型里）'
                                        : '点一下去上方填钥匙',
                                    trailing: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: (deepSeekReady ||
                                                c['keyConfigured'] == true)
                                            ? xi.accent
                                            : xi.muted,
                                      ),
                                    ),
                                    onTap: () => _focusFormProvider('deepseek'),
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
                          child: Text('上方没有的服务在这里添加',
                              style: TextStyle(fontSize: 11, color: xi.muted)),
                        ),
                        _presetGrid(context, kCommonChannelPresets, (p) {
                          if (isMainFormProvider(p.id)) {
                            _focusFormProvider(p.id);
                          } else {
                            _addChannelDialog(category: 'custom', preset: p);
                          }
                        }),
                        TideSectionTitle('自定义',
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                        if (custom.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                            child: Text('还没有自己添加的服务',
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
                                    subtitle: custom[i]['keyConfigured'] == true
                                        ? '钥匙已填好'
                                        : '还没填钥匙',
                                    onTap: () => _channelSheet(custom[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        _addTile(context, '添加服务',
                            () => _addChannelDialog(category: 'custom')),
                        TideSectionTitle('本地',
                            padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                        if (local.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                            child: Text('还没有本地模型（Ollama / LM Studio / vLLM）',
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
                                    subtitle: '本地运行',
                                    onTap: () => _channelSheet(local[i]),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        _presetGrid(
                            context,
                            kLocalChannelPresets,
                            (p) => _addChannelDialog(
                                category: 'local', preset: p)),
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
  const _OfflineModelForm({super.key, required this.onSaved});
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
  ModelConfig? _loaded; // 本机已存的那套，钥匙只属于它那家

  /// 选一家：切回已存的那家恢复它的钥匙/模型，切到别家不串钥匙。
  void selectProvider(String providerId) {
    if (!mounted) return;
    final p = providerOf(providerId);
    setState(() {
      _providerId = p.id;
      _fetched = [];
      if (_loaded != null && _loaded!.providerId == p.id) {
        _base.text = _loaded!.baseUrl;
        _model.text = _loaded!.model;
        _key.text = _loaded!.apiKey;
        _effort = _loaded!.reasoningEffort;
      } else {
        _base.text = p.baseUrl;
        _model.text = p.defaultModel;
        _key.text = '';
        _effort = '';
      }
      if (p.id == 'custom') _advanced = true;
    });
  }

  @override
  void initState() {
    super.initState();
    LocalModelStore.load().then((loaded) {
      if (!mounted || loaded == null) return;
      final c = loaded.$1;
      setState(() {
        _loaded = c;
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

  ModelConfig _config() {
    final preset = providerOf(_providerId);
    ModelOption? cur;
    for (final m in (_fetched.isNotEmpty ? _fetched : preset.models)) {
      if (m.id == _model.text.trim()) cur = m;
    }
    final sameLoaded = _loaded != null &&
        _loaded!.providerId == _providerId &&
        sameBaseUrl(_loaded!.baseUrl, _base.text.trim());
    return ModelConfig(
      providerId: _providerId,
      baseUrl: _base.text.trim(),
      model: _model.text.trim(),
      apiKey: _key.text.trim(),
      reasoningEffort: _effort,
      // 同一家同地址反复保存复用已同步的那个，不堆新的
      channelId: sameLoaded ? _loaded!.channelId : '',
      modelDisplayName: cur?.displayName ??
          (sameLoaded && _loaded!.model == _model.text.trim()
              ? _loaded!.modelDisplayName
              : ''),
      efforts: cur?.efforts ??
          (sameLoaded && _loaded!.model == _model.text.trim()
              ? _loaded!.efforts
              : const []),
      defaultEffort: cur?.defaultEffort ??
          (sameLoaded && _loaded!.model == _model.text.trim()
              ? _loaded!.defaultEffort
              : ''),
    );
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _msg = '正在看看这把钥匙能用哪些模型…';
    });
    final (models, msg) = await LocalModelStore.fetchModels(_config());
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (models.isNotEmpty) {
        _fetched = models;
        final applied = applyFetchedModels(
            currentModel: _model.text, currentEffort: _effort, fetched: models);
        _model.text = applied.model;
        _effort = applied.effort;
        _msg = applied.message;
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
      final (synced, syncMsg) = await LocalModelStore.syncToEngineDetailed();
      if (!mounted) return;
      final reloaded = await LocalModelStore.load();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (reloaded != null) _loaded = reloaded.$1;
        _msg = synced
            ? '保存好了，可以开始聊了'
            : (XiApi.I.loggedIn
                ? '保存到本机了，但$syncMsg，稍后会自动重试'
                : '保存到本机了，引擎连上后自动同步');
      });
      KeyStatus.I.reportSaved(pendingSync: !synced);
      if (synced) widget.onSaved();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = '没存成：$e';
        });
      }
    }
  }

  Widget _capsule(String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          gradient:
              selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? Colors.transparent : xi.line),
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? xi.onMine : xi.text)),
      ),
    );
  }

  /// 等宽网格：胶囊大小一致、换行整齐，不再长短不一乱排。
  Widget _capsuleGrid(List<Widget> children,
      {int columns = 3, double aspect = 3.2}) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      final slice = children.skip(i).take(columns).toList();
      rows.add(Row(children: [
        for (var j = 0; j < columns; j++) ...[
          if (j > 0) const SizedBox(width: 8),
          Expanded(
              child: j < slice.length
                  ? SizedBox(height: 40, child: slice[j])
                  : const SizedBox(height: 40)),
        ],
      ]));
      if (i + columns < children.length) rows.add(const SizedBox(height: 8));
    }
    return Column(children: rows);
  }

  /// 思考深度：一排分段控件，等宽一段，不换行。
  Widget _effortSegmented(ModelOption? curOpt) {
    final xi = context.xi;
    final choices = effortChoicesForOption(curOpt);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
          color: xi.soft, borderRadius: BorderRadius.circular(999)),
      child: Row(children: [
        for (final e in choices)
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _effort = e.$1),
              child: Container(
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: e.$1 == _effort
                      ? LinearGradient(colors: [xi.primary, xi.accent])
                      : null,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                    e.$2
                        .replaceFirst('跟随默认', '默认')
                        .replaceAll('（', '·')
                        .replaceAll('）', ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            e.$1 == _effort ? FontWeight.w700 : FontWeight.w400,
                        color: e.$1 == _effort ? xi.onMine : xi.muted)),
              ),
            ),
          ),
      ]),
    );
  }

  /// 模型选择底部弹层：模型卡片列表，深色科技玻璃。
  Future<void> _pickModelSheet(List<ModelOption> models) async {
    final xi = context.xi;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: BoxDecoration(
          color: xi.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: xi.line),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: xi.line, borderRadius: BorderRadius.circular(999))),
          const SizedBox(height: 14),
          Row(children: [
            const Text('选择模型',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('${models.length} 个',
                style: TextStyle(fontSize: 12, color: xi.muted)),
          ]),
          const SizedBox(height: 12),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: models.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final m = models[i];
                final selected = m.id == _model.text.trim();
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _model.text = m.id;
                      if (_effort.isNotEmpty && !m.efforts.contains(_effort)) {
                        _effort = '';
                      }
                    });
                    Navigator.pop(ctx);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: xi.soft,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: selected ? xi.primary : xi.line,
                          width: selected ? 1.5 : 1),
                    ),
                    child: Row(children: [
                      Icon(Icons.auto_awesome_rounded,
                          size: 18, color: selected ? xi.primary : xi.muted),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(m.displayName,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            Text(m.id,
                                style:
                                    TextStyle(fontSize: 11, color: xi.muted)),
                          ])),
                      if (selected)
                        Icon(Icons.check_circle_rounded,
                            size: 20, color: xi.accent),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]),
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
      _capsuleGrid([
        for (final p in kModelProviders)
          _capsule(p.name, p.id == _providerId, () => selectProvider(p.id)),
      ], columns: 2, aspect: 3.8),
      const SizedBox(height: 14),
      GestureDetector(
        onTap: () =>
            _pickModelSheet(_fetched.isNotEmpty ? _fetched : preset.models),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
              color: xi.soft,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: xi.line)),
          child: Row(children: [
            Icon(Icons.auto_awesome_rounded, size: 18, color: xi.primary),
            const SizedBox(width: 10),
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
            Text('换模型', style: TextStyle(fontSize: 12, color: xi.primary)),
            Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: xi.muted),
          ]),
        ),
      ),
      if (preset.models.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                _fetched.isNotEmpty
                    ? '点上面卡片换模型，都是你钥匙能用的真实模型'
                    : '预置真实模型，填钥匙点测试连接拉你能用的列表',
                style: TextStyle(fontSize: 11, color: xi.muted))),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
            child: TextField(
                controller: _key,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: '你自己的钥匙', hintText: '粘贴钥匙'))),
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
      _effortSegmented(curOpt),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => setState(() => _advanced = !_advanced),
          child: Text(_advanced ? '收起高级设置' : '高级设置'),
        ),
      ),
      if (_advanced) ...[
        TextField(
            controller: _base,
            decoration: const InputDecoration(labelText: '服务地址')),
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
