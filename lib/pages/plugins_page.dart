import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key});

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  bool _loading = true;
  String _err = '';
  List<Map<String, dynamic>> _items = const [];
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
      if (!mounted) return;
      setState(() {
        _items = (j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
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
    return Scaffold(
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
                  padding: const EdgeInsets.all(12),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                      child: Text('插件', style: TextStyle(fontSize: 13, color: xi.muted)),
                    ),
                    for (final p in _items)
                      SwitchListTile(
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
                  ],
                ),
    );
  }
}
