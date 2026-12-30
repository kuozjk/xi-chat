import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../character/character.dart';
import '../memory/local_memory.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  bool _loading = true;
  String _err = '';
  List<Map<String, dynamic>> _items = const [];
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    CharacterStore.I.addListener(_onCharacterChanged);
    _load();
  }

  void _onCharacterChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    super.dispose();
  }

  Future<void> _load() async {
    await LocalMemoryStore.load();
    final local = LocalMemoryStore.forCharacter(CharacterStore.I.profile.id)
        .map((e) => {'id': e.id, 'text': e.text, 'category': '本机记忆', 'local': true})
        .toList();
    await XiAutoLogin.ensure();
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
            })
            .toList();
        final texts = local.map((e) => e['text']).toSet();
        _items = [...local, ...remote.where((e) => !texts.contains((e['text'] ?? '').toString()))];
        _loading = false;
        _err = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _items = local;
          _loading = false;
          _err = local.isEmpty ? '引擎还没连上，但可以先记在本机。' : '';
        });
      }
    }
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('忘了这条？'),
        content: Text((m['text'] ?? '').toString()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      if (m['local'] == true) { await LocalMemoryStore.remove((m['id'] ?? '').toString()); await CharacterStore.I.applyToEngine(force: true); try { final j=await XiApi.I.memory(); for (final e in (j['items'] as List? ?? const [])) { if (e is Map && (e['text']??'').toString()==(m['text']??'').toString()) await XiApi.I.memoryDelete((e['id']??'').toString()); } } catch (_) {} } else { await XiApi.I.memoryDelete((m['id'] ?? '').toString()); }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没删成：$e')));
      }
    }
  }

  Future<void> _add() async {
    final ctl = TextEditingController();
    String category = '角色记忆';
    final res = await showGlassDialog<(String, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('让角色记住一件事'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final c in ['角色记忆', '我们的日子', '记着的事', '日常'])
                    ChoiceChip(
                      label: Text(c, style: const TextStyle(fontSize: 11)),
                      selected: category == c,
                      onSelected: (_) => setS(() => category = c),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: ctl,
                autofocus: true,
                maxLines: 3,
                decoration: const InputDecoration(hintText: '比如：我喜欢喝热美式，不吃香菜'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, (ctl.text.trim(), category)),
                child: const Text('记住')),
          ],
        ),
      ),
    );
    if (res == null || res.$1.isEmpty) return;
    try {
      await LocalMemoryStore.add(res.$1, characterId: CharacterStore.I.profile.id); await CharacterStore.I.applyToEngine(force: true);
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
    return GlassRoot(child: Scaffold(
      appBar: AppBar(
        title: const Text('记忆'),
        actions: [
          IconButton(
              tooltip: '让角色记住一件事',
              onPressed: _add,
              icon: const Icon(Icons.add)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('这会儿读不到记忆（引擎更新后可用）：$_err',
                            textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('再试')),
                      ],
                    ),
                  ),
                )
              : Builder(builder: (context) {
                  final shown = _items.where((m) {
                    final tags = (m['tags'] as List? ?? const []).map((e) => e.toString()).toList();
                    final manual = tags.contains('手动');
                    if (_filter == 'manual') return manual;
                    if (_filter == 'auto') return !manual;
                    return true;
                  }).toList();
                  return Column(
                    children: [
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
                                child: Text('这一类还没有',
                                    style: TextStyle(color: xi.muted)))
                            : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final m = shown[i];
                        final date = _date(m['at']);
                        return TideCard(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((m['text'] ?? '').toString(),
                                        style: TextStyle(
                                            fontSize: 14, height: 1.45, color: xi.text)),
                                    if (date.isNotEmpty || (m['category'] ?? '').toString().isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                            [if ((m['category'] ?? '').toString().isNotEmpty) (m['category']).toString(), if (date.isNotEmpty) date].join(' · '),
                                            style:
                                                TextStyle(fontSize: 11, color: xi.muted)),
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '忘了这条',
                                onPressed: () => _delete(m),
                                icon: Icon(Icons.delete_outline, size: 20, color: xi.muted),
                              ),
                            ],
                          ),
                        );
                      },
                        ),
                      ),
                    ],
                  );
                }),
    ));
  }
}
