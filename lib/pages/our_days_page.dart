import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../character/character.dart';
import '../memory/local_memory.dart';
import '../memory/memory_merge.dart';
import '../our_days/memory_sync.dart';
import '../our_days/our_days_cache.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'memory_page.dart';

/// 我们的日子：当前角色的真实回忆按日期分组排成时间线。
/// 本机记忆和上次缓存先显示，离线不转圈；连上引擎再合并远端。
class OurDaysPage extends StatefulWidget {
  const OurDaysPage({super.key});

  @override
  State<OurDaysPage> createState() => _OurDaysPageState();
}

class _OurDaysPageState extends State<OurDaysPage> {
  List<Map<String, dynamic>> _items = const [];
  // 连接状态只认 EngineStatus；_stale 表示下面是本机回忆、没拉到最新。
  bool get _online => EngineStatus.I.isConnected;
  bool get _checked => EngineStatus.I.isChecked;
  bool _stale = true;
  bool _busy = false;
  String _loadedCharacterId = '';
  bool _loadPending = false;
  final _staleRetry = StaleRetry();

  @override
  void initState() {
    super.initState();
    CharacterStore.I.addListener(_onCharacterChanged);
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
    CharacterStore.I.removeListener(_onCharacterChanged);
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  void _onCharacterChanged() {
    if (mounted && CharacterStore.I.profile.id != _loadedCharacterId) {
      _init();
    }
  }

  List<Map<String, dynamic>> _localItems(String cid) =>
      LocalMemoryStore.forCharacter(cid)
          .map((e) => {
                'id': e.id,
                'text': e.text,
                'at': e.createdAt,
                'category': '本机记忆',
                'characterId': cid,
                'local': true,
              })
          .toList();

  Future<void> _init() async {
    final cid = CharacterStore.I.profile.id;
    _loadedCharacterId = cid;
    await LocalMemoryStore.load();
    final cached = await OurDaysCache.load(cid);
    if (!mounted || cid != CharacterStore.I.profile.id) return;
    setState(() {
      _items = _merged(_localItems(cid), cached);
      _stale = true;
    });
    await _load();
  }

  Future<void> _load() async {
    if (_busy) {
      _loadPending = true; // 切角色/重连时排队，不吞掉
      return;
    }
    final cid = CharacterStore.I.profile.id;
    _loadedCharacterId = cid;
    setState(() => _busy = true);
    if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
    List<Map<String, dynamic>>? remote;
    try {
      final j = await XiApi.I.memory();
      remote = filterMemoryOwner(
          (j['items'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e)),
          characterId: cid,
          isMain: CharacterStore.I.isMainCharacter);
    } catch (_) {}
    if (remote != null) {
      // 离线改/删待办连上先补删，没删成的继续藏着不复活。
      remote = await MemorySync.flushPending(
          cid, remote, CharacterStore.I.isMainCharacter);
    }
    if (remote != null) OurDaysCache.save(cid, remote);
    if (!mounted) return;
    if (cid != CharacterStore.I.profile.id) {
      // 旧角色结果作废，但 busy 必须解开并补拉新角色
      // （以前直接 return，_busy 永远 true，页面再也刷不动）
      _busy = false;
      _loadPending = false;
      _load();
      return;
    }
    setState(() {
      if (remote != null) {
        _items = _merged(_localItems(cid), remote);
      }
      _stale = remote == null;
      _busy = false;
    });
    if (_loadPending) {
      _loadPending = false;
      _load();
    } else if (_stale) {
      if (_staleRetry.claim()) {
        _load();
      } else if (EngineStatus.I.isOffline) {
        XiAutoLogin.ensure();
      }
    }
  }

  String _keyOf(Map<String, dynamic> m) =>
      (m['text'] ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');

  /// 与记忆页同一口径（memory_merge.dart）：本机全数、
  /// 远端同文去重；同文时日期取更早的那次，天数不算短。
  List<Map<String, dynamic>> _merged(
      List<Map<String, dynamic>> local, List<Map<String, dynamic>> remote) {
    final earliest = <String, Object?>{};
    for (final e in [...local, ...remote]) {
      final key = _keyOf(e);
      if (key.isEmpty) continue;
      final old = earliest[key];
      if (old == null || (_ts(e) > 0 && _ts(e) < _ts({'at': old}))) {
        earliest[key] = e['at'];
      }
    }
    final out = [
      for (final e in mergeMemoryItems(local, remote))
        {...e, if (earliest[_keyOf(e)] != null) 'at': earliest[_keyOf(e)]},
    ]..sort((a, b) {
        final t = _ts(b).compareTo(_ts(a));
        if (t != 0) return t;
        return _keyOf(a).compareTo(_keyOf(b));
      });
    return out;
  }

  int _ts(Map<String, dynamic> m) {
    final v = m['at'] ?? m['createdAt'] ?? m['updatedAt'];
    if (v is num) {
      final n = v.toInt();
      // 有的引擎给秒级时间戳，统一成毫秒再算日期。
      return n > 0 && n < 100000000000 ? n * 1000 : n;
    }
    return DateTime.tryParse(v?.toString() ?? '')?.millisecondsSinceEpoch ?? 0;
  }

  String _dateLabel(int ts) {
    if (ts <= 0) return '以前';
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (d.year == now.year) return '${d.month}月${d.day}日';
    return '${d.year}年${d.month}月${d.day}日';
  }

  String _fullDate(int ts) {
    if (ts <= 0) return '以前记下的';
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${d.year}年${d.month}月${d.day}日 $hh:$mm';
  }

  int? get _days {
    final ts = _items.map(_ts).where((t) => t > 0).toList();
    if (ts.isEmpty) return null;
    final first =
        DateTime.fromMillisecondsSinceEpoch(ts.reduce((a, b) => a < b ? a : b));
    final now = DateTime.now();
    final diff = DateTime(now.year, now.month, now.day)
        .difference(DateTime(first.year, first.month, first.day))
        .inDays;
    // 第一天就是在一起第 1 天，不显示 0 天。
    return diff < 0 ? 1 : diff + 1;
  }

  String _categoryLabel(Object? v) {
    final c = (v ?? '').toString().trim();
    if (c.isEmpty || c == '本机记忆' || c.length > 8) return '';
    return RegExp(r'[\u4e00-\u9fff]').hasMatch(c) ? c : '';
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _editItem(Map<String, dynamic> m) async {
    final ctl = TextEditingController(text: (m['text'] ?? '').toString());
    var error = '';
    final res = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => XiDialog(
          icon: Icons.edit_outlined,
          title: const Text('改这条回忆'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('和记忆页是同一条，改好两边一起变。',
                  style: TextStyle(fontSize: 12, color: context.xi.muted)),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                autofocus: true,
                maxLines: 4,
                maxLength: 500,
                onChanged: (_) {
                  if (error.isNotEmpty) setLocal(() => error = '');
                },
                decoration:
                    InputDecoration(errorText: error.isEmpty ? null : error),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
            FilledButton(
                onPressed: () {
                  final v = ctl.text.trim();
                  if (v.isEmpty) {
                    setLocal(() => error = '先写点内容');
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: const Text('保存')),
          ],
        ),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 500), ctl.dispose);
    if (res == null || res.isEmpty || !mounted) return;
    if (_items.any((e) =>
        MemorySync.norm(e['text']) == MemorySync.norm(res) &&
        MemorySync.norm(e['text']) != MemorySync.norm(m['text']))) {
      _snack('已经有这样一条回忆了，不重复记');
      return;
    }
    final cid = CharacterStore.I.profile.id;
    try {
      final (localOk, synced) = await MemorySync.edit(
          cid: cid,
          item: m,
          newText: res,
          includeLegacy: CharacterStore.I.isMainCharacter);
      await CharacterStore.I.applyToEngine(force: true);
      await _init();
      _snack(!localOk
          ? '没存上，再试一次'
          : synced
              ? '改好了，记忆页那边也一起改了'
              : '已在本机改好，连上引擎后会自动同步旧条删除，不会再冒出来');
    } catch (_) {
      await _init();
      _snack('没改成，再试一次');
    }
  }

  Future<void> _deleteItem(Map<String, dynamic> m) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline,
        danger: true,
        title: const Text('忘了这条回忆？'),
        content: Text('${(m['text'] ?? '').toString()}\n\n删掉后记忆页那边也一起没了，找不回来。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cid = CharacterStore.I.profile.id;
    try {
      final (localOk, synced) = await MemorySync.delete(
          cid: cid, item: m, includeLegacy: CharacterStore.I.isMainCharacter);
      await CharacterStore.I.applyToEngine(force: true);
      await _init();
      _snack(!localOk
          ? '没删干净，再试一次'
          : synced
              ? '已删掉'
              : '已在本机删掉，连上引擎后会自动同步删除，不会再冒出来');
    } catch (_) {
      await _init();
      _snack('没删成，再试一次');
    }
  }

  /// 详情弹窗三按钮专用：XiDialog 把 actions 三等分，每格只有约 70px，
  /// TidePillButton 左右各 20 padding + 省略号截断，大字号下文字被
  /// 截没（真机只剩空胶囊）。这里小 padding + FittedBox 缩放保全字，
  /// 窄到什么程度三个按钮都有可见文字。
  Widget _detailAction(BuildContext context, String label,
      {bool primary = false, required VoidCallback onTap}) {
    final xi = context.xi;
    final shape = StadiumBorder(
      side: primary ? BorderSide.none : BorderSide(color: xi.line),
    );
    return Semantics(
      button: true,
      label: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: shape,
            gradient: primary
                ? LinearGradient(colors: [xi.primary, xi.accent])
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: shape,
              onTap: onTap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            // 主按钮是亮青渐变，必须深字；近白字在亮底上
                            // 看不见（大字号弹窗「删掉」空胶囊根源）
                            color: primary
                                ? const Color(0xFF04211D)
                                : xi.text)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showDetail(Map<String, dynamic> m) {
    final text = (m['text'] ?? '').toString().trim();
    final category = _categoryLabel(m['category']);
    showGlassDialog<void>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.history_rounded,
        title: const Text('这条回忆'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(spacing: XiSpace.sm, runSpacing: XiSpace.sm, children: [
              TideCapsuleTag(_fullDate(_ts(m)), small: true),
              TideCapsuleTag(m['local'] == true ? '本机记忆' : '引擎记忆', small: true),
              if (category.isNotEmpty) TideCapsuleTag(category, small: true),
            ]),
            const SizedBox(height: XiSpace.md),
            Text(text),
          ],
        ),
        actions: [
          _detailAction(ctx, '关闭', onTap: () => Navigator.pop(ctx)),
          _detailAction(ctx, '改这条', onTap: () {
            Navigator.pop(ctx);
            _editItem(m);
          }),
          _detailAction(ctx, '删掉', primary: true, onTap: () {
            Navigator.pop(ctx);
            _deleteItem(m);
          }),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final offline = _checked && !_online;
    final days = _days;
    // 同一天的回忆归一组，日期只出现一次，不再每条重复一遍。
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final e in _items) {
      groups.putIfAbsent(_dateLabel(_ts(e)), () => []).add(e);
    }
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(
          title: Text('我们的日子',
              style: const TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
        children: [
          // 头部只留：在一起几天 + 几条回忆 + 状态；不再放假箭头和重复副标题
          TideCard(
            tier: XiGlassTier.hero,
            radius: XiRadius.hero,
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('和${CharacterStore.I.profile.name}在一起',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: XiType.label, color: xi.muted)),
                          const SizedBox(height: XiSpace.xs),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(days == null ? '—' : '$days',
                                  style: TextStyle(
                                      fontSize: 44,
                                      fontWeight: FontWeight.w700,
                                      color: xi.text)),
                              const SizedBox(width: XiSpace.xs),
                              Text('天',
                                  style: TextStyle(
                                      fontSize: XiType.body, color: xi.muted)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    TideCapsuleTag('${_items.length} 条回忆'),
                  ],
                ),
                const SizedBox(height: XiSpace.md),
                Row(children: [
                  TideCapsuleTag(
                    EngineStatus.I.label(offlineSuffix: '本机回忆'),
                    filled: _online,
                    icon: _online
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_outlined,
                  ),
                  if (offline || (_online && _stale)) ...[
                    const Spacer(),
                    TidePillButton(
                      label: _busy ? '重试中…' : '重试',
                      small: true,
                      onTap: _busy ? null : _load,
                    ),
                  ],
                ]),
              ],
            ),
          ),
          if (_online && _stale) ...[
            const SizedBox(height: XiSpace.sm),
            Text('已连接，但回忆刚才没拉到，下面是本机回忆',
                style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          ],
          const SizedBox(height: XiSpace.lg),
          if (_items.isEmpty)
            TideCard(
              padding: const EdgeInsets.all(XiSpace.xl),
              child: Column(children: [
                Icon(Icons.history_rounded,
                    size: XiIconSize.xl, color: xi.muted),
                const SizedBox(height: XiSpace.md),
                Text('还没有记下的回忆',
                    style: TextStyle(
                        fontSize: XiType.emphasis,
                        fontWeight: FontWeight.w600,
                        color: xi.text)),
                const SizedBox(height: XiSpace.xs),
                Text('聊着聊着记下的事，会按日子排在这里',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: XiType.bodySmall, color: xi.muted)),
                const SizedBox(height: XiSpace.lg),
                TidePillButton(
                  label: '去记一件事',
                  small: true,
                  onTap: () async {
                    await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MemoryPage()));
                    if (mounted) _init();
                  },
                ),
              ]),
            )
          else
            for (final entry in groups.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    XiSpace.xs, XiSpace.sm, XiSpace.xs, XiSpace.sm),
                child: Row(children: [
                  Container(
                    width: XiSpace.sm,
                    height: XiSpace.sm,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, color: xi.primary),
                  ),
                  const SizedBox(width: XiSpace.sm),
                  Text(entry.key,
                      style: TextStyle(
                          fontSize: XiType.label,
                          fontWeight: FontWeight.w600,
                          color: xi.muted)),
                  const SizedBox(width: XiSpace.sm),
                  Expanded(child: Divider(color: xi.line, height: 1)),
                ]),
              ),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: Column(children: [
                  for (var i = 0; i < entry.value.length; i++) ...[
                    if (i > 0)
                      Divider(
                          height: 1,
                          color: xi.line,
                          indent: XiSpace.lg,
                          endIndent: XiSpace.lg),
                    _memoryRow(context, entry.value[i]),
                  ],
                ]),
              ),
              const SizedBox(height: XiSpace.sm),
            ],
        ],
      ),
    ));
  }

  Widget _memoryRow(BuildContext context, Map<String, dynamic> m) {
    final xi = context.xi;
    final text = (m['text'] ?? '').toString().trim();
    // 列表只显示前两行，完整内容点开详情看，不再标题截断加引文重复一遍。
    return InkWell(
      onTap: () => _showDetail(m),
      borderRadius: BorderRadius.circular(XiRadius.small),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: XiSpace.lg, vertical: XiSpace.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TideIconCircle(
                child: Icon(Icons.auto_awesome_outlined,
                    size: XiIconSize.xs, color: xi.primary)),
            const SizedBox(width: XiSpace.md),
            Expanded(
              child: Text(text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: XiType.body, height: 1.45, color: xi.text)),
            ),
            IconButton(
              tooltip: '改这条回忆',
              onPressed: () => _editItem(m),
              icon: Icon(Icons.edit_outlined,
                  size: XiIconSize.md, color: xi.muted),
            ),
            IconButton(
              tooltip: '删掉这条回忆',
              onPressed: () => _deleteItem(m),
              icon: Icon(Icons.delete_outline,
                  size: XiIconSize.md, color: xi.muted),
            ),
          ],
        ),
      ),
    );
  }
}
