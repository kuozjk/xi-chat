import '../widgets/tr_text.dart';
import '../design/xicore_design.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../life/sensitive_apps.dart';
import '../permission/permission_cache.dart';
import '../permission/sensitive_apps_page.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 权限：这个聊天能做多少（三档）+ 最近审批。
/// 离线先显示本机缓存（上次档位/审批），不转圈；连上才能改档，
/// 切「放手干」先弹窗确认。
class PermissionPage extends StatefulWidget {
  const PermissionPage({super.key});

  @override
  State<PermissionPage> createState() => _PermissionPageState();
}

class _PermissionPageState extends State<PermissionPage> {
  // 连接状态只认 EngineStatus；_stale 表示下面是本机记录、没拉到最新。
  bool get _online => EngineStatus.I.isConnected;
  bool get _checked => EngineStatus.I.isChecked;
  bool _stale = true;
  final _gate = LoadGate();
  bool get _fetching => _gate.busy;
  bool _retrying = false;
  String _current = '';
  String _defaultPreset = '';
  List<Map<String, dynamic>> _log = const [];
  String _busyPreset = '';
  bool _pendingPreset = false;
  final _staleRetry = StaleRetry();

  static const _presets = [
    ('read-only', '只看看', '只能看、查、说，不能改东西，也不能动手机', Icons.visibility_outlined),
    (
      'workspace-write',
      '先问我再动',
      '只允许改这个聊天自己的文件，出范围会先问你',
      Icons.pan_tool_outlined
    ),
    ('danger-full-access', '放手干', '不用老问，顶部会一直提醒，点一下能收回', Icons.bolt_outlined),
  ];

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _load();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_fetching) _load();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    await _gate.run((gen, f) => _loadInner(gen, f), force: force);
    if (mounted && _stale && !_gate.busy) {
      if (_staleRetry.claim()) {
        _load(force: true); // 在途失败而引擎已连上：本代自动重试一次
      } else if (EngineStatus.I.isOffline) {
        XiAutoLogin.ensure(); // 后台恢复登录，连上靠订阅自动刷新
      }
    }
  }

  Future<void> _loadInner(int gen, bool force) async {
    // 先上本机缓存，页面立刻有内容；再去引擎确认。
    final cache = await PermissionCache.load();
    if (mounted && _stale && _gate.isCurrent(gen)) {
      setState(() {
        if (_current.isEmpty) _current = cache.current;
        if (_defaultPreset.isEmpty) _defaultPreset = cache.defaultPreset;
        if (_log.isEmpty) _log = cache.log;
      });
    }
    // 已连上直拉，不串行等 ensure 的同步；没连上才走登录恢复
    if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.permission(force: force);
      var log = _log;
      try {
        final aj = await XiApi.I.approvals(force: force);
        log = (aj['log'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } catch (_) {
        // 审批记录拉不到就保留本机缓存，不清空
      }
      if (!mounted || !_gate.isCurrent(gen)) return;
      final fetched = (j['current'] ?? '').toString();
      setState(() {
        // 引擎这次没报出档位（空）不等于没档位：保留本机已知档，
        // 更不能拿空值把缓存冲掉，退出重进就变「还不知道」。
        _stale = fetched.isEmpty && _current.isNotEmpty;
        if (fetched.isNotEmpty) _current = fetched;
        _pendingPreset = j['pending'] == true;
        final dp = (j['defaultPreset'] ?? '').toString();
        if (dp.isNotEmpty) _defaultPreset = dp;
        _log = log;
      });
      if (_current.isNotEmpty) {
        await PermissionCache.save(
            current: _current, defaultPreset: _defaultPreset, log: _log);
      }
    } catch (_) {
      if (!mounted || !_gate.isCurrent(gen)) return;
      setState(() => _stale = true);
    }
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await _load(force: true);
    if (mounted) setState(() => _retrying = false);
  }

  Future<void> _pick(String preset) async {
    // 点当前档也重新应用：显示和实际不一致时，重选同一档就能修复，
    // 不能直接 return 装没反应。
    if (!_online || _busyPreset.isNotEmpty) return;
    if (preset == 'danger-full-access') {
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => XiDialog(
          icon: Icons.bolt_outlined,
          title: const Text('切到「放手干」？'),
          content: const Text('之后改文件、动手机都不再逐次问你。聊天顶部会一直有提醒，点一下就能收回。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('算了')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('确认切换')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busyPreset = preset);
    try {
      final j = await XiApi.I.setPermission(preset);
      if (!mounted) return;
      final applied = (j['current'] ?? '').toString();
      // 保存验结果：再向引擎读一次。读回另一档 = 没改成，不报成功；
      // 读回为空是投影还没跟上（真机实测过），不否定引擎刚确认的结果，
      // 但如实说还没读回确认、标待确认。
      var verified = '';
      var pending = j['pending'] == true;
      try {
        final back = await XiApi.I.permission();
        verified = (back['current'] ?? '').toString();
        pending = back['pending'] == true;
        final dp = (back['defaultPreset'] ?? '').toString();
        if (dp.isNotEmpty) _defaultPreset = dp;
      } catch (_) {
        verified = '';
      }
      if (!mounted) return;
      if (applied != preset || (verified.isNotEmpty && verified != preset)) {
        final shown = verified.isNotEmpty ? verified : applied;
        setState(() {
          if (shown.isNotEmpty) _current = shown;
          _pendingPreset = pending;
          _stale = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(shown.isEmpty || shown == preset
                ? '还没确认改好，引擎没读回新档位，点重试或再点一次这一档'
                : '没改成，现在还是「${_label(shown)}」，再点一次想选的档试试')));
        return;
      }
      final unconfirmed = verified.isEmpty;
      setState(() {
        _current = unconfirmed ? applied : verified;
        _pendingPreset = pending;
        _stale = unconfirmed;
      });
      final cached = await PermissionCache.save(
          current: _current, defaultPreset: _defaultPreset, log: _log);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(!cached
                ? '引擎那边改好了，但本机记录没存上，重进会向引擎确认'
                : unconfirmed
                    ? '改好了，引擎还没读回确认，重进会再确认'
                    : _pendingPreset
                        ? '改好了，新聊天开始时生效'
                        : '改好了')));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _stale = true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('没改成：${XiApiException.fromError(e).message}')));
    } finally {
      if (mounted) setState(() => _busyPreset = '');
    }
  }

  String _label(String key) {
    for (final p in _presets) {
      if (p.$1 == key) return p.$2;
    }
    // 未知档位不露内部英文名
    return '还不知道';
  }

  /// 审批工具名说人话：内部英文名不直露给普通用户，
  /// 已经是中文的记录（如「改文件」）原样显示。
  String _toolLabel(dynamic raw) {
    final name = (raw ?? '').toString().trim();
    if (name.isEmpty) return '做一件事';
    if (RegExp(r'[\u4e00-\u9fff]').hasMatch(name)) return name;
    final n = name.toLowerCase();
    if (n.contains('bash') || n.contains('shell') || n.contains('exec')) {
      return '跑命令';
    }
    if (n.contains('write') || n.contains('edit') || n.contains('patch')) {
      return '改文件';
    }
    if (n.contains('delete') || n.contains('remove')) return '删东西';
    if (n.contains('read')) return '看文件';
    if (n.contains('search') || n.contains('grep') || n.contains('glob')) {
      return '找东西';
    }
    if (n.contains('fetch') || n.contains('web') || n.contains('browse')) {
      return '上网查东西';
    }
    if (n.contains('phone')) return '动手机';
    if (n.contains('install')) return '装东西';
    return '做一件事';
  }

  (String, IconData, Color) _decision(dynamic d, XiPalette xi) =>
      switch (d.toString()) {
        'allowed-once' => ('允许了', Icons.check_rounded, xi.accent),
        'rejected' => ('拒绝了', Icons.close_rounded, xi.danger),
        'cancelled' => ('收回了', Icons.undo_rounded, xi.muted),
        _ => (d.toString(), Icons.help_outline_rounded, xi.muted),
      };

  Future<void> _detail(Map<String, dynamic> it) async {
    final xi = context.xi;
    final (label, icon, color) = _decision(it['decision'], xi);
    final reason = (it['displayReason'] ?? '').toString().isNotEmpty
        ? (it['displayReason']).toString()
        : (it['reason'] ?? '').toString();
    final time = _time(it['at']);
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 72,
                child: Text(k,
                    style: TextStyle(fontSize: XiType.label, color: xi.muted))),
            Expanded(
                child: Text(v,
                    style:
                        TextStyle(fontSize: XiType.bodySmall, color: xi.text))),
          ]),
        );
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: icon,
        title: const Text('审批详情'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row('想做的事', _toolLabel(it['toolName'])),
            row('结果', label),
            if (time.isNotEmpty) row('时间', time),
            row('怎么批的', it['auto'] == true ? '同类事 30 分钟内放行，自动通过' : '你当场点的'),
            row('原因', reason.isEmpty ? '当时没写原因' : reason),
          ],
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
        ],
      ),
    );
  }

  String _time(dynamic at) {
    final ms = at is num ? at.toInt() : int.tryParse('${at ?? ''}') ?? 0;
    if (ms <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return '今天 $hh:$mm';
    }
    return '${t.month}月${t.day}日 $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final status = EngineStatus.I.label(offlineSuffix: '本机记录');
    return XiAuroraBackground(
      child: Scaffold(
        appBar: AppBar(
            title: Text('权限',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(children: [
              XiStatusPill(tr(status),
                  tone: _online ? XiTone.ok : XiTone.neutral,
                  icon:
                      _online ? Icons.check_rounded : Icons.cloud_off_outlined),
              const Spacer(),
              if (_checked && (!_online || _stale))
                XiSecondaryButton(
                    label: tr(_retrying ? '重试中…' : '重试'),
                    onTap: _retrying ? null : _retry),
            ]),
            const SizedBox(height: 14),
            XiSectionTitle(tr('这个聊天能做多少'),
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
            Opacity(
              opacity: _online ? 1 : 0.55,
              child: XiGroupCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < _presets.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 62, color: xi.line),
                    // 当前档蓝绿染色底（成品图），放手干图标红色提醒
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: _current == _presets[i].$1
                            ? XiGlass.selectedFill
                            : Colors.transparent,
                      ),
                      child: XiListRow(
                        leading: TideIconCircle(
                            child: Icon(_presets[i].$4,
                                size: XiIconSize.md,
                                color: _presets[i].$1 == 'danger-full-access'
                                    ? xi.danger
                                    : xi.text)),
                        title: tr(_presets[i].$2),
                        subtitle: tr(_presets[i].$3),
                        showChevron: false,
                        trailing: _busyPreset == _presets[i].$1
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : _current == _presets[i].$1
                                ? XiStatusPill(tr('当前'), tone: XiTone.ok)
                                : null,
                        onTap: _online ? () => _pick(_presets[i].$1) : null,
                      ),
                    ),
                  ],
                ]),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                [
                  if (_checked && !_online) '连上引擎才能改档，下面是上次的记录',
                  if (_online && _stale)
                    '已连接，但权限刚才没确认到，下面是本机记录；点重试拉最新，或再点一次想选的档重新应用',
                  if (_checked && _online && !_stale && _current.isEmpty)
                    '还不知道现在是哪一档，选一个就定下来',
                  if (_pendingPreset) '这一档会在新聊天开始时生效',
                  if (_defaultPreset.isNotEmpty)
                    '新聊天默认「${_label(_defaultPreset)}」',
                  '手机操控也走这套确认',
                ].join(' · '),
                style: TextStyle(fontSize: XiType.label, color: xi.muted),
              ),
            ),
            const SizedBox(height: 18),
            XiSectionTitle(tr('手机操控'),
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: AnimatedBuilder(
                animation: AppPrefs.I,
                builder: (_, __) => XiListRow(
                  leading: const TideIconCircle(
                      child: Icon(Icons.shield_outlined, size: XiIconSize.md)),
                  title: tr('敏感 App 名单'),
                  subtitle: tr('点选已装应用勾选；名单里的不读屏、不截图、不点按、不打开'),
                  value:
                      '${kLockedSensitiveApps.length + customSensitiveApps(AppPrefs.I.sensitiveApps).length} ${tr('个')}',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const SensitiveAppsPage())),
                ),
              ),
            ),
            const SizedBox(height: 18),
            XiSectionTitle(tr('最近审批'),
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
            if (_log.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('还没有审批记录，需要你点头时会出现在这儿',
                    style: TextStyle(fontSize: XiType.label, color: xi.muted)),
              )
            else
              XiGroupCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < _log.length && i < 10; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 62, color: xi.line),
                    Builder(builder: (context) {
                      final it = _log[i];
                      final (label, icon, color) =
                          _decision(it['decision'], xi);
                      final time = _time(it['at']);
                      return XiListRow(
                        leading: TideIconCircle(
                            child:
                                Icon(icon, size: XiIconSize.md, color: color)),
                        title: tr(_toolLabel(it['toolName'])),
                        subtitle: [
                          tr(label),
                          if (it['auto'] == true) tr('30分钟内放行'),
                          if (time.isNotEmpty) time,
                        ].join(' · '),
                        onTap: () => _detail(it),
                      );
                    }),
                  ],
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
