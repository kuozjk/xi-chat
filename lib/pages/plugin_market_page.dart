import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../plugins/plugins_cache.dart';
import '../plugins/plugin_catalog.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 插件市场：目录来自引擎的 bundle 列表（installed 标记区分已装/可装），
/// 安装、开关、卸载都走真实接口；离线只看本机记录，不假装能装。
/// 没有编造的插件：引擎没报可装的，就如实显示还没有，并留按名字安装入口。
class PluginMarketPage extends StatefulWidget {
  const PluginMarketPage({super.key});

  @override
  State<PluginMarketPage> createState() => _PluginMarketPageState();
}

enum _MarketFilter { all, installable, installed }

enum _MarketSort { recommended, rating, downloads, name }

class _PluginMarketPageState extends State<PluginMarketPage> {
  List<Map<String, dynamic>> _items = const [];
  bool get _online => EngineStatus.I.isConnected;
  bool get _checked => EngineStatus.I.isChecked;
  bool _stale = true; // 下面是本机记录
  bool _busy = false;
  final _gate = LoadGate();
  bool _catalogBusy = false;
  bool _catalogOk = false;
  List<Map<String, dynamic>> _catalog = const [];
  Map<String, dynamic>? _recovery;
  final Set<String> _working = {}; // 正在装/卸/开关的插件名
  _MarketFilter _filter = _MarketFilter.all;
  _MarketSort _sort = _MarketSort.recommended;
  String _category = '全部';
  String _query = '';
  final _searchCtl = TextEditingController();
  final _staleRetry = StaleRetry();

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _init();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_busy) _load();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    // 本机记录先垫上，引擎拉取不被文件读阻塞
    PluginsCache.load().then((cache) {
      if (mounted && _stale) {
        setState(() {
          final known = _items
              .map((e) => (e['name'] ?? '').toString().toLowerCase())
              .toSet();
          _items = _sorted([
            ..._items,
            ...cache.plugins.where((e) =>
                !known.contains((e['name'] ?? '').toString().toLowerCase())),
          ]);
          if (_catalog.isNotEmpty) _items = _mergeCatalog();
        });
      }
    });
    await Future.wait([_load(), _loadCatalog('')]);
  }

  String? _catalogPending;

  Future<void> _loadCatalog(String query) async {
    if (_catalogBusy) {
      _catalogPending = query; // 搜索中又提交：排队，不吞掉新词
      return;
    }
    setState(() => _catalogBusy = true);
    try {
      final items = await PluginCatalog.search(query);
      if (!mounted) return;
      setState(() {
        _catalog = items;
        _catalogOk = items.isNotEmpty;
        _items = _mergeCatalog();
      });
    } catch (_) {
      if (mounted) setState(() => _catalogOk = false);
    } finally {
      if (mounted) setState(() => _catalogBusy = false);
      final pending = _catalogPending;
      _catalogPending = null;
      if (pending != null && mounted) _loadCatalog(pending);
    }
  }

  List<Map<String, dynamic>> _mergeCatalog() {
    final installedByName = {
      for (final p in _items.where(_isInstalled))
        (p['name'] ?? '').toString().toLowerCase(): p,
    };
    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final c in _catalog) {
      final key = (c['name'] ?? '').toString().toLowerCase();
      final local = installedByName[key];
      merged.add(local == null
          ? c
          : {
              ...c,
              ...local,
              'source': c['source'],
              'stars': c['stars'],
              'downloads': c['downloads'],
              'rating': c['rating'],
              'ratingSource': c['ratingSource'],
              'repository': c['repository'],
              'installSpec': c['installSpec']
            });
      seen.add(key);
    }
    for (final p in _items) {
      final key = (p['name'] ?? '').toString().toLowerCase();
      if (!seen.contains(key)) merged.add(p);
    }
    return _sorted(merged);
  }

  void _saveCache(List<Map<String, dynamic>> enginePlugins) {
    // 只存引擎报的插件：以前把合并了线上目录的 _items 整份存进缓存，
    // 插件页离线时会把没装的目录项也算成自己的插件，计数全错
    PluginsCache.load().then(
        (c) => PluginsCache.save(plugins: enginePlugins, skills: c.skills));
  }

  Future<void> _load({bool force = false}) =>
      _gate.run((gen, f) => _loadInner(gen, f), force: force);

  Future<void> _loadInner(int gen, bool force) async {
    if (mounted) setState(() => _busy = true);
    if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
    List<Map<String, dynamic>>? plugins;
    try {
      final j = await XiApi.I.plugins(force: force);
      plugins = _parse(j['items']);
    } catch (_) {}
    if (!mounted) return;
    if (!_gate.isCurrent(gen)) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      if (plugins != null) _items = _sorted(plugins);
      if (_catalog.isNotEmpty) _items = _mergeCatalog();
      _stale = plugins == null;
      _busy = false;
    });
    if (plugins != null) _saveCache(_sorted(plugins));
    if (_stale) {
      if (_staleRetry.claim()) {
        _load(force: true);
      } else if (EngineStatus.I.isOffline) {
        XiAutoLogin.ensure();
      }
    }
    try {
      final r = await XiApi.I.pluginRecovery(force: force);
      if (mounted && _gate.isCurrent(gen)) {
        setState(() => _recovery = r['pending'] is Map
            ? Map<String, dynamic>.from(r['pending'])
            : null);
      }
    } catch (_) {}
  }

  List<Map<String, dynamic>> _parse(dynamic v) => (v as List? ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => (e['name'] ?? '').toString().isNotEmpty)
      .toList();

  bool _isInstalled(Map<String, dynamic> p) =>
      p['installed'] == true || p['protectedCore'] == true;

  // 市场顺序：可装的在前（官方优先），已装的其次，核心组件最后；同名只留一份
  List<Map<String, dynamic>> _sorted(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = [
      for (final e in src)
        if (seen.add((e['name'] ?? '').toString())) e,
    ];
    int rank(Map<String, dynamic> p) {
      if (p['protectedCore'] == true) return 2;
      return _isInstalled(p) ? 1 : 0;
    }

    out.sort((a, b) {
      final r = rank(a) - rank(b);
      if (r != 0) return r;
      final oa = a['official'] == true ? 0 : 1;
      final ob = b['official'] == true ? 0 : 1;
      if (oa != ob) return oa - ob;
      return (a['name'] ?? '')
          .toString()
          .compareTo((b['name'] ?? '').toString());
    });
    return out;
  }

  String _title(Map<String, dynamic> p) {
    final t = (p['title'] ?? '').toString().trim();
    return t.isNotEmpty ? t : (p['name'] ?? '').toString();
  }

  String _categoryOf(Map<String, dynamic> p) {
    final c = (p['category'] ?? '').toString().trim();
    if (c.isNotEmpty) return c;
    if (p['protectedCore'] == true) return '核心组件';
    if (p['official'] == true) return '官方';
    return '其他';
  }

  List<String> _tags(Map<String, dynamic> p) => (p['tags'] as List? ?? const [])
      .map((e) => PluginCatalog.tagZh(e.toString().trim()))
      .where((e) => e.isNotEmpty)
      .take(4)
      .toList();

  /// 卡片上先看中文说明；英文原文只在详情里保留并标注。
  String _summary(Map<String, dynamic> p) => PluginCatalog.chineseSummary(p);

  double? _rating(Map<String, dynamic> p) {
    final v = p['rating'] ?? p['score'];
    return v is num && v > 0 ? v.toDouble() : null;
  }

  int? _downloads(Map<String, dynamic> p) {
    final v = p['downloads'] ?? p['downloadCount'] ?? p['installCount'];
    return v is num && v >= 0 ? v.toInt() : null;
  }

  String _fmtDownloads(int n) => n >= 10000
      ? '${(n / 10000).toStringAsFixed(n >= 100000 ? 0 : 1)}万'
      : '$n';

  List<String> get _categories {
    final seen = <String>{};
    for (final p in _items) {
      seen.add(_categoryOf(p));
    }
    final rest = seen.toList()..sort();
    return ['全部', ...rest];
  }

  List<Map<String, dynamic>> get _visible {
    final q = _query.trim().toLowerCase();
    final out = _items.where((p) {
      switch (_filter) {
        case _MarketFilter.installable:
          if (_isInstalled(p)) return false;
        case _MarketFilter.installed:
          if (!_isInstalled(p)) return false;
        case _MarketFilter.all:
          break;
      }
      if (_category != '全部' && _categoryOf(p) != _category) return false;
      if (q.isEmpty) return true;
      final hay =
          '${_title(p)} ${p['name'] ?? ''} ${p['description'] ?? ''} ${_summary(p)} ${p['author'] ?? ''} ${_categoryOf(p)} ${_tags(p).join(' ')}'
              .toLowerCase();
      return hay.contains(q);
    }).toList();
    int byName(a, b) => _title(a).compareTo(_title(b));
    switch (_sort) {
      case _MarketSort.recommended:
        break; // _items 已按官方/可装优先排好
      case _MarketSort.rating:
        out.sort((a, b) {
          int heat(Map<String, dynamic> p) =>
              (_downloads(p) ?? 0) +
              ((p['stars'] is num) ? (p['stars'] as num).toInt() * 100 : 0);
          final r = heat(b).compareTo(heat(a));
          return r != 0 ? r : byName(a, b);
        });
      case _MarketSort.downloads:
        out.sort((a, b) {
          final r = (_downloads(b) ?? -1).compareTo(_downloads(a) ?? -1);
          return r != 0 ? r : byName(a, b);
        });
      case _MarketSort.name:
        out.sort(byName);
    }
    return out;
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _err(Object e) => e is XiApiException ? e.message : '引擎还没连上';

  /// 安装强确认：插件没有沙箱、和引擎同进程运行，能读全部数据。
  /// 必须勾选知情项才能装，不是一键顺手点掉的提示。
  Future<bool> _confirmInstall(String name, String spec) async {
    var understood = false;
    final ok = await showGlassDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => XiDialog(
          icon: Icons.warning_amber_rounded,
          danger: true,
          title: Text('安装「$name」？先看清风险'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '插件不是小工具，是能直接运行的代码，而且没有沙箱隔离、和引擎在同一个进程里。它能读到你的全部数据：聊天记录、记忆、模型钥匙、工作区文件，也能联网把数据发出去，还能改文件、执行命令。\n\n'
                '装前会自动备份，崩了会安全模式禁用新插件并回滚；但备份防不了它偷数据。只装你完全信得过的来源。'
                '${spec.isNotEmpty && spec != name ? '\n\n安装来源：$spec' : ''}',
                style: TextStyle(fontSize: 13, height: 1.5, color: ctx.xi.text),
              ),
              const SizedBox(height: 10),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setLocal(() => understood = !understood),
                child: Row(children: [
                  Checkbox(
                    value: understood,
                    onChanged: (v) => setLocal(() => understood = v ?? false),
                  ),
                  const Expanded(
                    child: Text('我知道它能读我的全部数据，来源我信得过',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
            ],
          ),
          actions: [
            TidePillButton(
                label: '算了，不装',
                primary: false,
                onTap: () => Navigator.pop(ctx, false)),
            TidePillButton(
                label: '确认安装',
                danger: true,
                onTap: understood ? () => Navigator.pop(ctx, true) : null),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _install(Map<String, dynamic> p) async {
    final name = (p['name'] ?? '').toString();
    if (_working.contains(name) || !_online) return;
    final ok =
        await _confirmInstall(name, (p['installSpec'] ?? name).toString());
    if (!ok || !mounted) return;
    setState(() => _working.add(name));
    _snack('正在安装，可能要一会儿…');
    try {
      await XiApi.I.pluginInstall((p['installSpec'] ?? name).toString());
      _snack('装好了，已留装前备份；重启后没问题点确认');
      await _load();
    } catch (e) {
      _snack('没装上：${_err(e)}');
    } finally {
      if (mounted) setState(() => _working.remove(name));
    }
  }

  Future<void> _installByName() async {
    final ctl = TextEditingController();
    final spec = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.extension_outlined,
        title: const Text('按名字安装'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: ctl,
            autofocus: true,
            decoration: const InputDecoration(
                hintText: 'npm 包名或本机路径', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Text('下一步会让你确认风险：插件没有沙箱，能读全部数据。只装你信得过的来源。',
              style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
        ]),
        actions: [
          TidePillButton(
              label: '算了', primary: false, onTap: () => Navigator.pop(ctx)),
          TidePillButton(
              label: '下一步', onTap: () => Navigator.pop(ctx, ctl.text.trim())),
        ],
      ),
    );
    if (spec == null || spec.isEmpty || !mounted) return;
    if (!await _confirmInstall(spec, spec) || !mounted) return;
    setState(() => _working.add(spec));
    _snack('正在安装，可能要一会儿…');
    try {
      await XiApi.I.pluginInstall(spec);
      _snack('装好了，已留装前备份；重启后没问题点确认');
      await _load();
    } catch (e) {
      _snack('没装上：${_err(e)}');
    } finally {
      if (mounted) setState(() => _working.remove(spec));
    }
  }

  Future<void> _toggle(Map<String, dynamic> p, bool enabled) async {
    final name = (p['name'] ?? '').toString();
    if (_working.contains(name)) return;
    final before = p['enabled'] == true;
    setState(() {
      _working.add(name);
      p['enabled'] = enabled;
    });
    try {
      await XiApi.I.pluginToggle(name, enabled);
      _saveCache(_items.where(_isInstalled).toList());
    } catch (e) {
      if (mounted) setState(() => p['enabled'] = before);
      _snack('没改成：${_err(e)}');
    } finally {
      if (mounted) setState(() => _working.remove(name));
    }
  }

  Future<void> _remove(Map<String, dynamic> p) async {
    final name = (p['name'] ?? '').toString();
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline_rounded,
        danger: true,
        title: Text('卸载「$name」？'),
        content: const Text('卸载后它的功能就没了，之后可以重新安装。'),
        actions: [
          TidePillButton(
              label: '算了',
              primary: false,
              onTap: () => Navigator.pop(ctx, false)),
          TidePillButton(
              label: '确认卸载',
              primary: false,
              danger: true,
              onTap: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _working.add(name));
    try {
      await XiApi.I.pluginRemove(name);
      _snack('卸载了：$name');
      await _load();
    } catch (e) {
      _snack('没卸掉：${_err(e)}');
    } finally {
      if (mounted) setState(() => _working.remove(name));
    }
  }

  void _showDetail(Map<String, dynamic> p) {
    final xi = context.xi;
    final name = (p['name'] ?? '').toString();
    final core = p['protectedCore'] == true;
    final installed = _isInstalled(p);
    final rating = _rating(p);
    final downloads = _downloads(p);
    final rows = <(String, String)>[
      ('分类', _categoryOf(p)),
      if ((p['author'] ?? '').toString().isNotEmpty)
        ('作者', (p['author']).toString()),
      if ((p['version'] ?? '').toString().isNotEmpty)
        ('版本', (p['version']).toString()),
      if (rating != null)
        (
          '评分',
          '${rating.toStringAsFixed(1)}${(p['ratingSource'] ?? '').toString().isEmpty ? '' : '（${p['ratingSource']}）'}'
        ),
      if (downloads != null) ('近30天下载', _fmtDownloads(downloads)),
      if (p['stars'] is num) ('GitHub 星标', '${p['stars']}'),
      if ((p['source'] ?? '').toString().isNotEmpty)
        ('来源', (p['source']).toString()),
      if ((p['repository'] ?? '').toString().isNotEmpty)
        ('仓库', (p['repository']).toString()),
      if ((p['license'] ?? '').toString().isNotEmpty)
        ('许可', (p['license']).toString()),
      ('包名', name),
      (
        '状态',
        core
            ? '核心组件，不能关、不能卸载'
            : installed
                ? (p['enabled'] == true ? '已安装 · 开着' : '已安装 · 关着')
                : '还没安装'
      ),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      builder: (ctx) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          decoration: BoxDecoration(
            color: xi.surface,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: xi.line),
          ),
          child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: xi.line, borderRadius: BorderRadius.circular(999))),
            const SizedBox(height: 16),
            Row(children: [
              _avatar(xi, p, 56),
              const SizedBox(width: XiSpace.md),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(_title(p),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      TideCapsuleTag(_categoryOf(p), small: true),
                      if (p['official'] == true)
                        const TideCapsuleTag('官方', small: true, filled: true),
                      for (final t in _tags(p)) TideCapsuleTag(t, small: true),
                    ]),
                  ])),
            ]),
            const SizedBox(height: 14),
            Align(
                alignment: Alignment.centerLeft,
                child: Text(_summary(p),
                    style: TextStyle(
                        fontSize: XiType.body, height: 1.45, color: xi.text))),
            if ((p['description'] ?? '').toString().trim().isNotEmpty &&
                (p['description']).toString().trim() != _summary(p)) ...[
              const SizedBox(height: 8),
              Align(
                  alignment: Alignment.centerLeft,
                  child: Text('作者原文：${p['description']}',
                      style: TextStyle(
                          fontSize: XiType.caption,
                          height: 1.45,
                          color: xi.muted))),
            ],
            const SizedBox(height: 14),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(children: [
                  SizedBox(
                      width: 52,
                      child: Text(k,
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted))),
                  Expanded(
                      child: Text(v,
                          style: TextStyle(
                              fontSize: XiType.bodySmall, color: xi.text))),
                ]),
              ),
            if (!installed) ...[
              const SizedBox(height: 8),
              Align(
                  alignment: Alignment.centerLeft,
                  child: Text('装前会自动备份，崩了会回滚。只装你信得过的插件。',
                      style: TextStyle(
                          fontSize: XiType.caption, color: xi.muted))),
            ],
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                  child: TidePillButton(
                      label: '知道了',
                      primary: false,
                      onTap: () => Navigator.pop(ctx))),
              if (!installed) ...[
                const SizedBox(width: XiSpace.md),
                Expanded(
                    child: TidePillButton(
                  label: _online ? '一键安装' : '还没连上',
                  onTap: _online
                      ? () {
                          Navigator.pop(ctx);
                          _install(p);
                        }
                      : null,
                )),
              ],
            ]),
          ])),
        ),
      ),
    );
  }

  Widget _avatar(XiPalette xi, Map<String, dynamic> p, double size) {
    final t = _title(p);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Text(t.isEmpty ? '插' : t.characters.first,
          style: TextStyle(
              fontSize: size * 0.42,
              fontWeight: FontWeight.w700,
              color: xi.onMine)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final offline = _checked && !_online;
    final installable = _items.where((p) => !_isInstalled(p)).length;
    final installed = _items.length - installable;
    final visible = _visible;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(
          title: Text('插件市场',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
        children: [
          TideCard(
            tier: XiGlassTier.hero,
            radius: XiRadius.hero,
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Row(children: [
              TideIconCircle(
                child: Icon(Icons.storefront_outlined,
                    size: XiIconSize.sm, color: xi.primary),
              ),
              const SizedBox(width: XiSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('可安装 $installable · 已安装 $installed',
                        style: TextStyle(
                            fontSize: XiType.emphasis,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                    const SizedBox(height: XiSpace.xs),
                    Text(
                      offline
                          ? '离线先看本机记录，连上才能安装'
                          : (_stale
                              ? '已连接，但刚才没拉到最新，下面是本机记录'
                              : _catalogBusy
                                  ? '正在拉线上目录…'
                                  : _catalogOk
                                      ? '线上目录：npm + GitHub，只装你信得过的'
                                      : '线上目录没拉到，下面是本机记录'),
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: XiSpace.md),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                TideCapsuleTag(EngineStatus.I.label(offlineSuffix: '本机记录'),
                    filled: _online),
                if (offline || (_online && _stale)) ...[
                  const SizedBox(height: XiSpace.sm),
                  TidePillButton(
                      label: _busy ? '重试中…' : '重试',
                      small: true,
                      primary: false,
                      onTap: () => _load(force: true)),
                ],
              ]),
            ]),
          ),
          const SizedBox(height: XiSpace.md),
          if (_recovery != null) ...[
            _recoveryCard(xi),
            const SizedBox(height: XiSpace.md)
          ],
          _searchField(xi),
          const SizedBox(height: XiSpace.md),
          _segmented(xi, installable, installed),
          const SizedBox(height: XiSpace.md),
          _categoryChips(xi),
          const SizedBox(height: XiSpace.md),
          _sortBar(xi),
          const SizedBox(height: XiSpace.md),
          if (_query.isEmpty && _category == '全部') ...[
            _recommend(xi),
            const SizedBox(height: XiSpace.md),
          ],
          if (visible.isEmpty)
            TideCard(
              padding: const EdgeInsets.symmetric(
                  horizontal: XiSpace.xl, vertical: XiSpace.xl),
              child: Text(_emptyText(offline),
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(fontSize: XiType.bodySmall, color: xi.muted)),
            )
          else
            for (final item in visible) ...[
              _card(xi, item),
              const SizedBox(height: XiSpace.md),
            ],
          const SizedBox(height: XiSpace.md),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
            child: TideListTile(
              leading: TideIconCircle(
                child: Icon(Icons.add_circle_outline,
                    size: XiIconSize.sm, color: xi.primary),
              ),
              title: '按名字安装',
              subtitle: _online ? '填 npm 包名或本机路径' : '引擎还没连上，连上才能安装',
              onTap: _online ? _installByName : null,
            ),
          ),
          const SizedBox(height: XiSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined, size: 15, color: xi.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text('装前会自动备份，崩了会回滚。只装你信得过的插件。',
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ),
            ],
          ),
        ],
      ),
    ));
  }

  String _emptyText(bool offline) {
    if (_query.trim().isNotEmpty) return '没找到「${_query.trim()}」，换个词试试';
    if (offline || _stale) return '本机还没有插件记录，连上引擎再看';
    switch (_filter) {
      case _MarketFilter.installable:
        return '市场里还没有可安装的插件，可以按名字安装';
      case _MarketFilter.installed:
        return '还没有已安装的插件，去可安装里看看';
      case _MarketFilter.all:
        return '市场里还没有插件，可以按名字安装';
    }
  }

  Widget _recoveryCard(XiPalette xi) {
    final spec = (_recovery?['spec'] ?? '').toString();
    return TideCard(
      padding: const EdgeInsets.all(XiSpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.shield_outlined, size: XiIconSize.sm, color: xi.accent),
          const SizedBox(width: 6),
          Expanded(
              child: Text('新插件待确认',
                  style: TextStyle(
                      fontSize: XiType.emphasis,
                      fontWeight: FontWeight.w700,
                      color: xi.text))),
        ]),
        const SizedBox(height: XiSpace.sm),
        Text('刚装了 $spec，装前备份已留好。重启后正常就点没问题；不对劲一键回滚，崩了也会自动安全模式禁用。',
            style: TextStyle(
                fontSize: XiType.bodySmall, height: 1.4, color: xi.muted)),
        const SizedBox(height: XiSpace.md),
        Row(children: [
          Expanded(
              child: TidePillButton(
                  label: '一键回滚',
                  primary: false,
                  danger: true,
                  onTap: _online ? _rollback : null)),
          const SizedBox(width: XiSpace.md),
          Expanded(
              child: TidePillButton(
                  label: '没问题', onTap: _online ? _confirmRecovery : null)),
        ]),
      ]),
    );
  }

  Future<void> _rollback() async {
    try {
      await XiApi.I.pluginRollback();
      if (!mounted) return;
      setState(() => _recovery = null);
      _snack('已回滚到装前状态，重启引擎生效');
      await _load();
    } catch (e) {
      _snack('回滚没成：${_err(e)}');
    }
  }

  Future<void> _confirmRecovery() async {
    try {
      await XiApi.I.pluginConfirm();
      if (mounted) setState(() => _recovery = null);
      _snack('好，备份还留着');
    } catch (e) {
      _snack('没确认成：${_err(e)}');
    }
  }

  Widget _searchField(XiPalette xi) {
    return TextField(
      controller: _searchCtl,
      onChanged: (v) => setState(() => _query = v),
      onSubmitted: (v) => _loadCatalog(v),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: '搜线上插件，回车搜索',
        prefixIcon: Icon(Icons.search, size: XiIconSize.md, color: xi.muted),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                icon: Icon(Icons.close, size: XiIconSize.md, color: xi.muted),
                tooltip: '清掉',
                onPressed: () {
                  _searchCtl.clear();
                  setState(() => _query = '');
                },
              ),
        filled: true,
        fillColor: xi.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: xi.line, width: 0.6)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: xi.line, width: 0.6)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999),
            borderSide: BorderSide(color: xi.primary, width: 0.8)),
      ),
    );
  }

  // 一排等宽分段，和模型页分段同一套
  Widget _segmented(XiPalette xi, int installable, int installed) {
    final options = [
      (_MarketFilter.all, '全部 ${_items.length}'),
      (_MarketFilter.installable, '可安装 $installable'),
      (_MarketFilter.installed, '已安装 $installed'),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: xi.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: xi.line, width: 0.6),
      ),
      child: Row(children: [
        for (final (value, label) in options)
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _filter = value),
              child: Container(
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: _filter == value
                      ? const LinearGradient(
                          colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
                      : null,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: XiType.bodySmall,
                        fontWeight: FontWeight.w600,
                        color: _filter == value ? xi.onMine : xi.muted)),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _categoryChips(XiPalette xi) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _categories.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final c = _categories[i];
          final selected = c == _category;
          final count = c == '全部'
              ? _items.length
              : _items.where((p) => _categoryOf(p) == c).length;
          return GestureDetector(
            onTap: () => setState(() => _category = c),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: selected
                    ? const LinearGradient(
                        colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
                    : null,
                color: selected ? null : xi.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: selected ? xi.primary : xi.line),
              ),
              child: Text('$c $count',
                  style: TextStyle(
                      fontSize: XiType.bodySmall,
                      fontWeight: FontWeight.w600,
                      color: selected ? xi.onMine : xi.muted)),
            ),
          );
        },
      ),
    );
  }

  Widget _sortBar(XiPalette xi) {
    final options = [
      (_MarketSort.recommended, '推荐'),
      (_MarketSort.rating, '热度'),
      (_MarketSort.downloads, '下载'),
      (_MarketSort.name, '名称'),
    ];
    return Row(children: [
      Text('排序', style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
      const SizedBox(width: XiSpace.sm),
      Expanded(
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: xi.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: xi.line, width: 0.6),
          ),
          child: Row(children: [
            for (final (value, label) in options)
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _sort = value),
                  child: Container(
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: _sort == value
                          ? const LinearGradient(colors: [
                              XiBrand.primaryGradA,
                              XiBrand.primaryGradB
                            ])
                          : null,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(label,
                        style: TextStyle(
                            fontSize: XiType.caption,
                            fontWeight: FontWeight.w600,
                            color: _sort == value ? xi.onMine : xi.muted)),
                  ),
                ),
              ),
          ]),
        ),
      ),
    ]);
  }

  Widget _recommend(XiPalette xi) {
    final rec = _items.where((p) => !_isInstalled(p)).take(6).toList();
    if (rec.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.auto_awesome_rounded,
            size: XiIconSize.sm, color: xi.primary),
        const SizedBox(width: 6),
        Text('为你推荐',
            style: TextStyle(
                fontSize: XiType.emphasis,
                fontWeight: FontWeight.w700,
                color: xi.text)),
        const SizedBox(width: 8),
        Text('官方和可安装的排在前面',
            style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
      ]),
      const SizedBox(height: XiSpace.sm),
      SizedBox(
        height: 128,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: rec.length,
          separatorBuilder: (_, __) => const SizedBox(width: XiSpace.md),
          itemBuilder: (_, i) {
            final p = rec[i];
            return SizedBox(
              width: 228,
              child: TideCard(
                onTap: () => _showDetail(p),
                padding: const EdgeInsets.all(XiSpace.md),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        _avatar(xi, p, 38),
                        const SizedBox(width: XiSpace.sm),
                        Expanded(
                            child: Text(_title(p),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: xi.text))),
                        if (p['official'] == true)
                          const TideCapsuleTag('官方', small: true, filled: true),
                      ]),
                      const SizedBox(height: XiSpace.sm),
                      Expanded(
                          child: Text(_summary(p),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: XiType.caption,
                                  height: 1.35,
                                  color: xi.muted))),
                      _metaLine(xi, p),
                    ]),
              ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _metaLine(XiPalette xi, Map<String, dynamic> p) {
    final rating = _rating(p);
    final downloads = _downloads(p);
    final parts = <Widget>[
      if (rating != null) ...[
        Icon(Icons.star_rounded, size: 14, color: xi.accent),
        Text(' ${rating.toStringAsFixed(1)}',
            style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
        const SizedBox(width: 10),
      ],
      if (downloads != null) ...[
        Icon(Icons.download_rounded, size: 14, color: xi.muted),
        Text(' ${_fmtDownloads(downloads)}',
            style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
        const SizedBox(width: 10),
      ],
      if (p['stars'] is num) ...[
        Icon(Icons.star_border_rounded, size: 14, color: xi.muted),
        Text(' ${p['stars']}',
            style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
        const SizedBox(width: 10),
      ],
      Flexible(
          child: Text(
              [
                _categoryOf(p),
                if ((p['author'] ?? '').toString().isNotEmpty)
                  (p['author']).toString(),
                if ((p['version'] ?? '').toString().isNotEmpty)
                  'v${p['version']}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: XiType.tiny, color: xi.muted))),
    ];
    return Row(children: parts);
  }

  Widget _card(XiPalette xi, Map<String, dynamic> p) {
    final name = (p['name'] ?? '').toString();
    final core = p['protectedCore'] == true;
    final installed = _isInstalled(p);
    final working = _working.contains(name);
    return TideCard(
      onTap: () => _showDetail(p),
      padding: const EdgeInsets.all(XiSpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _avatar(xi, p, 50),
          const SizedBox(width: XiSpace.md),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Row(children: [
                  Flexible(
                      child: Text(_title(p),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: XiType.emphasis,
                              fontWeight: FontWeight.w700,
                              color: xi.text))),
                  if (p['official'] == true) ...[
                    const SizedBox(width: 6),
                    const TideCapsuleTag('官方', small: true, filled: true),
                  ],
                  if (core) ...[
                    const SizedBox(width: 6),
                    const TideCapsuleTag('核心', small: true),
                  ],
                ]),
                const SizedBox(height: 3),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
              ])),
          if (!installed)
            TidePillButton(
              label: working ? '安装中…' : '安装',
              small: true,
              onTap: _online && !working ? () => _install(p) : null,
            )
          else if (!core)
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (p['removable'] == true && _online)
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded,
                      size: XiIconSize.sm, color: xi.muted),
                  tooltip: '卸载',
                  onPressed: working ? null : () => _remove(p),
                ),
              Opacity(
                opacity: _online ? 1 : 0.45,
                child: XiSwitch(
                  value: p['enabled'] == true,
                  onChanged: !_online
                      ? null
                      : (v) => _toggle(p, v), // 同步中不禁用变灰，连点内部防重入
                ),
              ),
            ]),
        ]),
        ...[
          const SizedBox(height: XiSpace.sm),
          Text(_summary(p),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: XiType.bodySmall, height: 1.4, color: xi.muted)),
        ],
        const SizedBox(height: XiSpace.sm),
        _metaLine(xi, p),
        if (_tags(p).isNotEmpty) ...[
          const SizedBox(height: XiSpace.sm),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in _tags(p)) TideCapsuleTag(t, small: true),
          ]),
        ],
        if (installed && !core) ...[
          const SizedBox(height: XiSpace.sm),
          Text(
              p['enabled'] == true
                  ? '已安装 · 开着'
                  : '已安装 · 关着${p['removable'] == true ? '' : ' · 随引擎自带，不能卸载'}',
              style: TextStyle(fontSize: XiType.tiny, color: xi.muted)),
        ],
      ]),
    );
  }
}
