import '../widgets/tr_text.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../character/character.dart';
import '../widgets/glass.dart';

class PersonaPage extends StatefulWidget {
  const PersonaPage({super.key});

  @override
  State<PersonaPage> createState() => _PersonaPageState();
}

class _PersonaPageState extends State<PersonaPage> {
  bool _loading = true;
  String _err = '';
  String _name = '';
  String _text = '';
  String _mode = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // 人设以当前角色本地档案为准（隔离），引擎只是被推送的一份副本
    final ch = CharacterStore.I.profile;
    if (!mounted) return;
    setState(() {
      _name = ch.name;
      _text = ch.personaText;
      _mode = ch.template.name;
      _loading = false;
      _err = '';
    });
  }

  Future<void> _edit() async {
    final nameCtl = TextEditingController(text: _name);
    final textCtl = TextEditingController(text: _text);
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('改${CharacterStore.I.profile.name}的人设'),
        content: SizedBox(
          width: double.maxFinite,
          height: 380,
          child: Column(
            children: [
              TextField(
                  controller: nameCtl, decoration: const InputDecoration(labelText: '名字')),
              const SizedBox(height: 8),
              Expanded(
                child: TextField(
                  controller: textCtl,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: const InputDecoration(
                    hintText: '性格、说话方式、称呼……',
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final ch = CharacterStore.I.profile;
      if (nameCtl.text.trim().isNotEmpty) ch.name = nameCtl.text.trim();
      ch.personaText = textCtl.text;
      await CharacterStore.I.save();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('改好了，下一条回复就按新的来')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(
        title: const Text('人设'),
        actions: [
          IconButton(
              onPressed: _edit, icon: const Icon(Icons.edit_outlined), tooltip: '改人设'),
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
                        Text('这会儿读不到人设（引擎更新后可用）：$_err',
                            textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('再试')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Text('人设',
                        style: TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700, color: xi.text)),
                    const SizedBox(height: 6),
                    Text('当前角色：${_name.isEmpty ? '（没设置）' : _name} · 模板 $_mode',
                        style: TextStyle(fontSize: 14, color: xi.muted)),
                    const SizedBox(height: 12),
                    TideCard(
                      padding: const EdgeInsets.all(16),
                      child: SelectableText(_text,
                          style: TextStyle(fontSize: 14, height: 1.6, color: xi.text)),
                    ),
                    const SizedBox(height: 12),
                    Text('改完存成一条覆盖设定，下一条回复起生效。',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ],
                ),
    ));
  }
}
