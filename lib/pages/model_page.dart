import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/tokens.dart';

class ModelPage extends StatefulWidget {
  const ModelPage({super.key});

  @override
  State<ModelPage> createState() => _ModelPageState();
}

class _ModelPageState extends State<ModelPage> {
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _groups = const [];
  Map<String, dynamic>? _current;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      setState(() {
        _loading = false;
        _error = '先回消息页点开汐，输入暗号连接';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final j = await XiApi.I.models();
      final cur = await XiApi.I.currentModel();
      if (!mounted) return;
      setState(() {
        _groups = (j['groups'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final sel = cur['selected'];
        _current = sel is Map ? Map<String, dynamic>.from(sel) : null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  bool _isCurrent(String groupId, String modelId) {
    final c = _current;
    if (c == null) return false;
    final p = (c['provider'] ?? c['providerId'] ?? '').toString();
    final m = (c['model'] ?? c['modelId'] ?? c['id'] ?? '').toString();
    return p == groupId && m == modelId;
  }

  Future<void> _pick(String groupId, Map<String, dynamic> model) async {
    final id = (model['id'] ?? '').toString();
    String? effort;
    final reasoning = model['reasoning'];
    if (reasoning is Map) {
      final raw = reasoning['efforts'];
      final efforts = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (efforts.isNotEmpty) {
        final picked = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('想多久'),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, ''),
                child: const Text('默认'),
              ),
              for (final e in efforts)
                SimpleDialogOption(
                  onPressed: () =>
                      Navigator.pop(ctx, (e['id'] ?? '').toString()),
                  child: Text((e['name'] ?? e['id'] ?? '').toString()),
                ),
            ],
          ),
        );
        if (picked == null) return;
        if (picked.isNotEmpty) effort = picked;
      }
    }
    try {
      await XiApi.I.setModel(groupId, id, reasoningEffort: effort);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('换好了')));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('没换成：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('模型')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error, textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('重试')),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final g in _groups) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
                        child: Text((g['name'] ?? g['id'] ?? '').toString(),
                            style: TextStyle(fontSize: 13, color: xi.muted)),
                      ),
                      for (final m in (g['models'] as List? ?? const []).whereType<Map>())
                        ListTile(
                          title: Text((m['name'] ?? m['id'] ?? '').toString()),
                          trailing: _isCurrent(g['id'].toString(), (m['id'] ?? '').toString())
                              ? Icon(Icons.check_circle, color: xi.primary)
                              : null,
                          onTap: () => _pick(g['id'].toString(), Map<String, dynamic>.from(m)),
                        ),
                    ],
                  ],
                ),
    );
  }
}
