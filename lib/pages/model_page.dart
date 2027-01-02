import '../widgets/tr_text.dart';
import '../chat/model_error.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../api/model_provider.dart';
import '../api/local_model_store.dart';
import '../api/secure_config_error.dart';
import '../api/key_status.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import 'account_page.dart';
import 'role_model_ui.dart';

/// 模型页分工（小白一眼懂）：
/// - 顶部「现在用的模型」汇总卡：现在用哪个、思考等级（全应用只在这里调）、
///   沿用上次/固定默认、固定默认是哪个。
/// - 下面服务列表：点一家进单独设置页，只填钥匙、去拿钥匙、测试连接、保存，
///   不设思考等级。列表显示已配置/未配置。
class ModelPage extends StatefulWidget {
  const ModelPage({super.key});

  @override
  State<ModelPage> createState() => _ModelPageState();
}

class _ModelPageState extends State<ModelPage> {
  bool _loading = true;
  // 连接级错误（还没登录/引擎没连上）；单段接口失败走 _sectionErrors，
  // 不再整页报死、也不吞掉装没事。
  String _error = '';
  final Map<String, String> _sectionErrors = {};
  List<Map<String, dynamic>> _groups = const [];
  List<Map<String, dynamic>> _channels = const [];
  List<Map<String, dynamic>> _flows = const [];
  Map<String, dynamic> _default = const {};
  Map<String, dynamic>? _current;
  bool _effortBusy = false;
  ModelConfig? _localConfig; // 本机已存配置（钥匙单一来源）
  bool _localPendingSync = false;
  bool _currentKnown = false; // 当前模型真读到了才算确认
  bool _currentNoSession = false; // 还没建聊天：汇总卡显示固定默认，不报错
  bool _summaryKnown = false; // 服务清单/默认真读到了才算确认
  bool? _accountSignedIn; // null=还没确认

  bool _needsRefresh = false; // 引擎离线过：已显示数据可能过期，重连要自刷
  bool _fetching = false;
  bool _reloadQueued = false; // 加载中又来重拉（保存/钥匙边沿）：排队补拉不吞掉
  bool _aligningKey = false; // 本页自己触发的 KeyStatus 对齐中
  int _loadGen = 0; // 旧一轮结果不许写进新一轮
  final _staleRetry = StaleRetry();
  KeyState _lastKeyState = KeyStatus.I.state;
  int _lastKeyRevision = KeyStatus.I.revision;

  /// 引擎侧还有没确认到的部分（连接错误/单段失败/从没读到）。
  /// 边沿重拉认它，不再只认整页 _error——以前单段失败被吞、
  /// _error 为空，引擎连上/钥匙同步好也没人重拉，状态一直过期。
  bool get _stale =>
      _needsRefresh ||
      _error.isNotEmpty ||
      _sectionErrors.isNotEmpty ||
      !_currentKnown ||
      !_summaryKnown;

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    KeyStatus.I.removeListener(_onKeyStatus);
    super.dispose();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    if (!EngineStatus.I.isConnected) _needsRefresh = true;
    setState(() {});
    // 引擎连上且本页还有没确认到的部分就自刷；加载中途连上的，
    // 由 _load 收尾的 StaleRetry 兜（每连接代次最多补一次，不锤引擎）。
    if (EngineStatus.I.isConnected && _stale && !_fetching) {
      _load();
    }
  }

  void _onKeyStatus() {
    if (!mounted) return;
    final prev = _lastKeyState;
    final prevRevision = _lastKeyRevision;
    _lastKeyState = KeyStatus.I.state;
    _lastKeyRevision = KeyStatus.I.revision;
    // 同步中/失败原因实时显示。
    setState(() {});
    if (KeyStatus.I.syncing) return;
    if (_aligningKey) {
      // 本页对齐触发的同步刚落地：并行拉的服务/当前可能是同步前的，
      // 排队补拉一轮对齐，变「已配置」不用退出重进。自动修复
      // （本机记着已同步、引擎里没钥匙）时 _localPendingSync 是
      // false，但状态会经 pendingSync（同步中）到 ok，照样补拉；
      // 纯回读确认（unknown→ok、没真同步）快照本就是真的，不重拉。
      if (KeyStatus.I.state == KeyState.ok && prev == KeyState.pendingSync) {
        _reloadQueued = true;
      }
      return;
    }
    // 同状态但钥匙版本变了（换了一把）也要自刷；版本没变才是文案变化。
    if (prev == KeyStatus.I.state && prevRevision == KeyStatus.I.revision) {
      return;
    }
    // 同步失败已在页面明说，不靠边沿自动重试（会循环重试同步）。
    if (KeyStatus.I.state == KeyState.pendingSync &&
        KeyStatus.I.syncError.isNotEmpty) {
      return;
    }
    // 别处存/删了钥匙：本页已配置状态已过期，自刷对齐。
    if (_fetching) {
      _reloadQueued = true;
    } else {
      _load();
    }
  }

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    KeyStatus.I.addListener(_onKeyStatus);
    _load();
  }

  Future<void> _load({bool autoRetry = false}) async {
    if (_fetching) {
      _reloadQueued = true;
      return;
    }
    _fetching = true;
    try {
      await _loadInner();
    } finally {
      _fetching = false;
    }
    if (!mounted) return;
    if (_reloadQueued) {
      _reloadQueued = false;
      await _load();
    } else if (_stale && !autoRetry && _staleRetry.claim()) {
      // 加载中途引擎连上、旧请求又失败：边沿已被 _fetching 挡掉，
      // 收尾补一次。autoRetry 再失败就停：单段 401 会把状态打离线、
      // 其它段成功又打回已连接，epoch 每轮都涨，只靠 claim 会循环锤。
      await _load(autoRetry: true);
    }
  }

  /// 单段拉取：成败只影响这一段，哪段先回哪段先显示。
  Future<void> _section<T>(int gen, String key, Future<T> Function() fetch,
      void Function(T) apply) async {
    try {
      final v = await fetch();
      if (!mounted || gen != _loadGen) return;
      setState(() {
        apply(v);
        _sectionErrors.remove(key);
      });
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() => _sectionErrors[key] = humanErrorText(e, layer: '钥匙'));
    }
  }

  static List<Map<String, dynamic>> _mapList(Object? raw) =>
      (raw as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  Future<void> _loadInner() async {
    final gen = ++_loadGen;
    // 本机配置先即时显示（已配置/待同步按本机记的），引擎数据后台对齐。
    // 以前赋值不 setState，要等 ensure+同步+五段全跑完才露出来。
    (ModelConfig, bool)? local;
    String? localError;
    try {
      local = await LocalModelStore.load();
    } on SecureConfigException catch (e) {
      // 加密配置读坏明说，页面照常能点一家重新填钥匙保存恢复
      localError = e.message;
    }
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _localConfig = local?.$1;
      _localPendingSync = local?.$2 ?? false;
      _loading = true;
      if (localError != null) _error = localError;
    });
    // 已连上且已登录就跳过 ensure：它还会 restore+推人设+同步，
    // 每进一次模型页白等一轮。没连上才走它（超时先放行，
    // 它稍后连上会经 EngineStatus 边沿触发自刷）。
    if (!(XiApi.I.loggedIn && EngineStatus.I.isConnected)) {
      try {
        await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (!mounted || gen != _loadGen) return;
    }
    if (!XiApi.I.loggedIn) {
      setState(() {
        _currentKnown = false;
        _summaryKnown = false;
        _accountSignedIn = null;
        _sectionErrors.clear();
        _loading = false;
        _error = localError ??
            (XiApi.isLocalEngine
                ? '本机引擎还没连上，可以先点一家填钥匙，保存后连上会自动同步。'
                : '远程引擎还没连接，可以先点一家填钥匙。');
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = localError ?? '';
      _needsRefresh = false;
    });
    // 钥匙对齐与五段互不依赖，全部并行、各自落地：
    // 以前 ensure→同步→models→current→channels→flows→account
    // 一段等一段，慢接口（15 秒超时）把整页拖住，前段失败后段不拉。
    // 同步若改了引擎侧状态，KeyStatus 边沿会排队补拉一轮对齐。
    _aligningKey = true;
    final alignKey = () async {
      try {
        // 走 KeyStatus 统一同步：成了通知横幅消失、失败留原因可重试。
        await KeyStatus.I.refresh();
      } catch (_) {}
      // 同步后回读本机：_localPendingSync 和 channelId 以最新为准。
      try {
        final syncedLocal = await LocalModelStore.load();
        if (mounted && gen == _loadGen) {
          setState(() {
            _localConfig = syncedLocal?.$1;
            _localPendingSync = syncedLocal?.$2 ?? false;
          });
        }
      } on SecureConfigException catch (e) {
        if (mounted && gen == _loadGen) setState(() => _error = e.message);
      }
    }()
        .whenComplete(() => _aligningKey = false);
    await Future.wait([
      alignKey,
      _section(gen, 'models', () => XiApi.I.models(force: true), (j) {
        _groups = _mapList(j['groups']);
      }),
      _section(gen, 'current', XiApi.I.currentModel, (cur) {
        final sel = cur['selected'];
        _current = sel is Map ? Map<String, dynamic>.from(sel) : null;
        _currentNoSession = cur['noSession'] == true;
        _currentKnown = true;
      }),
      _section(gen, 'channels', () => XiApi.I.channels(force: true), (ch) {
        _channels = _mapList(ch['channels']);
        _default = ch['default'] is Map
            ? Map<String, dynamic>.from(ch['default'] as Map)
            : const {};
        _summaryKnown = true;
      }),
      _section(gen, 'flows', XiApi.I.channelAuthFlows, (fl) {
        _flows = _mapList(fl['flows']);
      }),
      _section(gen, 'account', () => XiApi.I.account(force: true), (acc) {
        final st = acc['state'];
        final status = st is Map ? (st['status'] ?? '').toString() : '';
        _accountSignedIn = const {
          'credential-stored',
          'signed-in',
          'authenticated'
        }.contains(status);
      }),
    ]);
    if (mounted && gen == _loadGen) {
      setState(() => _loading = false);
    }
  }

  // ---------- 当前 / 默认 / 思考等级解析 ----------

  String get _curP =>
      (_current?['provider'] ?? _current?['providerId'] ?? '').toString();
  String get _curM =>
      (_current?['model'] ?? _current?['modelId'] ?? _current?['id'] ?? '')
          .toString();
  String get _defP => (_default['provider'] ?? '').toString();
  String get _defM => (_default['model'] ?? '').toString();
  bool get _fixed => _default['rememberLastSelection'] != true;

  /// 服务显示名：渠道/分组里用户起的名字优先，内部 id 绝不露出。
  String _providerLabel(String id) {
    for (final c in _channels) {
      if ((c['id'] ?? '').toString() == id) {
        return channelDisplayName(
            name: (c['name'] ?? '').toString(),
            id: id,
            category: (c['category'] ?? '').toString());
      }
    }
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() == id) {
        return channelDisplayName(name: (g['name'] ?? '').toString(), id: id);
      }
    }
    return providerDisplayName(id);
  }

  String _modelLabel(String provider, String model) {
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() == provider) {
        for (final m in (g['models'] as List? ?? const [])) {
          if (m is Map && (m['id'] ?? '').toString() == model) {
            final name = (m['name'] ?? '').toString().trim();
            // 目录给的 name 有时就是原始 id（DeepSeek-V4.1-Flash），
            // 美化后再显示；带空格的真实名原样。
            if (name.isNotEmpty) {
              return name.contains(' ') ? name : friendlyModelName(name);
            }
          }
        }
      }
    }
    return modelDisplayName(model, providerId: provider);
  }

  Map<String, dynamic>? _groupModel(String provider, String model) {
    for (final g in _groups) {
      if ((g['id'] ?? '').toString() != provider) continue;
      for (final m in (g['models'] as List? ?? const [])) {
        if (m is Map && (m['id'] ?? '').toString() == model) {
          return Map<String, dynamic>.from(m);
        }
      }
    }
    return null;
  }

  /// 模型真实档位：引擎目录（宿主声明）优先，离线时用预置真实档位兜底。
  /// 都没有 = 没说支持调，汇总卡明说不支持，不假装能调。
  List<String> _effortsFor(String provider, String model) {
    final m = _groupModel(provider, model);
    final r = m?['reasoning'];
    if (r is Map && r['efforts'] is List) {
      return (r['efforts'] as List)
          .whereType<Map>()
          .map((e) => (e['id'] ?? '').toString())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final opt = providerOf(provider).optionOf(model);
    if (opt != null) return opt.efforts;
    for (final p in kAllProviderPresets) {
      final hit = p.optionOf(model);
      if (hit != null) return hit.efforts;
    }
    if (_localConfig != null &&
        _localConfig!.model == model &&
        _localConfig!.efforts.isNotEmpty) {
      return _localConfig!.efforts;
    }
    return const [];
  }

  String _effortDefaultFor(String provider, String model) {
    final r = _groupModel(provider, model)?['reasoning'];
    if (r is Map) return (r['defaultEffort'] ?? '').toString();
    return providerOf(provider).optionOf(model)?.defaultEffort ?? '';
  }

  /// 存过的思考等级：当前会话选择 > 本机配置（同模型）> 固定默认记录。
  String get _storedEffort {
    final cur = (_current?['reasoningEffort'] ?? '').toString();
    if (cur.isNotEmpty) return cur;
    if (_localConfig != null &&
        _localConfig!.model == _curM &&
        _curM.isNotEmpty) {
      return _localConfig!.reasoningEffort;
    }
    return (_default['reasoningEffort'] ?? '').toString();
  }

  List<String> get _curEfforts => _effortsFor(_curP, _curM);

  /// 汇总卡显示的等级：存过的优先，没存过默认高（见 resolveSummaryEffort）。
  String get _summaryEffort => resolveSummaryEffort(
      stored: _storedEffort,
      efforts: _curEfforts,
      modelDefault: _effortDefaultFor(_curP, _curM));

  bool get _effortIsDefaultHigh =>
      _storedEffort.trim().isEmpty && _summaryEffort == 'high';

  /// 换模型时带过去的等级（当前档优先，没有就默认高/跟随默认）。
  String _effortForTarget(String provider, String model) =>
      effortForTargetModel(
          current: _summaryEffort,
          targetEfforts: _effortsFor(provider, model),
          targetDefault: _effortDefaultFor(provider, model));

  /// 改思考等级（全应用唯一入口）：先让当前会话生效，再存住，
  /// 本机配置同模型时一并更新，免得下次同步把等级改回去。
  Future<void> _setEffort(String effort) async {
    if (_effortBusy) return;
    if (_curP.isEmpty || _curM.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先选一个模型，再调思考等级')));
      return;
    }
    setState(() => _effortBusy = true);
    try {
      await XiApi.I.setModel(_curP, _curM, reasoningEffort: effort);
      var saved = true;
      try {
        await XiApi.I.channelDefault({'reasoningEffort': effort});
      } catch (_) {
        saved = false;
      }
      // 本机配置是同一个模型时同步存住（钥匙等其它字段不动）
      try {
        final loaded = await LocalModelStore.load();
        if (loaded != null && loaded.$1.model == _curM) {
          loaded.$1.reasoningEffort = effort;
          await LocalModelStore.save(loaded.$1, pendingSync: loaded.$2);
          _localConfig = loaded.$1;
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _default = {..._default, 'reasoningEffort': effort};
        if (_current != null) {
          _current = {..._current!, 'reasoningEffort': effort};
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saved
              ? '思考等级换成「${effortLabel(effort)}」了，下一条消息就按这个想'
              : '当前聊天换好了，但没存住，下次打开可能变回去')));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('没换成，还是原来的等级：${humanErrorText(e, layer: '钥匙')}')));
      }
    } finally {
      if (mounted) setState(() => _effortBusy = false);
    }
  }

  /// 只换模型（不设思考等级）：等级按当前档带过去，没有就默认高。
  Future<void> _pickModel(String provider, String model) async {
    final effort = _effortForTarget(provider, model);
    try {
      await XiApi.I.setModel(provider, model, reasoningEffort: effort);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('没换成，还用原来的：${humanErrorText(e, layer: '钥匙')}')));
      }
      await _load();
      return;
    }
    var defaultSaved = true;
    try {
      if (_fixed) {
        await XiApi.I.channelDefault({
          'provider': provider,
          'model': model,
          'reasoningEffort': effort,
        });
      } else {
        await XiApi.I.channelDefault({'reasoningEffort': effort});
      }
    } catch (e) {
      defaultSaved = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('当前聊天换好了，但默认没存上：${humanErrorText(e, layer: '钥匙')}')));
      }
    }
    if (defaultSaved && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('换好了')));
    }
    await _load();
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
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('没改成，还是原来的：${humanErrorText(e, layer: '钥匙')}')));
      }
    }
  }

  // ---------- 小部件 ----------

  Widget _chip(
      BuildContext context, String label, bool selected, VoidCallback? onTap) {
    return Xi3Pill(label,
        kind: selected ? Xi3PillKind.filled : Xi3PillKind.neutral,
        onTap: onTap);
  }

  Widget _modelCard(BuildContext context, String provider,
      Map<String, dynamic> m, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    final id = (m['id'] ?? '').toString();
    final hasReasoning = _effortsFor(provider, id).isNotEmpty;
    return Xi3Card(
        tier: selected ? Xi3Tier.selected : Xi3Tier.group,
        radius: 20,
        padding: const EdgeInsets.all(12),
        semanticLabel: _modelLabel(provider, id),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_modelLabel(provider, id),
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
            Text(hasReasoning ? '可调思考等级' : '不支持调思考等级',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: xi.muted)),
          ],
        ));
  }

  /// 换模型弹窗：只选模型，不设思考等级（等级在顶部汇总卡调）。
  Future<void> _pickAnyModel() async {
    if (_groups.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没有可用模型，先点下面一家填钥匙')));
      return;
    }
    String selProvider = _groups.any((g) => (g['id'] ?? '').toString() == _curP)
        ? _curP
        : (_groups.first['id'] ?? '').toString();
    String selModel = selProvider == _curP ? _curM : '';
    // 同名服务（如两个「自定义服务」）加序号区分，不露内部 id
    final labels = [
      for (final g in _groups) _providerLabel((g['id'] ?? '').toString())
    ];
    String labelOf(int i) {
      final total = labels.where((l) => l == labels[i]).length;
      if (total <= 1) return labels[i];
      final nth = labels.take(i + 1).where((l) => l == labels[i]).length;
      return '${labels[i]} $nth';
    }

    final ok = await showGlassSheet<bool>(
      context: context,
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
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('换现在用的模型',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 4),
                    Text(
                        _fixed
                            ? '这里只换模型。思考等级在模型页顶部卡片调；现在是固定默认，换了之后新对话也用这个。'
                            : '这里只换模型。思考等级在模型页顶部卡片调；新对话会沿用这次选的。',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (var i = 0; i < _groups.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _chip(
                                  ctx,
                                  labelOf(i),
                                  (_groups[i]['id'] ?? '').toString() ==
                                      selProvider,
                                  () => setS(() {
                                        selProvider =
                                            (_groups[i]['id'] ?? '').toString();
                                        selModel =
                                            selProvider == _curP ? _curM : '';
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
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        onPressed: selModel.isEmpty
                            ? null
                            : () => Navigator.pop(ctx, true),
                        child: const Text('换成这个模型'),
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
      await _pickModel(selProvider, selModel);
    }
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
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('登录没起来：${humanErrorText(e, layer: '钥匙')}')));
      }
      return;
    }
    final ctl = TextEditingController();
    ForegroundPoller? timer;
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
                timer?.dispose();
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
            // 去浏览器登录时暂停轮询，回前台立刻查一次。
            timer = ForegroundPoller(
                interval: const Duration(milliseconds: 1500), onTick: poll)
              ..start();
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
            if (raw.contains('Paste code') || raw.contains('paste')) {
              return '把页面上显示的登录码粘贴到这里';
            }
            if (raw.trim().isEmpty) return raw;
            return '按打开的页面提示继续';
          }

          String zhNotice(String raw) {
            final r = raw.toLowerCase();
            if (r.contains('open this page')) return '打开这个页面继续登录';
            if (r.contains('verification page') ||
                r.contains('enter this code')) {
              return '在验证页面输入下面的码完成登录';
            }
            if (r.contains('signing in')) return '正在登录…';
            if (r.contains('enter the code')) return '把下面这个码填到页面里';
            if (raw.trim().isEmpty) return raw;
            return '按打开的页面提示继续';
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
                                  child: Xi3Pill('打开登录页',
                                      kind: Xi3PillKind.outline,
                                      icon: Icons.open_in_new_rounded,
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
                          decoration: xi3Input(ctx, hint: '填这里'),
                        ),
                        const SizedBox(height: 6),
                        Xi3PrimaryButton(
                            label: '就这样',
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
                    timer?.dispose();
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
    timer?.dispose();
  }

  // ---------- 服务列表状态 ----------

  Map<String, dynamic>? _channelById(String id) {
    for (final c in _channels) {
      if ((c['id'] ?? '').toString() == id) return c;
    }
    return null;
  }

  /// 预置服务对应的已存渠道：本机配置记的 channelId 优先，
  /// 其次同名+同地址的旧渠道（旧数据兼容，不新建、不丢钥匙）。
  Map<String, dynamic>? _channelForPreset(ModelProviderPreset p) {
    // 已配置的优先：官方渠道没配钥匙时不能遮住同名已配置的自建
    // 渠道（钥匙同步走自建那条路时，清单里两条都在，以前先认
    // 官方未配置那条，界面永远报待同步）。
    if (_localConfig != null &&
        _localConfig!.providerId == p.id &&
        _localConfig!.channelId.isNotEmpty) {
      final c = _channelById(_localConfig!.channelId);
      if (c != null && c['keyConfigured'] == true) return c;
    }
    if (p.id == 'deepseek') {
      final official = _channelById('deepseek-official');
      if (official != null && official['keyConfigured'] == true) {
        return official;
      }
    }
    for (final c in _channels) {
      if ((c['category'] ?? 'custom').toString() != p.category) continue;
      if ((c['name'] ?? '').toString() != p.name) continue;
      if (sameBaseUrl((c['baseURL'] ?? '').toString(), p.engineBaseUrl) &&
          c['keyConfigured'] == true) {
        return c;
      }
    }
    // 都没配好时才回退到存下的/官方/同名渠道，给详情页当快照。
    if (_localConfig != null &&
        _localConfig!.providerId == p.id &&
        _localConfig!.channelId.isNotEmpty) {
      final c = _channelById(_localConfig!.channelId);
      if (c != null) return c;
    }
    if (p.id == 'deepseek' && _localConfig?.providerId == 'deepseek') {
      final official = _channelById('deepseek-official');
      if (official != null) return official;
    }
    for (final c in _channels) {
      if ((c['category'] ?? 'custom').toString() != p.category) continue;
      if ((c['name'] ?? '').toString() != p.name) continue;
      if (sameBaseUrl((c['baseURL'] ?? '').toString(), p.engineBaseUrl)) {
        return c;
      }
    }
    return null;
  }

  bool _presetConfigured(ModelProviderPreset p) {
    final c = _channelForPreset(p);
    if (c != null && c['keyConfigured'] == true) return true;
    // KeyStatus 已回读确认引擎里有本机这把钥匙（自动修复刚成、
    // 本页渠道快照还没补拉）时按已配置，不等退出重进。
    if (KeyStatus.I.state == KeyState.ok &&
        _localConfig != null &&
        _localConfig!.providerId == p.id &&
        _localConfig!.apiKey.trim().isNotEmpty &&
        !_localPendingSync) {
      return true;
    }
    // 引擎渠道还没确认到（离线/加载中）时，本机记着已同步成功
    // 就按已配置显示，不假报待同步；确认到引擎里真没有再改判。
    return !_summaryKnown &&
        !_localPendingSync &&
        _localConfig != null &&
        _localConfig!.providerId == p.id &&
        _localConfig!.apiKey.trim().isNotEmpty;
  }

  /// 任何一家真有钥匙（引擎确认或本机已填）。
  bool get _anyKeyConfigured =>
      _channels.any((c) => c['keyConfigured'] == true) ||
      (_localConfig != null && _localConfig!.apiKey.trim().isNotEmpty);

  /// 钥匙只存本机、还没同步到引擎：不算已配置，明说待同步。
  /// 已同步过但引擎渠道里确认没有这把钥匙，同样要重新同步。
  bool _presetPending(ModelProviderPreset p) =>
      !_presetConfigured(p) &&
      _localConfig != null &&
      _localConfig!.providerId == p.id &&
      _localConfig!.apiKey.trim().isNotEmpty &&
      (_localPendingSync || _summaryKnown);

  ModelConfigState _presetState(ModelProviderPreset p) =>
      resolveModelConfigState(
        configured: _presetConfigured(p),
        pendingSync: _presetPending(p),
        summaryKnown: _summaryKnown,
      );

  String _presetSubtitle(ModelProviderPreset p) {
    if (_presetPending(p)) {
      if (KeyStatus.I.syncing) return '同步中 · 正在把钥匙同步到引擎…';
      if (KeyStatus.I.syncError.isNotEmpty) {
        return '待同步 · 同步没成：${KeyStatus.I.syncError}，点上方重试同步';
      }
      if (_localPendingSync && EngineStatus.I.isConnected) {
        return '待同步 · 引擎已连上，点上方重试同步';
      }
      return _localPendingSync
          ? '待同步 · 钥匙存本机了，引擎连上会自动同步'
          : EngineStatus.I.isConnected
              ? '待同步 · 引擎里还没这把钥匙，点上方「重试同步」'
              : '待同步 · 引擎里还没这把钥匙，引擎连上会自动同步';
    }
    if (_presetConfigured(p)) {
      final model = _localConfig?.providerId == p.id
          ? _localConfig!.model
          : ((_channelForPreset(p)?['models'] as List?)
                  ?.firstOrNull
                  ?.toString() ??
              '');
      final label =
          model.isEmpty ? '' : modelDisplayName(model, providerId: p.id);
      return label.isEmpty ? '已配置，点进去改钥匙' : '已配置 · $label';
    }
    if (_presetState(p) == ModelConfigState.unknown) {
      return '还没确认到 · 引擎连上后这里会显示真的状态，点进去也能填钥匙';
    }
    if (p.id == 'custom') return '未配置 · 自己填地址和模型名';
    return '未配置 · 点进去填钥匙';
  }

  Future<void> _openPreset(ModelProviderPreset p) async {
    final saved = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => _PresetSettingsPage(
              preset: p,
              channel: _channelForPreset(p),
              groupModels: [
                for (final g in _groups)
                  if ((g['id'] ?? '').toString() ==
                      (_channelForPreset(p)?['id'] ?? '').toString())
                    ...(g['models'] as List? ?? const [])
                        .whereType<Map>()
                        .map((e) => Map<String, dynamic>.from(e)),
              ],
              fixed: _fixed,
              summaryEffort: _summaryEffort,
              summaryKnown: _summaryKnown,
            )));
    if (saved != null && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(saved)));
      }
    }
  }

  Future<void> _openChannel({
    Map<String, dynamic>? channel,
    ModelProviderPreset? preset,
    required String category,
  }) async {
    final saved = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => _ChannelSettingsPage(
              channel: channel,
              preset: preset,
              category: category,
              fixed: _fixed,
              summaryEffort: _summaryEffort,
              summaryKnown: _summaryKnown,
              groupModels: [
                for (final g in _groups)
                  if ((g['id'] ?? '').toString() ==
                      (channel?['id'] ?? '').toString())
                    ...(g['models'] as List? ?? const [])
                        .whereType<Map>()
                        .map((e) => Map<String, dynamic>.from(e)),
              ],
            )));
    if (saved != null && mounted) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(saved)));
      }
    }
  }

  Widget _statusCapsule(bool configured, {String? label}) {
    return Xi3Pill(label ?? (configured ? '已配置' : '未配置'),
        kind: configured ? Xi3PillKind.outline : Xi3PillKind.neutral);
  }

  Widget _summaryRow(IconData icon, String label, String value, {String? sub}) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 19, color: xi.muted),
          ),
          const SizedBox(width: 11),
          SizedBox(
            width: 82,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(label,
                  style: TextStyle(fontSize: 12.5, color: xi.muted)),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value,
                    style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: xi.text)),
                if (sub != null && sub.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(sub,
                        style: TextStyle(
                            fontSize: 11.5, height: 1.4, color: xi.muted)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部汇总卡：现在用的模型 + 思考等级（唯一调档处）+
  /// 沿用上次/固定默认 + 固定默认是哪个。
  Widget _summaryCard() {
    final xi = context.xi;
    final hasCurrent = _curM.isNotEmpty;
    final efforts = _curEfforts;
    final summary = _summaryEffort;
    final effortText = !hasCurrent
        ? '还没选模型'
        : efforts.isEmpty
            ? '这个模型不支持调'
            : '${effortLabel(summary)}${_effortIsDefaultHigh ? '（还没存过）' : ''}';
    final choices = <(String, String)>[
      if (efforts.isNotEmpty)
        (
          'auto',
          _effortDefaultFor(_curP, _curM).isEmpty
              ? '跟随默认'
              : '跟随默认（${effortLabel(_effortDefaultFor(_curP, _curM))}）'
        ),
      for (final e in efforts) (e, effortLabel(e)),
    ];
    final modelName = hasCurrent && !_anyKeyConfigured && _summaryKnown
        ? '还没配钥匙'
        : hasCurrent
            ? _modelLabel(_curP, _curM)
            : (_currentKnown
                ? '还没选模型'
                : _sectionErrors.containsKey('current')
                    ? '没确认到现在用的'
                    : _error.isNotEmpty
                        ? '引擎还没连上，还不能确认'
                        : '正在确认…');
    final modelSub = hasCurrent && !_anyKeyConfigured && !_summaryKnown
        ? '钥匙状态还没确认到，引擎连上后这里会显示真的'
        : hasCurrent && !_anyKeyConfigured
            ? '配好钥匙后会用 ${_modelLabel(_curP, _curM)}'
            : hasCurrent
                ? (_currentNoSession
                    ? '${_providerLabel(_curP)} · 还没建聊天，先按这个'
                    : '${_providerLabel(_curP)} · 这个聊天在用')
                : _currentKnown
                    ? '点下面一家填钥匙就能聊'
                    : '确认到后这里会显示真的模型';
    return Xi3Card(
      key: const ValueKey('model-summary-card'),
      tier: Xi3Tier.hero,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.psychology_outlined, size: 20, color: xi.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text('现在用的模型',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: xi.muted)),
              ),
              if (_effortBusy) ...[
                const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 8),
              ],
              Xi3Pill(
                  hasCurrent && _anyKeyConfigured
                      ? '已配置'
                      : hasCurrent && _summaryKnown
                          ? '还没配钥匙'
                          : '没确认到',
                  kind: hasCurrent && _anyKeyConfigured
                      ? Xi3PillKind.outline
                      : Xi3PillKind.neutral),
            ],
          ),
          const SizedBox(height: 10),
          Text(modelName,
              style: TextStyle(
                  fontSize: 24,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  color: xi.text)),
          const SizedBox(height: 4),
          Row(children: [
            if (_currentNoSession && hasCurrent) ...[
              const Xi3Pill('新对话会用', kind: Xi3PillKind.outline),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(modelSub,
                  style:
                      TextStyle(fontSize: 12.5, height: 1.4, color: xi.muted)),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Text('思考等级',
                style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: xi.text)),
            const Spacer(),
            Text(effortText,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? XiGlass.selectedText
                        : const Color(0xFF0B6B5E))),
          ]),
          const SizedBox(height: 3),
          Text(
              !hasCurrent
                  ? '先选一个模型，再调思考等级'
                  : efforts.isEmpty
                      ? '这个模型没说支持调思考等级，这里调不了，不假装生效'
                      : _effortIsDefaultHigh
                          ? '还没存过等级，这里先按高显示；点下面一档才真的存住并生效'
                          : '点下面一档就换，下一条消息生效',
              style: TextStyle(fontSize: 11.5, height: 1.4, color: xi.muted)),
          // 思考等级全应用只在这里调，点选真进请求（_setEffort）。
          // 档位少时分段胶囊，多时换行胶囊，不挤成一团。
          if (hasCurrent && efforts.isNotEmpty) ...[
            const SizedBox(height: 10),
            if (choices.length <= 3)
              Xi3Segmented<String>(
                options: choices,
                value: choices
                    .firstWhere(
                        (e) =>
                            normalizeEffortId(e.$1) ==
                            normalizeEffortId(summary),
                        orElse: () => choices.first)
                    .$1,
                onChanged: _effortBusy ? null : _setEffort,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in choices)
                    _chip(
                        context,
                        e.$2,
                        normalizeEffortId(e.$1) == normalizeEffortId(summary),
                        _effortBusy ? null : () => _setEffort(e.$1)),
                ],
              ),
          ],
          const SizedBox(height: 8),
          _summaryRow(
            Icons.repeat_rounded,
            '新对话',
            !_summaryKnown
                ? (_sectionErrors.containsKey('channels')
                    ? '没确认到这个设置'
                    : '引擎还没连上，还不能确认')
                : (_fixed ? '固定默认' : '沿用上次'),
            sub: !_summaryKnown
                ? '确认到后这里会显示真的设置'
                : (_fixed ? '每次新对话都用下面定的那个模型' : '新对话接着用上次选的模型'),
          ),
          _summaryRow(
            Icons.push_pin_outlined,
            '固定默认是',
            !_summaryKnown
                ? '还不能确认'
                : (_defM.isEmpty
                    ? '还没固定'
                    : _anyKeyConfigured || !_summaryKnown
                        ? _modelLabel(_defP, _defM)
                        : '还没配钥匙'),
            sub: (!_summaryKnown || _defM.isEmpty)
                ? null
                : _anyKeyConfigured
                    ? _providerLabel(_defP)
                    : !_summaryKnown
                        ? '钥匙状态还没确认到'
                        : '配好后固定用 ${_modelLabel(_defP, _defM)}',
          ),
          const SizedBox(height: 10),
          Xi3SecondaryButton(
            label: '换现在用的模型',
            icon: Icons.swap_horiz_rounded,
            onTap: _groups.isEmpty ? null : _pickAnyModel,
          ),
          if (_groups.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  _sectionErrors.containsKey('models')
                      ? '可用模型没拉到，点上方重试后再换'
                      : _loading
                          ? '正在拉可用模型…'
                          : '配好一家、引擎连上后，这里就能换模型',
                  style: TextStyle(fontSize: 11.5, color: xi.muted)),
            ),
        ],
      ),
    );
  }

  Widget _rememberFixedCard() {
    final xi = context.xi;
    Widget option(bool remember, String title, String sub) {
      final selected = remember != _fixed;
      return Expanded(
        child: GestureDetector(
          onTap: _summaryKnown ? () => _setRemember(remember) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              gradient: selected
                  ? const LinearGradient(
                      colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
                  : null,
              color: selected ? null : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (selected)
                      Icon(Icons.check_rounded, size: 16, color: xi.onMine),
                    if (selected) const SizedBox(width: 4),
                    Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w400,
                              color: selected ? xi.onMine : xi.text)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(sub,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 10,
                        color: selected
                            ? xi.onMine.withValues(alpha: 0.85)
                            : xi.muted)),
              ],
            ),
          ),
        ),
      );
    }

    return Xi3Card(
      key: const ValueKey('model-remember-fixed'),
      tier: Xi3Tier.row,
      radius: 999,
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          option(true, '沿用上次', '新对话接着用上次选的'),
          option(false, '固定默认', '新对话每次用定好的那个'),
        ],
      ),
    );
  }

  bool _subSignedIn(Map<String, dynamic> flow) {
    final k = (flow['key'] ?? '').toString();
    final needle = k.contains('openai-codex') ? 'codex' : 'anthropic';
    return _channels.any((c) =>
        (c['id'] ?? '').toString().contains(needle) &&
        c['keyConfigured'] == true);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    // 已折进预置行的渠道不再单独列，避免同一家出现两次
    final foldedIds = <String>{
      for (final p in kModelProviders)
        if (_channelForPreset(p) != null)
          (_channelForPreset(p)!['id'] ?? '').toString(),
      for (final p in [...kCommonChannelPresets, ...kLocalChannelPresets])
        if (_channelForPreset(p) != null)
          (_channelForPreset(p)!['id'] ?? '').toString(),
    };
    final myChannels = _channels.where((c) {
      final cat = (c['category'] ?? '').toString();
      if (cat != 'custom' && cat != 'local') return false;
      return !foldedIds.contains((c['id'] ?? '').toString());
    }).toList();
    final subRows = _flows.where((f) {
      final k = (f['key'] ?? '').toString();
      return k.contains('openai-codex') || k.contains('anthropic');
    }).toList();

    Widget serviceRow({
      required String title,
      required String subtitle,
      required bool configured,
      String? statusLabel,
      required VoidCallback onTap,
      String? avatarText,
    }) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: configured ? XiGlass.selectedFill : xi.soft,
                shape: BoxShape.circle,
                border: Border.all(
                    color: configured ? XiGlass.selectedBorder : xi.line,
                    width: 0.8),
              ),
              child: Text(avatarText ?? title.characters.first,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: xi.text)),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 3),
                    Text(subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12.5, height: 1.4, color: xi.muted)),
                  ]),
            ),
            const SizedBox(width: 8),
            _statusCapsule(configured, label: statusLabel),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 20, color: xi.muted),
          ]),
        ),
      );
    }

    return GlassRoot(
      child: Scaffold(
        appBar: const Xi3Header(title: '模型', subtitle: '上面调思考等级，下面点一家填钥匙'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            if (_loading)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(
                          _groups.isEmpty && _channels.isEmpty
                              ? '正在确认引擎连接，下面先按本机保存的状态显示。'
                              : '正在对齐最新状态，下面先按刚才确认到的显示。',
                          style: TextStyle(fontSize: 12, color: xi.muted))),
                ]),
              ),
            if (_error.isNotEmpty || _sectionErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_error.isNotEmpty)
                            Text(_error,
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                          // 哪段没拉到说哪段，其它部分照常显示、照常用，
                          // 不整页假死也不吞失败。
                          for (final e in _sectionErrors.entries)
                            Text(
                                '${switch (e.key) {
                                  'models' => '可用模型没拉到',
                                  'current' => '现在用的模型没确认到',
                                  'channels' => '已配置的服务和默认模型没拉到',
                                  'flows' => '账号登录方式没拉到',
                                  'account' => 'DeepSeek 账号登录状态没确认到',
                                  _ => '有一部分没拉到',
                                }}：${e.value}。其它部分照常显示。',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Xi3Pill(_loading ? '重试中…' : '重试',
                        kind: Xi3PillKind.outline,
                        onTap: _loading ? null : () => _load()),
                  ],
                ),
              ),
            if (KeyStatus.I.state == KeyState.pendingSync &&
                EngineStatus.I.isConnected)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(children: [
                  Expanded(
                      child: Text(
                          KeyStatus.I.syncing
                              ? '正在把钥匙同步到引擎…'
                              : KeyStatus.I.syncError.isNotEmpty
                                  ? '钥匙同步没成：${KeyStatus.I.syncError}'
                                  : '钥匙还没同步到引擎',
                          style: TextStyle(fontSize: 12, color: xi.muted))),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: KeyStatus.I.syncing || _loading
                        ? null
                        : () async {
                            // 手动重试真试一次（不受自动修复一次闸限制），
                            // 再补拉本页对齐渠道/默认。
                            await KeyStatus.I.refresh(manual: true);
                            if (mounted) await _load();
                          },
                    child: Text(KeyStatus.I.syncing ? '同步中…' : '重试同步'),
                  ),
                ]),
              ),
            _summaryCard(),
            const SizedBox(height: 12),
            _rememberFixedCard(),
            Xi3Section('选一家配置', trailing: '只填钥匙就能聊'),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text('点进去只填钥匙、测试连接、保存；思考等级在上面卡片调',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
            ),
            Xi3Card(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < kModelProviders.length; i++) ...[
                    if (i > 0) xi3Divider(context, indent: 75),
                    serviceRow(
                      title: kModelProviders[i].name,
                      subtitle: _presetSubtitle(kModelProviders[i]),
                      configured: _presetConfigured(kModelProviders[i]),
                      statusLabel: _presetPending(kModelProviders[i])
                          ? (KeyStatus.I.syncing ? '同步中' : '待同步')
                          : _presetState(kModelProviders[i]) ==
                                  ModelConfigState.unknown
                              ? '没确认到'
                              : null,
                      onTap: () => _openPreset(kModelProviders[i]),
                    ),
                  ],
                ],
              ),
            ),
            Xi3Section('更多服务'),
            Xi3Card(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < kCommonChannelPresets.length; i++) ...[
                    if (i > 0) xi3Divider(context, indent: 75),
                    serviceRow(
                      title: kCommonChannelPresets[i].name,
                      subtitle: _presetConfigured(kCommonChannelPresets[i])
                          ? '已配置，点进去改钥匙'
                          : _presetPending(kCommonChannelPresets[i])
                              ? '待同步 · 钥匙存本机了，还没同步到引擎'
                              : !_summaryKnown
                                  ? '还没确认到 · 引擎连上后这里会显示真的状态'
                                  : '未配置 · 点进去填钥匙',
                      configured: _presetConfigured(kCommonChannelPresets[i]),
                      statusLabel: _presetPending(kCommonChannelPresets[i])
                          ? '待同步'
                          : !_presetConfigured(kCommonChannelPresets[i]) &&
                                  !_summaryKnown
                              ? '没确认到'
                              : null,
                      onTap: () => _openChannel(
                          channel: _channelForPreset(kCommonChannelPresets[i]),
                          preset: kCommonChannelPresets[i],
                          category: 'custom'),
                    ),
                  ],
                ],
              ),
            ),
            Xi3Section('我添加的服务'),
            if (myChannels.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                child: Text(
                    _summaryKnown ? '还没有自己添加的服务' : '还没确认到自己添加的服务，引擎连上后这里会显示',
                    style: TextStyle(fontSize: 12, color: xi.muted)),
              )
            else
              Xi3Card(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (var i = 0; i < myChannels.length; i++) ...[
                      if (i > 0) xi3Divider(context, indent: 75),
                      serviceRow(
                        title: channelDisplayName(
                            name: (myChannels[i]['name'] ?? '').toString(),
                            id: (myChannels[i]['id'] ?? '').toString(),
                            category:
                                (myChannels[i]['category'] ?? '').toString()),
                        subtitle: myChannels[i]['keyConfigured'] == true
                            ? '已配置，点进去改钥匙'
                            : (myChannels[i]['category'] == 'local'
                                ? '已添加，本地服务开没开这里确认不了'
                                : !_summaryKnown
                                    ? '还没确认到 · 引擎连上后这里会显示真的状态'
                                    : '未配置 · 还没填钥匙'),
                        configured: myChannels[i]['keyConfigured'] == true,
                        statusLabel: myChannels[i]['category'] == 'local' &&
                                myChannels[i]['keyConfigured'] != true
                            ? '已添加'
                            : myChannels[i]['keyConfigured'] != true &&
                                    !_summaryKnown
                                ? '没确认到'
                                : null,
                        onTap: () => _openChannel(
                            channel: myChannels[i],
                            category: (myChannels[i]['category'] ?? 'custom')
                                .toString()),
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Xi3SecondaryButton(
                label: '添加服务',
                icon: Icons.add_circle_outline_rounded,
                onTap: () => _openChannel(category: 'custom')),
            Xi3Section('本地模型'),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text('在自己电脑上跑的模型（Ollama / LM Studio / vLLM）',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
            ),
            Xi3Card(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < kLocalChannelPresets.length; i++) ...[
                    if (i > 0) xi3Divider(context, indent: 75),
                    serviceRow(
                      title: kLocalChannelPresets[i].name,
                      subtitle:
                          _channelForPreset(kLocalChannelPresets[i]) != null
                              ? '已添加，本地服务开没开这里确认不了'
                              : !_summaryKnown
                                  ? '还没确认到 · 引擎连上后这里会显示真的状态'
                                  : '未配置 · 点进去填地址',
                      configured: false,
                      statusLabel:
                          _channelForPreset(kLocalChannelPresets[i]) != null
                              ? '已添加'
                              : !_summaryKnown
                                  ? '没确认到'
                                  : null,
                      onTap: () => _openChannel(
                          channel: _channelForPreset(kLocalChannelPresets[i]),
                          preset: kLocalChannelPresets[i],
                          category: 'local'),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            Xi3SecondaryButton(
                label: '添加本地模型',
                icon: Icons.add_circle_outline_rounded,
                onTap: () => _openChannel(category: 'local')),
            Xi3Section('用账号登录'),
            Xi3Card(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  serviceRow(
                    title: 'DeepSeek 账号',
                    subtitle: _accountSignedIn == true
                        ? '已经登录了，点进去看余额'
                        : _sectionErrors.containsKey('account')
                            ? '登录状态没确认到，点进去看看'
                            : _accountSignedIn == null
                                ? '正在确认登录状态…'
                                : '用账号登录，不用填钥匙',
                    configured: _accountSignedIn == true,
                    statusLabel: _accountSignedIn == true
                        ? '已登录'
                        : _sectionErrors.containsKey('account')
                            ? '没确认到'
                            : (_accountSignedIn == null ? '去看看' : '去登录'),
                    avatarText: 'D',
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const AccountPage())),
                  ),
                  for (final f in subRows) ...[
                    xi3Divider(context, indent: 75),
                    serviceRow(
                      title:
                          (f['key'] ?? '').toString().contains('openai-codex')
                              ? 'ChatGPT（订阅）'
                              : 'Claude（订阅）',
                      subtitle: _subSignedIn(f)
                          ? '已经登录了'
                          : !_summaryKnown
                              ? '登录状态还没确认到，点进去看看'
                              : '用订阅账号登录，不用填钥匙',
                      configured: _subSignedIn(f),
                      statusLabel: _subSignedIn(f)
                          ? '已登录'
                          : !_summaryKnown
                              ? '没确认到'
                              : '去登录',
                      avatarText: 'C',
                      onTap: () => _startAuth(f),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 设置页共用小胶囊（去拿钥匙 / 选模型）。
Widget _capsuleButton(
    BuildContext context, String label, bool selected, VoidCallback? onTap) {
  return Xi3Pill(label,
      kind: selected ? Xi3PillKind.filled : Xi3PillKind.neutral, onTap: onTap);
}

Widget _statusBanner(BuildContext context, bool configured, String text,
    {String? label}) {
  final xi = context.xi;
  return Xi3Card(
    tier: Xi3Tier.row,
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Xi3Pill(label ?? (configured ? '已配置' : '未配置'),
            kind: configured ? Xi3PillKind.outline : Xi3PillKind.neutral),
        const SizedBox(width: 10),
        Expanded(
            child: Text(text,
                style:
                    TextStyle(fontSize: 12.5, height: 1.45, color: xi.muted))),
      ],
    ),
  );
}

const _effortNote = '思考等级不在这里调，在模型页顶部「现在用的模型」卡片里调。';

/// 一家预置服务的单独设置页：只填钥匙、去拿钥匙、测试连接、保存。
/// 旧数据兼容：本机已存的钥匙/模型原样带入；引擎里已存的钥匙不显示、
/// 不重填也不冲掉（不填钥匙保存只换到这个模型）。
class _PresetSettingsPage extends StatefulWidget {
  final ModelProviderPreset preset;
  final Map<String, dynamic>? channel;
  final List<Map<String, dynamic>> groupModels;
  final bool fixed;
  final String summaryEffort;
  final bool summaryKnown;
  const _PresetSettingsPage({
    required this.preset,
    required this.channel,
    required this.groupModels,
    required this.fixed,
    required this.summaryEffort,
    this.summaryKnown = true,
  });

  @override
  State<_PresetSettingsPage> createState() => _PresetSettingsPageState();
}

class _PresetSettingsPageState extends State<_PresetSettingsPage> {
  late final _base = TextEditingController(text: widget.preset.baseUrl);
  late final _model = TextEditingController(text: widget.preset.defaultModel);
  final _key = TextEditingController();
  bool _busy = false;
  bool _advanced = false;
  String _msg = '';
  List<ModelOption> _fetched = [];
  ModelConfig? _loaded;
  bool _loadedPendingSync = false;

  bool get _channelConfigured => widget.channel?['keyConfigured'] == true;
  bool get _localIsThis => _loaded?.providerId == widget.preset.id;

  /// 传进来的渠道是快照：自动修复刚把钥匙补进引擎时快照还是旧的，
  /// KeyStatus 已回读确认就按已配置，不再报未配置/待同步。
  bool get _configured =>
      _channelConfigured ||
      (KeyStatus.I.state == KeyState.ok &&
          _localIsThis &&
          !_loadedPendingSync &&
          (_loaded?.apiKey.trim().isNotEmpty ?? false));

  /// 待同步只认本机 pendingSync 标记：已同步成功但传进来的渠道
  /// 快照是旧的，不再误报待同步。
  bool get _pendingLocal =>
      !_configured &&
      _localIsThis &&
      _loadedPendingSync &&
      (_loaded?.apiKey.trim().isNotEmpty ?? false);
  bool get _syncedButNotInEngine =>
      widget.summaryKnown &&
      !_configured &&
      _localIsThis &&
      !_loadedPendingSync &&
      (_loaded?.apiKey.trim().isNotEmpty ?? false);
  bool _autoResyncTried = false;

  List<ModelOption> get _options =>
      _fetched.isNotEmpty ? _fetched : widget.preset.models;

  ModelOption? get _curOpt {
    for (final m in _options) {
      if (m.id == _model.text.trim()) return m;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _advanced = widget.preset.id == 'custom';
    if (widget.groupModels.isNotEmpty) {
      _fetched = [
        for (final m in widget.groupModels)
          ModelOption(
            (m['id'] ?? '').toString(),
            // 目录 name 可能是原始 id，美化后再显示；带空格的真实名原样
            (m['name'] ?? m['id'] ?? '').toString().contains(' ')
                ? (m['name'] ?? m['id'] ?? '').toString()
                : friendlyModelName((m['name'] ?? m['id'] ?? '').toString()),
            [
              for (final e in ((m['reasoning'] as Map?)?['efforts'] as List? ??
                  const []))
                if (e is Map) (e['id'] ?? '').toString(),
            ],
            ((m['reasoning'] as Map?)?['defaultEffort'] ?? '').toString(),
          ),
      ];
      final first = _fetched.firstOrNull;
      if (first != null && widget.preset.defaultModel.isEmpty) {
        _model.text = first.id;
      }
    }
    final channelModels =
        (widget.channel?['models'] as List?)?.map((e) => e.toString()).toList();
    if (channelModels != null && channelModels.isNotEmpty) {
      _model.text = channelModels.first;
    }
    KeyStatus.I.addListener(_onKeyStatus);
    _loadLocal();
  }

  void _onKeyStatus() {
    // 在本页停留时后台同步成了/失败了，状态文案实时跟上。
    if (mounted) _loadLocal(keepForm: true);
  }

  void _loadLocal({bool keepForm = false}) {
    LocalModelStore.load().then((loaded) {
      if (!mounted || loaded == null) return;
      final c = loaded.$1;
      setState(() {
        _loaded = c;
        _loadedPendingSync = loaded.$2;
        if (keepForm) {
          if (c.providerId == widget.preset.id) {
            _msg = loaded.$2
                ? (KeyStatus.I.syncError.isNotEmpty
                    ? '同步没成：${KeyStatus.I.syncError}，点保存再试一次'
                    : '已保存到本机，等引擎连上自动同步')
                : _syncedButNotInEngine
                    ? (KeyStatus.I.syncing
                        ? '正在把钥匙重新同步到引擎…'
                        : KeyStatus.I.syncError.isNotEmpty
                            ? '重新同步没成：${KeyStatus.I.syncError}，点保存再试一次'
                            : '钥匙在本机存着，引擎里还没查到这家')
                    : '钥匙已同步到引擎，可以开始聊了';
          }
          return;
        }
        if (c.providerId == widget.preset.id) {
          _base.text = c.baseUrl;
          _model.text = c.model;
          _key.text = c.apiKey;
          _msg = loaded.$2 ? '已保存到本机，等引擎连上自动同步' : '钥匙已填好，要换就改完保存';
        }
      });
      // 本机有钥匙、引擎里却没查到这家：不用等用户点保存，
      // 打开这页就自动重新同步一次（KeyStatus 回读确认后
      // 横幅自己变已配置；失败横幅写明哪一步、点保存重试）。
      if (_syncedButNotInEngine &&
          EngineStatus.I.isConnected &&
          !_autoResyncTried) {
        _autoResyncTried = true;
        KeyStatus.I.refresh();
      }
    }, onError: (Object e) {
      // 加密配置读坏：在本页明说，重新填钥匙保存就能恢复
      if (mounted && e is SecureConfigException) {
        setState(() => _msg = e.message);
      }
    });
  }

  @override
  void dispose() {
    KeyStatus.I.removeListener(_onKeyStatus);
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  /// 保存时带哪一档：这家存过的原样保留（含明确的跟随默认 auto），
  /// 没存过就按顶部当前档/默认高带过去。设置页本身不调档。
  String _effortToSave() {
    if (_localIsThis && _loaded!.model == _model.text.trim()) {
      final stored = _loaded!.reasoningEffort;
      return stored.isEmpty
          ? effortForTargetModel(
              current: widget.summaryEffort,
              targetEfforts: _curOpt?.efforts ?? const [],
              targetDefault: _curOpt?.defaultEffort ?? '')
          : stored;
    }
    return effortForTargetModel(
        current: widget.summaryEffort,
        targetEfforts: _curOpt?.efforts ?? const [],
        targetDefault: _curOpt?.defaultEffort ?? '');
  }

  ModelConfig _config() {
    final cur = _curOpt;
    final sameLoaded =
        _localIsThis && sameBaseUrl(_loaded!.baseUrl, _base.text.trim());
    return ModelConfig(
      providerId: widget.preset.id,
      baseUrl: _base.text.trim(),
      model: _model.text.trim(),
      apiKey: _key.text.trim(),
      reasoningEffort: _effortToSave(),
      channelId: sameLoaded
          ? _loaded!.channelId
          : (widget.channel?['id'] ?? '').toString(),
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
    // 已存钥匙不重填时，用引擎里存的那把测（钥匙不回显、不冲掉）
    if (_key.text.trim().isEmpty && _channelConfigured && !_localIsThis) {
      try {
        final j = await XiApi.I.channelModels(
          api: (widget.channel?['api'] ?? widget.preset.channelApi).toString(),
          baseURL: _base.text.trim(),
          providerId: (widget.channel?['id'] ?? '').toString(),
        );
        final ids = (j['models'] as List? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
        if (!mounted) return;
        setState(() {
          _busy = false;
          if (ids.isNotEmpty) {
            _fetched = [
              for (final id in ids)
                ModelOption(
                    id,
                    modelDisplayName(id, providerId: widget.preset.id),
                    providerOf(widget.preset.id).optionOf(id)?.efforts ??
                        const [],
                    providerOf(widget.preset.id).optionOf(id)?.defaultEffort ??
                        ''),
            ];
            if (!ids.contains(_model.text.trim())) _model.text = ids.first;
            _msg = '连上了，拉到 ${ids.length} 个真实模型，选一个保存就行';
          } else {
            _msg = '没拉到模型，检查一下钥匙或地址';
          }
        });
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _msg = '没连上：${humanErrorText(e, layer: '钥匙')}';
          });
        }
      }
      return;
    }
    final (models, msg) = await LocalModelStore.fetchModels(_config());
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (models.isNotEmpty) {
        _fetched = models;
        final applied = applyFetchedModels(
            currentModel: _model.text,
            currentEffort: _effortToSave(),
            fetched: models);
        _model.text = applied.model;
        _msg = applied.message;
      } else {
        _msg = msg;
      }
    });
  }

  Future<void> _save() async {
    // 已配置且不填新钥匙：只换到这个模型，已存钥匙原样保留
    if (_key.text.trim().isEmpty && _channelConfigured && !_localIsThis) {
      final model = _model.text.trim();
      if (model.isEmpty) {
        setState(() => _msg = '先选一个模型');
        return;
      }
      setState(() {
        _busy = true;
        _msg = '正在换到这个模型…';
      });
      try {
        final channelId = (widget.channel?['id'] ?? '').toString();
        final effort = _effortToSave();
        await XiApi.I.setModel(channelId, model, reasoningEffort: effort);
        if (widget.fixed) {
          await XiApi.I.channelDefault({
            'provider': channelId,
            'model': model,
            'reasoningEffort': effort
          });
        } else {
          await XiApi.I.channelDefault({'reasoningEffort': effort});
        }
        if (mounted) Navigator.pop(context, '换好了，钥匙没动');
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _msg = '没换成，还用原来的：${humanErrorText(e, layer: '钥匙')}';
          });
        }
      }
      return;
    }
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
      // 回读验落盘，没存上不报保存好
      final back = (await LocalModelStore.load())?.$1;
      if (back == null ||
          back.providerId != c.providerId ||
          back.model != c.model ||
          back.apiKey.trim().isEmpty) {
        if (mounted) {
          setState(() {
            _busy = false;
            _msg = '没存上，读回来对不上，再试一次';
          });
        }
        return;
      }
      final (synced, syncMsg) = await LocalModelStore.syncToEngineDetailed();
      KeyStatus.I.reportSaved(pendingSync: !synced);
      if (!mounted) return;
      Navigator.pop(
          context,
          synced
              ? '保存好了，可以开始聊了'
              : (XiApi.I.loggedIn
                  ? '保存到本机了，但$syncMsg，稍后会自动重试'
                  : '保存到本机了，引擎连上后自动同步'));
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = '没存成：${humanErrorText(e, layer: '钥匙')}';
        });
      }
    }
  }

  Future<void> _pickModelSheet(List<ModelOption> models) async {
    final xi = context.xi;
    final dupNames = <String, int>{};
    for (final m in models) {
      dupNames[m.displayName] = (dupNames[m.displayName] ?? 0) + 1;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      builder: (ctx) => SafeArea(
        top: false,
        child: Container(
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
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('这里只选模型，思考等级在模型页顶部卡片调',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                // shrinkWrap 保留：弹层高度随内容，去了会撑满屏
                shrinkWrap: true,
                itemCount: models.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final m = models[i];
                  final selected = m.id == _model.text.trim();
                  return GestureDetector(
                    onTap: () {
                      setState(() => _model.text = m.id);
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
                              // 同名分不清时才露真实模型名区分
                              if ((dupNames[m.displayName] ?? 0) > 1)
                                Text(m.id,
                                    style: TextStyle(
                                        fontSize: 11, color: xi.muted)),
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final preset = widget.preset;
    return GlassRoot(
      child: Scaffold(
        appBar: Xi3Header(title: preset.name, subtitle: '填了才能用这个模型，费用走你自己的账号'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _statusBanner(
                context,
                _configured,
                _configured
                    ? '这家已经配好了。改钥匙就填新的保存；不填钥匙保存只换到下面选的模型。'
                    : _pendingLocal
                        ? (KeyStatus.I.syncing
                            ? '正在把钥匙同步到引擎…'
                            : KeyStatus.I.syncError.isNotEmpty
                                ? '钥匙同步没成：${KeyStatus.I.syncError}，点保存再试一次。'
                                : '钥匙存本机了，还没同步到引擎，引擎连上会自动同步，现在还不能算配好。')
                        : _syncedButNotInEngine
                            ? (KeyStatus.I.syncing
                                ? '钥匙在本机存着，引擎里没查到这家，正在自动重新同步…'
                                : KeyStatus.I.syncError.isNotEmpty
                                    ? '钥匙在本机存着，自动重新同步没成：${KeyStatus.I.syncError}，点下面「保存」再试一次。'
                                    : '钥匙在本机存着，但引擎里没查到这家，会自动重新同步；没好就点下面「保存」。')
                            : !widget.summaryKnown
                                ? '还没确认到这家配没配（引擎还没连上或没拉到）。填钥匙保存照样可以，确认到后这里会显示真的状态。'
                                : '这家还没配。选模型、填你自己的钥匙，保存就能聊。',
                label: (_pendingLocal || _syncedButNotInEngine)
                    ? (KeyStatus.I.syncing ? '同步中' : '待同步')
                    : !_configured && !widget.summaryKnown
                        ? '没确认到'
                        : null),
            const SizedBox(height: 12),
            Xi3Card(
              tier: Xi3Tier.hero,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('配钥匙',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('钥匙加密存在本机，同步后引擎里也有一份，不会发给别人。',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 14),
                    GestureDetector(
                      onTap: _options.isEmpty
                          ? null
                          : () => _pickModelSheet(_options),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                            color: xi.soft,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: xi.line)),
                        child: Row(children: [
                          Icon(Icons.auto_awesome_outlined,
                              size: 18, color: xi.muted),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text(
                                  _model.text.isEmpty
                                      ? '自定义模型'
                                      : (_curOpt?.displayName ??
                                          modelDisplayName(_model.text.trim(),
                                              providerId: preset.id)),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600))),
                          Text('换模型',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: XiGlass.selectedText)),
                          Icon(Icons.keyboard_arrow_down_rounded,
                              size: 20, color: xi.muted),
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
                              decoration: xi3Input(context,
                                  label: '你自己的钥匙',
                                  hint: _channelConfigured && !_localIsThis
                                      ? '已填过，不改就不用重填'
                                      : '粘贴钥匙'))),
                      if (preset.keyUrl.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        _capsuleButton(context, '去拿钥匙 ↗', false,
                            () => XiAudio.openUrl(preset.keyUrl)),
                      ],
                    ]),
                    const SizedBox(height: 10),
                    Text(_effortNote,
                        style: TextStyle(fontSize: 11, color: xi.muted)),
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
                          decoration: xi3Input(context, label: '服务地址')),
                      const SizedBox(height: 10),
                      TextField(
                          controller: _model,
                          decoration: xi3Input(context, label: '模型名')),
                    ],
                    if (_msg.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(_msg, style: TextStyle(color: xi.muted))),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                          child: Xi3SecondaryButton(
                              label: '测试连接', onTap: _busy ? null : _test)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Xi3PrimaryButton(
                              label: _busy ? '保存中…' : '保存',
                              onTap: _busy ? null : _save)),
                    ]),
                  ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// 自己添加的服务 / 更多服务 / 本地模型的单独设置页：
/// 只填名字、地址、钥匙、选模型，测试连接、保存；不设思考等级。
class _ChannelSettingsPage extends StatefulWidget {
  final Map<String, dynamic>? channel;
  final ModelProviderPreset? preset;
  final String category;
  final bool fixed;
  final String summaryEffort;
  final bool summaryKnown;
  final List<Map<String, dynamic>> groupModels;
  const _ChannelSettingsPage({
    required this.channel,
    required this.preset,
    required this.category,
    required this.fixed,
    required this.summaryEffort,
    this.summaryKnown = true,
    required this.groupModels,
  });

  @override
  State<_ChannelSettingsPage> createState() => _ChannelSettingsPageState();
}

class _ChannelSettingsPageState extends State<_ChannelSettingsPage> {
  late final _name = TextEditingController(
      text: widget.channel != null &&
              !isInternalChannelId((widget.channel!['name'] ?? '').toString())
          ? (widget.channel!['name'] ?? '').toString()
          : (widget.preset?.label ?? ''));
  late final _base = TextEditingController(
      text: (widget.channel?['baseURL'] ?? widget.preset?.engineBaseUrl ?? '')
          .toString());
  final _key = TextEditingController();
  late final _models = TextEditingController(
      text: ((widget.channel?['models'] as List?) ?? const [])
          .map((e) => e.toString())
          .join('\n'));
  late String _api = (widget.channel?['api'] ??
          widget.preset?.channelApi ??
          'openai-completions')
      .toString();
  String _chosen = '';
  bool _busy = false;
  String _msg = '';

  bool get _isLocal => widget.category == 'local';
  bool get _configured =>
      widget.channel != null && widget.channel!['keyConfigured'] == true;
  String get _title => widget.channel != null
      ? channelDisplayName(
          name: (widget.channel!['name'] ?? '').toString(),
          id: (widget.channel!['id'] ?? '').toString(),
          category: widget.category)
      : (widget.preset?.name ?? (_isLocal ? '添加本地模型' : '添加服务'));

  List<String> get _modelIds => _models.text
      .split(RegExp(r'[\n,，、]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  @override
  void initState() {
    super.initState();
    if (_api.isEmpty) _api = 'openai-completions';
    final ids = _modelIds;
    if (ids.isNotEmpty) _chosen = ids.first;
  }

  @override
  void dispose() {
    _name.dispose();
    _base.dispose();
    _key.dispose();
    _models.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    if (_base.text.trim().isEmpty) {
      setState(() => _msg = '先填服务地址');
      return;
    }
    setState(() {
      _busy = true;
      _msg = '正在看看能用哪些模型…';
    });
    try {
      final j = await XiApi.I.channelModels(
        api: _api,
        baseURL: _base.text.trim(),
        apiKey: _key.text.trim(),
        providerId: (widget.channel?['id'] ?? '').toString(),
      );
      final ids = (j['models'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (ids.isNotEmpty) {
          _models.text = ids.join('\n');
          final changed = _chosen.isNotEmpty && !ids.contains(_chosen);
          if (!ids.contains(_chosen)) _chosen = ids.first;
          _msg = changed
              ? '连上了，拉到 ${ids.length} 个真实模型；原来选的不在这把钥匙的列表里，已改成第一个，确认一下再保存'
              : '连上了，拉到 ${ids.length} 个真实模型，选一个保存就行';
        } else {
          _msg = '没拉到模型，检查一下地址和钥匙';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = '没连上：${humanErrorText(e, layer: '钥匙')}';
        });
      }
    }
  }

  List<String> _effortsOf(String model) {
    for (final m in widget.groupModels) {
      if ((m['id'] ?? '').toString() == model) {
        final r = m['reasoning'];
        if (r is Map && r['efforts'] is List) {
          return (r['efforts'] as List)
              .whereType<Map>()
              .map((e) => (e['id'] ?? '').toString())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      }
    }
    for (final p in kAllProviderPresets) {
      final hit = p.optionOf(model);
      if (hit != null) return hit.efforts;
    }
    return const [];
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _base.text.trim().isEmpty) {
      setState(() => _msg = '名字和地址都要填');
      return;
    }
    final ids = _modelIds;
    if (ids.isEmpty) {
      setState(() => _msg = '先点测试连接拉模型，或在下面手填模型名');
      return;
    }
    if (!_isLocal &&
        _key.text.trim().isEmpty &&
        widget.channel?['keyConfigured'] != true) {
      setState(() => _msg = '还差钥匙，填了保存才能聊');
      return;
    }
    final chosen = ids.contains(_chosen) ? _chosen : ids.first;
    setState(() {
      _busy = true;
      _msg = '正在保存…';
    });
    try {
      final added = await XiApi.I.channelAdd({
        'id': (widget.channel?['id'] ?? '').toString(),
        'category': widget.category,
        'name': _name.text.trim(),
        'api': _api,
        'baseURL': _base.text.trim(),
        // 不填新钥匙时引擎保留已存的那把，不冲掉
        'apiKey': _key.text.trim(),
        'models': [for (final id in ids) channelModelMeta(id)],
      });
      final channelId = (added['id'] ?? widget.channel?['id'] ?? '').toString();
      if (channelId.isEmpty) throw Exception('引擎没返回编号，稍后再试');
      // 回读验落盘：渠道在、非本地的钥匙状态为真，才算存好
      try {
        final ch = await XiApi.I.channels();
        final list = (ch['channels'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final mine = list.where((c) => (c['id'] ?? '').toString() == channelId);
        if (mine.isEmpty ||
            (!_isLocal && mine.first['keyConfigured'] != true)) {
          if (mounted) {
            setState(() {
              _busy = false;
              _msg = '没存上，读回来对不上，再试一次';
            });
          }
          return;
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _busy = false;
            _msg = '保存请求发出了，但没读回确认，刷新看看存上没有';
          });
        }
        return;
      }
      final effort = effortForTargetModel(
          current: widget.summaryEffort, targetEfforts: _effortsOf(chosen));
      try {
        await XiApi.I.setModel(channelId, chosen, reasoningEffort: effort);
        if (widget.fixed) {
          await XiApi.I.channelDefault({
            'provider': channelId,
            'model': chosen,
            'reasoningEffort': effort
          });
        } else {
          await XiApi.I.channelDefault({'reasoningEffort': effort});
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _msg = '服务存好了，但没换过去，还用原来的：${humanErrorText(e, layer: '钥匙')}';
          });
        }
        return;
      }
      if (mounted) Navigator.pop(context, '保存好了，可以开始聊了');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _msg = '没存成：${humanErrorText(e, layer: '钥匙')}';
        });
      }
    }
  }

  Future<void> _delete() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        title: Text('删掉「$_title」？'),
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
      final id = (widget.channel?['id'] ?? '').toString();
      await XiApi.I.channelDelete(id);
      await LocalModelStore.clearChannelId(id);
      // 回读确认真的没了
      final ch = await XiApi.I.channels();
      final still = (ch['channels'] as List? ?? const [])
          .whereType<Map>()
          .any((c) => (c['id'] ?? '').toString() == id);
      if (still) {
        if (mounted) setState(() => _msg = '没删掉，这家还在，再试一次');
        return;
      }
      if (mounted) Navigator.pop(context, '删掉了');
    } catch (e) {
      if (mounted)
        setState(() => _msg = '没删成：${humanErrorText(e, layer: '钥匙')}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ids = _modelIds;
    return GlassRoot(
      child: Scaffold(
        appBar: Xi3Header(title: _title, subtitle: '填地址和钥匙，测试连接后保存'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _statusBanner(
                context,
                _configured,
                _configured
                    ? '这家已经配好了。不填新钥匙保存，已存的钥匙原样保留。'
                    : _isLocal && widget.channel != null
                        ? '已添加。本地服务开没开这里确认不了，聊天失败先看本地服务开没开。'
                        : !widget.summaryKnown && widget.preset != null
                            ? '还没确认到这家配没配（引擎还没连上或没拉到）。填地址和钥匙保存照样可以，确认到后这里会显示真的状态。'
                            : '这家还没配。填地址和钥匙，测试连接拉到模型后保存。',
                label: _isLocal && widget.channel != null && !_configured
                    ? '已添加'
                    : !_configured &&
                            !widget.summaryKnown &&
                            widget.preset != null
                        ? '没确认到'
                        : null),
            const SizedBox(height: 12),
            Xi3Card(
              tier: Xi3Tier.hero,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('配钥匙',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    TextField(
                        controller: _name,
                        decoration:
                            xi3Input(context, label: '名字', hint: '给它起个名字')),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _api,
                      isExpanded: true,
                      decoration: xi3Input(context, label: '类型'),
                      items: const [
                        DropdownMenuItem(
                            value: 'openai-completions',
                            child: Text('OpenAI 兼容（常用）',
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'anthropic-messages',
                            child: Text('Anthropic 兼容',
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'openai-responses',
                            child: Text('OpenAI Responses 兼容',
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                        DropdownMenuItem(
                            value: 'google-generative-ai',
                            child: Text('Gemini（Google）',
                                maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _api = v ?? _api),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _base,
                      decoration: xi3Input(context,
                          label: '服务地址', hint: '如 https://api.openai.com/v1'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _key,
                      obscureText: true,
                      decoration: xi3Input(context,
                          label: '你自己的钥匙',
                          hint: _isLocal
                              ? '本地一般不用填'
                              : (widget.channel?['keyConfigured'] == true
                                  ? '已填过，不改就不用重填'
                                  : '粘贴钥匙')),
                    ),
                    const SizedBox(height: 12),
                    Text('用哪个模型',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 6),
                    if (ids.isEmpty)
                      Text('还没模型，点下面测试连接拉取，或在高级里手填',
                          style: TextStyle(fontSize: 11, color: xi.muted))
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final id in ids)
                            _capsuleButton(
                                context,
                                modelDisplayName(id),
                                id == _chosen,
                                () => setState(() => _chosen = id)),
                        ],
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _models,
                      minLines: 2,
                      maxLines: 4,
                      onChanged: (_) => setState(() {}),
                      decoration: xi3Input(context,
                          label: '模型名（每行一个）', hint: '点测试连接自动拉，也可以手填'),
                    ),
                    const SizedBox(height: 10),
                    Text(_effortNote,
                        style: TextStyle(fontSize: 11, color: xi.muted)),
                    if (_msg.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(_msg, style: TextStyle(color: xi.muted))),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                          child: Xi3SecondaryButton(
                              label: '测试连接', onTap: _busy ? null : _test)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Xi3PrimaryButton(
                              label: _busy ? '保存中…' : '保存',
                              onTap: _busy ? null : _save)),
                    ]),
                    if (widget.channel != null) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _busy ? null : _delete,
                          child:
                              Text('删掉这家', style: TextStyle(color: xi.danger)),
                        ),
                      ),
                    ],
                  ]),
            ),
          ],
        ),
      ),
    );
  }
}
