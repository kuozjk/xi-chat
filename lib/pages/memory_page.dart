import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../character/character.dart';
import '../memory/local_memory.dart';
import '../memory/memory_merge.dart';
import '../our_days/memory_sync.dart';
import '../our_days/our_days_cache.dart';
import 'role_model_ui.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  // 连接状态只认 EngineStatus；_stale 表示只显示本机记忆。
  bool get _online => EngineStatus.I.isConnected;
  bool _stale = true;
  bool _fetching = false;
  bool _retrying = false;
  // 上次拉取引擎记忆失败的真原因（人话），横幅里直接说清，不只说「没拉到」。
  String? _loadError;
  Future<void>? _loadFuture;
  List<Map<String, dynamic>> _items = const [];
  String _filter = 'all';
  String _query = '';
  bool _loadAgain = false;
  bool _loadAgainForce = false;
  int _loadGen = 0;
  final _searchCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    CharacterStore.I.addListener(_onCharacterChanged);
    EngineStatus.I.addListener(_onEngineStatus);
    // 先同步显示内存里的本机记忆，文件/引擎确认在后台进行，不只转圈。
    _items = _localItems();
    _load();
  }

  void _onCharacterChanged() {
    if (mounted) _load();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_fetching) _load();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    CharacterStore.I.removeListener(_onCharacterChanged);
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  List<Map<String, dynamic>> _localItems() =>
      LocalMemoryStore.forCharacter(CharacterStore.I.profile.id)
          .map((e) => {
                'id': e.id,
                'text': e.text,
                'category': '本机记忆',
                'local': true,
                'at': DateTime.fromMillisecondsSinceEpoch(e.createdAt)
                    .toIso8601String(),
              })
          .toList();

  Future<void> _load({bool force = false}) {
    if (_fetching) {
      if (force) _loadAgainForce = true;
      // 已有一次在拉：排队再拉一次，并把同一份 Future 给调用方，
      // 点「重试」会真等到这次结果出来才停，不会假装重试完了。
      _loadAgain = true;
      return _loadFuture ?? Future<void>.value();
    }
    _fetching = true;
    final f = () async {
      try {
        var f = force;
        do {
          _loadAgain = false;
          await _loadInner(force: f);
          f = _loadAgainForce;
          _loadAgainForce = false;
        } while (_loadAgain && mounted);
      } finally {
        _fetching = false;
        _loadFuture = null;
      }
    }();
    _loadFuture = f;
    return f;
  }

  /// 拉引擎记忆：cookie 失效（401）先自动重登再拉一次，
  /// 不让用户对着「没拉到」干点重试。
  Future<Map<String, dynamic>> _fetchRemote({bool force = false}) async {
    try {
      return await XiApi.I.memory(force: force);
    } on XiApiException catch (e) {
      if (e.kind != XiErrorKind.unauthorized) rethrow;
      await XiAutoLogin.ensure().timeout(const Duration(seconds: 10));
      return XiApi.I.memory(force: true);
    }
  }

  String _norm(Object? t) =>
      (t ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');

  int _stamp(Map<String, dynamic> m) {
    final v = m['at'];
    if (v is num) return v.toInt();
    return DateTime.tryParse((v ?? '').toString())?.millisecondsSinceEpoch ?? 0;
  }

  List<Map<String, dynamic>> _sorted(List<Map<String, dynamic>> items) {
    final out = List<Map<String, dynamic>>.of(items);
    out.sort((a, b) {
      final d = _stamp(b).compareTo(_stamp(a));
      return d != 0
          ? d
          : (a['text'] ?? '')
              .toString()
              .compareTo((b['text'] ?? '').toString());
    });
    return out;
  }

  bool _isManual(Map<String, dynamic> m) {
    final tags =
        (m['tags'] as List? ?? const []).map((e) => e.toString()).toList();
    return m['local'] == true || tags.contains('手动');
  }

  Future<void> _loadInner({bool force = false}) async {
    final gen = ++_loadGen;
    final cid = CharacterStore.I.profile.id;
    bool current() =>
        mounted && gen == _loadGen && CharacterStore.I.profile.id == cid;
    // 本机记忆先显示，离线/引擎未就绪不转圈、不清空。
    await LocalMemoryStore.load();
    if (!current()) return;
    final local = _localItems();
    // 与我们的日子同一口径：离线先显示本机 + 上次缓存，不出现日子162记忆0
    final cached = await OurDaysCache.load(cid);
    if (!current()) return;
    final initial = _sorted(mergeMemoryItems(local, cached));
    setState(() {
      _items = initial;
    });
    try {
      await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      final j = await _fetchRemote(force: force);
      if (!current()) return;
      var remote = filterMemoryOwner(
          (j['items'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e)),
          characterId: cid,
          isMain: CharacterStore.I.isMainCharacter);
      // 离线改/删的待办（按 id 和按文字）：连上先补删，删成才清待办，
      // 没删成的继续藏着，引擎同文副本不会复活。
      remote = await MemorySync.flushPending(
          cid, remote, CharacterStore.I.isMainCharacter);
      if (!current()) return;
      setState(() {
        _items = _sorted(mergeMemoryItems(local, remote));
        // 拉到了（含引擎如实回的真空）：横幅撤掉，0 条就是真 0 条。
        _stale = false;
        _loadError = null;
      });
      await OurDaysCache.save(cid, remote);
    } catch (e) {
      if (current()) {
        setState(() {
          _items = initial;
          _stale = true;
          _loadError = e is XiApiException ? e.message : '引擎没回话';
        });
      }
    }
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await _load(force: true);
    if (mounted) setState(() => _retrying = false);
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline,
        danger: true,
        title: const Text('忘了这条？'),
        content: Text((m['text'] ?? '').toString()),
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
    // 先从页面拿掉，同步在后台做；慢/离线也不会像点了没反应。
    setState(() => _items = _items
        .where((e) => e['id'] != m['id'] || e['local'] != m['local'])
        .toList());
    final cid = CharacterStore.I.profile.id;
    try {
      final (localOk, synced) = await MemorySync.delete(
          cid: cid, item: m, includeLegacy: CharacterStore.I.isMainCharacter);
      await CharacterStore.I.applyToEngine(force: true);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(!localOk
                ? '没删干净，再试一次'
                : synced
                    ? '已删掉'
                    : '已在本机删掉，连上引擎后会自动同步删除，不会再冒出来')));
      }
    } catch (_) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没删成，再试一次')));
      }
    }
  }

  /// 新增/编辑共用弹窗；引擎/缓存记忆也能改，改完转成本机记忆，
  /// 旧条同步删掉，不会出现新旧两条。
  Future<void> _edit({Map<String, dynamic>? editing}) async {
    final initial = (editing?['text'] ?? '').toString();
    final ctl = TextEditingController(text: initial)
      ..selection = TextSelection.collapsed(offset: initial.length);
    var error = '';
    final res = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => XiDialog(
          icon: editing == null
              ? Icons.bookmark_add_outlined
              : Icons.edit_outlined,
          title: Text(editing == null ? '让角色记住一件事' : '改这条记忆'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(editing == null ? '记下来以后，聊天时会想起这件事。' : '改好保存，下一条回复就按新的来。',
                  style: TextStyle(fontSize: 12, color: context.xi.muted)),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                autofocus: true,
                minLines: 3,
                maxLines: 8,
                // 原记忆超 500 字时上限跟着原文走，打开编辑不截断
                maxLength: initial.length > 500 ? initial.length : 500,
                onChanged: (_) {
                  if (error.isNotEmpty) setLocal(() => error = '');
                },
                decoration: InputDecoration(
                  hintText: tr('比如：我喜欢喝热美式，不吃香菜'),
                  errorText: error.isEmpty ? null : error,
                ),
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
                child: Text(editing == null ? '记住' : '保存')),
          ],
        ),
      ),
    );
    // 弹窗退场动画还在用控制器，延后释放，避免真机红屏。
    Future<void>.delayed(const Duration(milliseconds: 500), ctl.dispose);
    if (res == null || res.isEmpty || !mounted) return;
    final cid = CharacterStore.I.profile.id;
    final duplicate = _items.any((e) =>
        _norm(e['text']) == _norm(res) &&
        (editing == null || e['id'] != editing['id']));
    if (duplicate) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这条已经记着了，不重复记')));
      return;
    }
    // 先把新内容显示出来，再落盘/同步；失败会重新加载并说明。
    setState(() {
      final optimistic = <String, dynamic>{
        'id': editing?['local'] == true
            ? editing!['id']
            : 'pending-${DateTime.now().millisecondsSinceEpoch}',
        'text': res,
        'category': '本机记忆',
        'local': true,
        'at': DateTime.now().toIso8601String(),
      };
      _items = _sorted([
        optimistic,
        ..._items.where((e) => editing == null || e['id'] != editing['id']),
      ]);
    });
    try {
      var synced = true;
      var localOk = true;
      if (editing == null) {
        await LocalMemoryStore.add(res, characterId: cid);
        // 明说要记这句：同文旧待办作废，别把新记的藏起来。
        await OurDaysCache.setHiddenText(cid, res, false);
        await LocalMemoryStore.load();
        localOk = LocalMemoryStore.forCharacter(cid)
            .any((e) => _norm(e.text) == _norm(res));
      } else {
        (localOk, synced) = await MemorySync.edit(
            cid: cid,
            item: editing,
            newText: res,
            includeLegacy: CharacterStore.I.isMainCharacter);
      }
      await CharacterStore.I.applyToEngine(force: true);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(!localOk
                ? '没存上，再试一次'
                : synced
                    ? (editing == null ? '记住了' : '改好了')
                    : '已在本机改好，连上引擎后会自动同步旧条删除，不会再冒出来')));
      }
    } catch (_) {
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没记住，再试一次')));
      }
    }
  }

  /// 引擎分类原文可能是内部英文词：只露看得懂的中文短分类。
  String _categoryLabel(Object? v) {
    final c = (v ?? '').toString().trim();
    if (c.isEmpty || c == '本机记忆' || c.length > 8) return '';
    return RegExp(r'[\u4e00-\u9fff]').hasMatch(c) ? c : '';
  }

  String _date(dynamic v) {
    final ms = _stamp({'at': v});
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  IconData _iconFor(Map<String, dynamic> m) {
    // 细线单色小图标只按真实分类/来源挑，不给记忆编类别。
    final cat = _categoryLabel(m['category']);
    if (cat.contains('吃') || cat.contains('喝') || cat.contains('口味')) {
      return Icons.restaurant_outlined;
    }
    if (cat.contains('学') || cat.contains('考')) return Icons.menu_book_outlined;
    if (cat.contains('睡') || cat.contains('作息')) {
      return Icons.nightlight_outlined;
    }
    if (cat.contains('照') || cat.contains('玩')) {
      return Icons.photo_camera_outlined;
    }
    return _isManual(m)
        ? Icons.push_pin_outlined
        : Icons.bookmark_border_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final autoCount = _items.where((m) => !_isManual(m)).length;
    final manualCount = _items.length - autoCount;
    final q = _norm(_query).toLowerCase();
    final shown = _items.where((m) {
      final manual = _isManual(m);
      if (_filter == 'manual' && !manual) return false;
      if (_filter == 'auto' && manual) return false;
      if (q.isEmpty) return true;
      final hay = [
        m['text'],
        m['category'],
        ...((m['tags'] as List? ?? const []).map((e) => e.toString())),
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
    return GlassRoot(
        child: Scaffold(
      appBar: Xi3Header(
        title: '记忆',
        subtitle: '聊天时会想起，随时能改和删',
        actions: [
          Xi3CircleButton(
              icon: Icons.add, label: '让角色记住一件事', onTap: () => _edit()),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Xi3Pill(
                  EngineStatus.I.isChecking
                      ? '确认中 · 本机记忆'
                      : EngineStatus.I.label(offlineSuffix: '本机记忆'),
                  kind: _online ? Xi3PillKind.outline : Xi3PillKind.neutral,
                  icon: _online
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_off_outlined,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('当前角色 · ${CharacterStore.I.profile.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                ),
                Text('共 ${_items.length} 条',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: xi.muted)),
              ],
            ),
          ),
          if (EngineStatus.I.isOffline || (_online && _stale))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Xi3Card(
                tier: Xi3Tier.row,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                          _online
                              ? '已连接，但记忆没拉到${_loadError == null ? '' : '：$_loadError'}先看本机记忆，点重试再拉一次。'
                              : '引擎还没连上，先看本机记忆，记的也存在本机。',
                          style: TextStyle(
                              fontSize: 13, height: 1.4, color: xi.text)),
                    ),
                    const SizedBox(width: 10),
                    Xi3Pill(_retrying ? '重试中…' : '重试',
                        kind: Xi3PillKind.outline,
                        onTap: _retrying ? null : _retry),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _searchCtl,
              onChanged: (v) => setState(() => _query = v),
              decoration: xi3Input(context,
                  hint: '搜记忆，比如：咖啡、考试',
                  prefixIcon:
                      Icon(Icons.search_rounded, size: 20, color: xi.muted),
                  suffixIcon: _query.isEmpty
                      ? IconButton(
                          tooltip: '刷新记忆',
                          onPressed: _retrying ? null : _retry,
                          icon: Icon(Icons.refresh_rounded,
                              size: 19, color: xi.muted))
                      : IconButton(
                          tooltip: '清掉搜索',
                          onPressed: () {
                            _searchCtl.clear();
                            setState(() => _query = '');
                          },
                          icon: Icon(Icons.close_rounded,
                              size: 19, color: xi.muted))),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
            child: Row(children: [
              Expanded(
                child: Xi3Segmented<String>(
                  options: const [
                    ('all', '全部'),
                    ('auto', '自己记的'),
                    ('manual', '我让记的'),
                  ],
                  value: _filter,
                  onChanged: (v) => setState(() => _filter = v),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 7, 18, 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  '自己记的 $autoCount · 我让记的 $manualCount${q.isEmpty ? '' : ' · 搜到 ${shown.length} 条'}',
                  style: TextStyle(fontSize: 12, color: xi.muted)),
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bookmark_border_rounded,
                              size: 34, color: xi.muted),
                          const SizedBox(height: 12),
                          Text(
                              _items.isEmpty
                                  // 没拉到时不许断言「还没有记忆」：引擎那份还不知道。
                                  ? (_stale ? '本机还没有记忆，引擎那份还没拉到' : '还没有记忆')
                                  : (q.isNotEmpty ? '没搜到这条记忆' : '这一类还没有'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: xi.muted)),
                        ],
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final m = shown[i];
                      final date = _date(m['at']);
                      final manual = _isManual(m);
                      return Xi3Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child:
                                  Icon(_iconFor(m), size: 21, color: xi.muted),
                            ),
                            const SizedBox(width: 13),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((m['text'] ?? '').toString(),
                                      style: TextStyle(
                                          fontSize: 14.5,
                                          height: 1.45,
                                          color: xi.text)),
                                  const SizedBox(height: 9),
                                  Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Xi3Pill(
                                            '${manual ? '我让记的' : '自己记的'} · ${m['local'] == true ? '本机' : '引擎'}',
                                            kind: Xi3PillKind.outline),
                                        Text(
                                            [
                                              if (_categoryLabel(m['category'])
                                                  .isNotEmpty)
                                                _categoryLabel(m['category']),
                                              if (date.isNotEmpty) date,
                                            ].join(' · '),
                                            style: TextStyle(
                                                fontSize: 11.5,
                                                color: xi.muted)),
                                      ]),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '改这条记忆',
                              onPressed: () => _edit(editing: m),
                              icon: Icon(Icons.edit_outlined,
                                  size: 19, color: xi.muted),
                            ),
                            IconButton(
                              tooltip: '忘了这条',
                              onPressed: () => _delete(m),
                              icon: Icon(Icons.delete_outline,
                                  size: 19, color: xi.muted),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 6, 16, 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Xi3PrimaryButton(label: '＋ 让角色记住一件事', onTap: () => _edit()),
              const SizedBox(height: 8),
              Text('记下来以后，聊天时会想起这件事',
                  style: TextStyle(fontSize: 12, color: xi.muted)),
            ]),
          ),
        ],
      ),
    ));
  }
}
