import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  bool _loading = true;
  String _err = '';
  List<Map<String, dynamic>> _items = const [];
  List<Map<String, dynamic>> _skills = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.plugins();
      List<Map<String, dynamic>> skills = const [];
      try {
        final sj = await XiApi.I.skills();
        skills = (sj['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _items = (j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _skills = skills;
        _loading = false;
        _err = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = '$e';
        });
      }
    }
  }

  Future<void> _toggle(String name, bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await XiApi.I.pluginToggle(name, enabled);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('插件与技能')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('读不到：$_err', textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    TideSectionTitle('插件', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
                    for (final p in _items)
                      TideCard(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: EdgeInsets.zero,
                        child: SwitchListTile(
                          title: Text((p['name'] ?? '').toString()),
                          subtitle: Text(
                            [
                              (p['version'] ?? '').toString(),
                              if (p['official'] == true) '官方',
                            ].where((s) => s.isNotEmpty).join(' · '),
                            style: TextStyle(fontSize: 12, color: xi.muted),
                          ),
                          value: p['enabled'] == true,
                          onChanged: p['protectedCore'] == true || _busy
                              ? null
                              : (v) => _toggle((p['name'] ?? '').toString(), v),
                        ),
                      ),
                    if (_skills.isNotEmpty) ...[
                      TideSectionTitle('技能（${_skills.length}）', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                      for (final sk in _skills)
                        TideCard(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: TideListTile(
                            leading: TideIconCircle(
                                child: Icon(Icons.auto_awesome_outlined,
                                    size: 16, color: xi.primary)),
                            title: (sk['name'] ?? '').toString(),
                            subtitle: [
                              (sk['description'] ?? '').toString(),
                              (sk['whenToUse'] ?? '').toString(),
                            ].where((t) => t.isNotEmpty).join(' · '),
                            onTap: () => showGlassDialog<void>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: Text((sk['name'] ?? '').toString()),
                                content: Text([
                                  (sk['description'] ?? '').toString(),
                                  if ((sk['whenToUse'] ?? '').toString().isNotEmpty)
                                    '什么时候用：${sk['whenToUse']}',
                                  '技能会在对话里按需要自动调用，不用手动开关。',
                                ].where((t) => t.isNotEmpty).join('\n\n')),
                                actions: [
                                  FilledButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('知道了')),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
    ));
  }
}
