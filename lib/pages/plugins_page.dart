import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../plugins/plugins_cache.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'plugin_market_page.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  List<Map<String, dynamic>> _items = const [];
  List<Map<String, dynamic>> _skills = const [];
  bool get _online => EngineStatus.I.isConnected;
  bool get _checked => EngineStatus.I.isChecked;
  bool _stale = true; // 下面是本机记录
  bool _busy = false;
  final _gate = LoadGate();
  final Set<String> _toggling = {};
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
    super.dispose();
  }

  Future<void> _init() async {
    final cache = await PluginsCache.load();
    if (!mounted) return;
    setState(() {
      _items = _sortedPlugins(cache.plugins);
      _skills = _sortedSkills(cache.skills);
    });
    await _load();
  }

  Future<void> _load({bool force = false}) =>
      _gate.run((gen, f) => _loadInner(gen, f), force: force);

  Future<void> _loadInner(int gen, bool force) async {
    if (mounted) setState(() => _busy = true);
    if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
    // 插件和技能各自拉：一个失败不拖垮另一个，失败的那份保留本机记录
    List<Map<String, dynamic>>? plugins;
    List<Map<String, dynamic>>? skills;
    await Future.wait([
      () async {
        try {
          final j = await XiApi.I.plugins(force: force);
          plugins = _parse(j['items']);
        } catch (_) {}
      }(),
      () async {
        try {
          final j = await XiApi.I.skills(force: force);
          skills = _parse(j['items']);
        } catch (_) {}
      }(),
    ]);
    if (!mounted) return;
    if (!_gate.isCurrent(gen)) {
      setState(() => _busy = false);
      return;
    }
    setState(() {
      if (plugins != null) _items = _sortedPlugins(plugins!);
      if (skills != null) _skills = _sortedSkills(skills!);
      _stale = plugins == null || skills == null;
      _busy = false;
    });
    if (plugins != null || skills != null) {
      PluginsCache.save(plugins: _items, skills: _skills);
    }
    if (_stale) {
      if (_staleRetry.claim()) {
        _load(force: true);
      } else if (EngineStatus.I.isOffline) {
        XiAutoLogin.ensure();
      }
    }
  }

  List<Map<String, dynamic>> _parse(dynamic v) => (v as List? ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => (e['name'] ?? '').toString().isNotEmpty)
      .toList();

  // 同名只留一份；插件核心在前、开着的在前，再按名字排，不再乱序重复
  List<Map<String, dynamic>> _sortedPlugins(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = [
      for (final e in src)
        if (seen.add((e['name'] ?? '').toString())) e,
    ];
    out.sort((a, b) {
      final ca = a['protectedCore'] == true ? 0 : 1;
      final cb = b['protectedCore'] == true ? 0 : 1;
      if (ca != cb) return ca - cb;
      final ea = a['enabled'] == true ? 0 : 1;
      final eb = b['enabled'] == true ? 0 : 1;
      if (ea != eb) return ea - eb;
      return (a['name'] ?? '')
          .toString()
          .compareTo((b['name'] ?? '').toString());
    });
    return out;
  }

  List<Map<String, dynamic>> _sortedSkills(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = [
      for (final e in src)
        if (seen.add((e['name'] ?? '').toString())) e,
    ];
    out.sort((a, b) =>
        (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
    return out;
  }

  Future<void> _toggle(Map<String, dynamic> p, bool enabled) async {
    final name = (p['name'] ?? '').toString();
    if (_toggling.contains(name)) return;
    final before = p['enabled'] == true;
    setState(() {
      _toggling.add(name);
      p['enabled'] = enabled;
    });
    try {
      await XiApi.I.pluginToggle(name, enabled);
      PluginsCache.save(plugins: _items, skills: _skills);
    } catch (e) {
      if (!mounted) return;
      setState(() => p['enabled'] = before);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('没改成：${e is XiApiException ? e.message : '引擎还没连上'}')));
    } finally {
      if (mounted) setState(() => _toggling.remove(name));
    }
  }

  Future<void> _toggleSkill(Map<String, dynamic> sk, bool enabled) async {
    final name = (sk['name'] ?? '').toString();
    final key = 'skill:$name';
    if (_toggling.contains(key)) return;
    final before = sk['enabled'] != false;
    setState(() {
      _toggling.add(key);
      sk['enabled'] = enabled;
    });
    try {
      await XiApi.I.skillToggle((sk['path'] ?? '').toString(), enabled);
      PluginsCache.save(plugins: _items, skills: _skills);
      await _load(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => sk['enabled'] = before);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('没改成：${e is XiApiException ? e.message : '引擎还没连上'}')));
    } finally {
      if (mounted) setState(() => _toggling.remove(key));
    }
  }

  Future<void> _removePlugin(Map<String, dynamic> p) async {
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
    try {
      await XiApi.I.pluginRemove(name);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('卸载了：$name')));
      await _load(force: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('没卸掉：${e is XiApiException ? e.message : '引擎还没连上'}')));
      }
    }
  }

  void _showSkill(Map<String, dynamic> sk) {
    final desc = (sk['description'] ?? '').toString();
    final when = (sk['whenToUse'] ?? '').toString();
    showGlassDialog<void>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.auto_awesome_outlined,
        title: Text((sk['name'] ?? '').toString(),
            overflow: TextOverflow.ellipsis),
        content: Text([
          if (desc.isNotEmpty) desc,
          if (when.isNotEmpty) '什么时候用：$when',
          sk['toggleable'] == true
              ? '开着时对话里会按需要自动调用；关掉就不用它。'
              : '这是内置技能，对话里自动调用，不能在这里关。',
        ].join('\n\n')),
        actions: [
          TidePillButton(
              label: '知道了', primary: false, onTap: () => Navigator.pop(ctx)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final enabled = _items.where((e) => e['enabled'] == true).length;
    final offline = _checked && !_online;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(
          title: Text('插件与技能',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
        children: [
          // 头部只留：开着几个 + 技能几个 + 状态；离线才出现重试
          TideCard(
            tier: XiGlassTier.hero,
            radius: XiRadius.hero,
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _items.isEmpty && _skills.isEmpty
                          ? '还没有插件和技能'
                          : '插件开着 $enabled/${_items.length} · 技能 ${_skills.length} 个',
                      style: TextStyle(
                          fontSize: XiType.emphasis,
                          fontWeight: FontWeight.w600,
                          color: xi.text),
                    ),
                    const SizedBox(height: XiSpace.xs),
                    Text(
                      offline
                          ? '离线先看本机记录，连上才能开关'
                          : (_stale ? '已连接，但刚才没拉到最新，下面是本机记录' : '技能开着时在对话里自动调用'),
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: XiSpace.md),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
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
                ],
              ),
            ]),
          ),
          const SizedBox(height: XiSpace.md),
          // 插件市场入口：可装几个一眼看清，进去能装/开关/卸载
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
            child: TideListTile(
              leading: TideIconCircle(
                child: Icon(Icons.storefront_outlined,
                    size: XiIconSize.sm, color: xi.primary),
              ),
              title: '插件市场',
              subtitle: () {
                final installable = _items
                    .where((e) =>
                        e['installed'] != true && e['protectedCore'] != true)
                    .length;
                if (offline) return '离线先看本机记录，连上才能安装';
                return installable > 0
                    ? '有 $installable 个可以安装，也可以按名字安装'
                    : '看看能装什么，也可以按名字安装';
              }(),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PluginMarketPage()));
                if (mounted) _load(force: true);
              },
            ),
          ),
          TideSectionTitle('插件',
              padding: const EdgeInsets.fromLTRB(
                  XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
          _group(
            xi,
            emptyText: (offline || _stale) ? '本机还没有插件记录' : '还没有插件',
            rows: [for (final p in _items) _pluginRow(xi, p)],
          ),
          TideSectionTitle('技能',
              padding: const EdgeInsets.fromLTRB(
                  XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
          _group(
            xi,
            emptyText: (offline || _stale) ? '本机还没有技能记录' : '还没有技能',
            rows: [for (final sk in _skills) _skillRow(xi, sk)],
          ),
        ],
      ),
    ));
  }

  // 一张分组卡细分隔线，不再每行一张卡碎成一堆
  Widget _group(XiPalette xi,
      {required String emptyText, required List<Widget> rows}) {
    if (rows.isEmpty) {
      return TideCard(
        padding: const EdgeInsets.symmetric(
            horizontal: XiSpace.xl, vertical: XiSpace.xl),
        child: Text(emptyText,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted)),
      );
    }
    return TideCard(
      padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(
                height: 1,
                indent: XiSpace.lg + 34 + XiSpace.md,
                endIndent: XiSpace.lg),
          rows[i],
        ],
      ]),
    );
  }

  Widget _pluginRow(XiPalette xi, Map<String, dynamic> p) {
    final name = (p['name'] ?? '').toString();
    final core = p['protectedCore'] == true;
    final subtitle = [
      (p['version'] ?? '').toString(),
      if (p['official'] == true) '官方',
      if (core) '核心组件，不能关',
      if (!core && p['installed'] != true) '未安装',
      if (!core && p['installed'] == true && p['removable'] != true)
        '随引擎自带，不能卸载',
    ].where((s) => s.isNotEmpty).join(' · ');
    return TideListTile(
      leading: TideIconCircle(
        child: Icon(Icons.extension_outlined,
            size: XiIconSize.sm, color: xi.primary),
      ),
      title: name,
      subtitle: subtitle.isEmpty ? null : subtitle,
      showChevron: false,
      // 没装的没有开关可点，去市场装；核心/离线压暗不可点
      trailing: !core && p['installed'] != true
          ? const TideCapsuleTag('未安装', small: true)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (!core && p['removable'] == true && _online)
                IconButton(
                  icon: Icon(Icons.delete_outline_rounded,
                      size: XiIconSize.sm, color: xi.muted),
                  tooltip: '卸载',
                  onPressed: () => _removePlugin(p),
                ),
              Opacity(
                opacity: core || !_online ? 0.45 : 1,
                child: XiSwitch(
                  value: p['enabled'] == true,
                  // 同步中不禁用：禁用变灰看着像没反应；连点由
                  // _toggle 内部防重入，开关已乐观翻转给反馈。
                  onChanged: core || !_online ? null : (v) => _toggle(p, v),
                ),
              ),
            ]),
    );
  }

  Widget _skillRow(XiPalette xi, Map<String, dynamic> sk) {
    final toggleable = sk['toggleable'] == true;
    final enabled = sk['enabled'] != false;
    final name = (sk['name'] ?? '').toString();
    return TideListTile(
      leading: TideIconCircle(
        child: Icon(Icons.auto_awesome_outlined,
            size: XiIconSize.sm, color: xi.accent),
      ),
      title: name,
      subtitle: [
        (sk['description'] ?? '').toString(),
        if (!toggleable) '内置 · 自动调用',
        if (toggleable && !enabled) '已关',
      ].where((e) => e.isNotEmpty).join(' · '),
      showChevron: false,
      trailing: toggleable
          ? Opacity(
              opacity: _online ? 1 : 0.45,
              child: XiSwitch(
                value: enabled,
                onChanged: !_online ? null : (v) => _toggleSkill(sk, v),
              ),
            )
          : null,
      onTap: () => _showSkill(sk),
    );
  }
}
