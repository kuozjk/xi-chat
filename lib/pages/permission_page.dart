import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../permission/permission_cache.dart';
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
  bool _fetching = false;
  bool _retrying = false;
  String _current = '';
  String _defaultPreset = '';
  List<Map<String, dynamic>> _log = const [];
  String _busyPreset = '';
  bool _pendingPreset = false;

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
    // 先上本机缓存，页面立刻有内容；再去引擎确认。
    final cache = await PermissionCache.load();
    if (mounted && _stale) {
      setState(() {
        if (_current.isEmpty) _current = cache.current;
        if (_defaultPreset.isEmpty) _defaultPreset = cache.defaultPreset;
        if (_log.isEmpty) _log = cache.log;
      });
    }
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.permission();
      var log = _log;
      try {
        final aj = await XiApi.I.approvals();
        log = (aj['log'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } catch (_) {
        // 审批记录拉不到就保留本机缓存，不清空
      }
      if (!mounted) return;
      setState(() {
        _stale = false;
        _current = (j['current'] ?? '').toString();
        _pendingPreset = j['pending'] == true;
        _defaultPreset = (j['defaultPreset'] ?? '').toString();
        _log = log;
      });
      await PermissionCache.save(
          current: _current, defaultPreset: _defaultPreset, log: _log);
    } catch (_) {
      if (!mounted) return;
      setState(() => _stale = true);
    }
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await _load();
    if (mounted) setState(() => _retrying = false);
  }

  Future<void> _pick(String preset) async {
    if (!_online || _busyPreset.isNotEmpty || preset == _current) return;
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
      setState(() {
        _current = (j['current'] ?? preset).toString();
        _pendingPreset = j['pending'] == true;
      });
      await PermissionCache.save(
          current: _current, defaultPreset: _defaultPreset, log: _log);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(
                content: Text(_pendingPreset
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
    return key;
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
            row('想做的事', (it['toolName'] ?? '工具').toString()),
            row('结果', label),
            if (time.isNotEmpty) row('时间', time),
            row('怎么批的', it['auto'] == true ? '这个聊天里放行，自动通过' : '你当场点的'),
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
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('权限')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(children: [
              TideCapsuleTag(status,
                  filled: _online,
                  icon:
                      _online ? Icons.check_rounded : Icons.cloud_off_outlined),
              const Spacer(),
              if (_checked && (!_online || _stale))
                TidePillButton(
                    label: _retrying ? '重试中…' : '重试',
                    small: true,
                    primary: false,
                    onTap: _retrying ? null : _retry),
            ]),
            const SizedBox(height: 14),
            TideSectionTitle('这个聊天能做多少',
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
            Opacity(
              opacity: _online ? 1 : 0.55,
              child: TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < _presets.length; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 62, color: xi.line),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(_presets[i].$4,
                              size: XiIconSize.md,
                              color: _presets[i].$1 == 'danger-full-access'
                                  ? xi.danger
                                  : xi.primary)),
                      title: _presets[i].$2,
                      subtitle: _presets[i].$3,
                      showChevron: false,
                      trailing: _busyPreset == _presets[i].$1
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : _current == _presets[i].$1
                              ? const TideCapsuleTag('当前', filled: true)
                              : null,
                      onTap: _online ? () => _pick(_presets[i].$1) : null,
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
                  if (_online && _stale) '已连接，但权限刚才没拉到，下面是本机记录，点重试拉最新',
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
            TideSectionTitle('最近审批',
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
            if (_log.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('还没有审批记录，需要你点头时会出现在这儿',
                    style: TextStyle(fontSize: XiType.label, color: xi.muted)),
              )
            else
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  for (var i = 0; i < _log.length && i < 10; i++) ...[
                    if (i > 0) Divider(height: 1, indent: 62, color: xi.line),
                    Builder(builder: (context) {
                      final it = _log[i];
                      final (label, icon, color) =
                          _decision(it['decision'], xi);
                      final time = _time(it['at']);
                      return TideListTile(
                        leading: TideIconCircle(
                            child:
                                Icon(icon, size: XiIconSize.md, color: color)),
                        title: (it['toolName'] ?? '工具').toString(),
                        subtitle: [
                          label,
                          if (it['auto'] == true) '本聊天放行',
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
