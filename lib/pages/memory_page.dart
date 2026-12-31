import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../character/character.dart';
import '../memory/local_memory.dart';
import '../backup/import_export_ui.dart';
import '../our_days/our_days_cache.dart';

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
  List<Map<String, dynamic>> _items = const [];
  String _filter = 'all';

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
    // 本机记忆先显示，离线/引擎未就绪不转圈、不清空。
    await LocalMemoryStore.load();
    final local = _localItems();
    // 与我们的日子同一口径：离线先显示本机 + 上次缓存，不出现日子162记忆0
    final cached = await OurDaysCache.load(CharacterStore.I.profile.id);
    String norm(Object? t) =>
        (t ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');
    final seen0 = local.map((e) => norm(e['text'])).toSet();
    final initial = [
      ...local,
      ...cached.where((e) => seen0.add(norm(e['text']))),
    ];
    if (mounted) {
      setState(() {
        _items = initial;
      });
    }
    try {
      await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      final j = await XiApi.I.memory();
      if (!mounted) return;
      setState(() {
        final cid = CharacterStore.I.profile.id;
        final remote = (j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) {
          final owner = (e['characterId'] ?? '').toString();
          return owner == cid ||
              (owner.isEmpty && CharacterStore.I.isFirstCharacter);
        }).toList();
        String norm(Object? t) =>
            (t ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');
        final texts = local.map((e) => norm(e['text'])).toSet();
        _items = [...local, ...remote.where((e) => texts.add(norm(e['text'])))];
        _stale = false;
        OurDaysCache.save(cid, remote);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _items = initial;
          _stale = true;
        });
      }
    }
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    await _load();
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
    if (ok != true) return;
    try {
      if (m['local'] == true) {
        await LocalMemoryStore.remove((m['id'] ?? '').toString());
        await CharacterStore.I.applyToEngine(force: true);
        try {
          final j = await XiApi.I.memory();
          for (final e in (j['items'] as List? ?? const [])) {
            if (e is Map &&
                (e['text'] ?? '').toString() == (m['text'] ?? '').toString()) {
              await XiApi.I.memoryDelete((e['id'] ?? '').toString());
            }
          }
        } catch (_) {}
      } else {
        await XiApi.I.memoryDelete((m['id'] ?? '').toString());
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没删成：$e')));
      }
    }
  }

  /// 新增/编辑共用弹窗；editing 非空时预填原文。
  Future<void> _edit({Map<String, dynamic>? editing}) async {
    final ctl =
        TextEditingController(text: (editing?['text'] ?? '').toString());
    final res = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        icon:
            editing == null ? Icons.bookmark_add_outlined : Icons.edit_outlined,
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
              maxLines: 3,
              decoration: const InputDecoration(hintText: '比如：我喜欢喝热美式，不吃香菜'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: Text(editing == null ? '记住' : '保存')),
        ],
      ),
    );
    if (res == null || res.isEmpty) return;
    try {
      if (editing == null) {
        await LocalMemoryStore.add(res,
            characterId: CharacterStore.I.profile.id);
      } else {
        await LocalMemoryStore.update((editing['id'] ?? '').toString(), res);
      }
      await CharacterStore.I.applyToEngine(force: true);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没记住：$e')));
      }
    }
  }

  String _date(dynamic v) {
    if (v is String && v.length >= 10) return v.substring(0, 10);
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final shown = _items.where((m) {
      final tags =
          (m['tags'] as List? ?? const []).map((e) => e.toString()).toList();
      final manual = m['local'] == true || tags.contains('手动');
      if (_filter == 'manual') return manual;
      if (_filter == 'auto') return !manual;
      return true;
    }).toList();
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(
        title: const Text('记忆'),
        actions: [
          IconButton(
              tooltip: '导入记忆 / 角色包',
              onPressed: () async {
                await ImportExportUi.importFromFile(context);
                if (mounted) await _load();
              },
              icon: const Icon(Icons.file_download_outlined)),
          IconButton(
              tooltip: '让角色记住一件事',
              onPressed: () => _edit(),
              icon: const Icon(Icons.add)),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                TideCapsuleTag(
                  EngineStatus.I.isChecking
                      ? '确认中 · 本机记忆'
                      : EngineStatus.I.label(offlineSuffix: '本机记忆'),
                  filled: _online,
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
              ],
            ),
          ),
          if (EngineStatus.I.isOffline || (_online && _stale))
            TideCard(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                        _online
                            ? '已连接，但记忆刚才没拉到，先看本机记忆。'
                            : '引擎还没连上，先看本机记忆，记的也存在本机。',
                        style: TextStyle(
                            fontSize: 13, height: 1.4, color: xi.text)),
                  ),
                  const SizedBox(width: 10),
                  TidePillButton(
                    label: _retrying ? '重试中…' : '重试',
                    small: true,
                    onTap: _retrying ? null : _retry,
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                for (final f in [
                  ('all', '全部'),
                  ('auto', '自己记的'),
                  ('manual', '我让记的'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f.$2, style: const TextStyle(fontSize: 12)),
                      selected: _filter == f.$1,
                      onSelected: (_) => setState(() => _filter = f.$1),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_items.isEmpty ? '本机还没有记忆' : '这一类还没有',
                            style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 12),
                        TidePillButton(
                          label: '让角色记住一件事',
                          small: true,
                          onTap: () => _edit(),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: shown.length,
                    itemBuilder: (_, i) {
                      final m = shown[i];
                      final date = _date(m['at']);
                      return TideCard(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((m['text'] ?? '').toString(),
                                      style: TextStyle(
                                          fontSize: 14,
                                          height: 1.45,
                                          color: xi.text)),
                                  if (date.isNotEmpty ||
                                      (m['category'] ?? '')
                                          .toString()
                                          .isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                          [
                                            if ((m['category'] ?? '')
                                                .toString()
                                                .isNotEmpty)
                                              (m['category']).toString(),
                                            if (date.isNotEmpty) date
                                          ].join(' · '),
                                          style: TextStyle(
                                              fontSize: 11, color: xi.muted)),
                                    ),
                                ],
                              ),
                            ),
                            if (m['local'] == true)
                              IconButton(
                                tooltip: '改这条记忆',
                                onPressed: () => _edit(editing: m),
                                icon: Icon(Icons.edit_outlined,
                                    size: 20, color: xi.muted),
                              ),
                            IconButton(
                              tooltip: '忘了这条',
                              onPressed: () => _delete(m),
                              icon: Icon(Icons.delete_outline,
                                  size: 20, color: xi.muted),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    ));
  }
}
