import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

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
        _error = '先回消息页点开角色，输入暗号连接';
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
        final picked = await showGlassDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('想多久'),
            children: [
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, ''),
                child: const Text('跟随模型默认'),
              ),
              for (final e in efforts)
                SimpleDialogOption(
                  onPressed: () =>
                      Navigator.pop(ctx, (e['id'] ?? '').toString()),
                  child: Text(_effortLabel(
                      (e['id'] ?? e['name'] ?? '').toString(),
                      (e['name'] ?? '').toString())),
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

  String _effortLabel(String id, String name) {
    final k = (id.isNotEmpty ? id : name).toLowerCase();
    final map = {
      'off': '不想（关）',
      'none': '不想（关）',
      'minimal': '最低',
      'low': '低',
      'medium': '中',
      'high': '高',
      'max': '最高',
      'xhigh': '超高',
    };
    if (map.containsKey(k)) return map[k]!;
    return name.isNotEmpty ? name : id;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final cur = _current;
    final curLabel = cur == null
        ? '还没选'
        : '${cur['provider'] ?? cur['providerId'] ?? ''} · ${cur['model'] ?? cur['modelId'] ?? cur['id'] ?? ''}';
    return GlassRoot(child: return Scaffold(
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
                        Text(_error,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: xi.muted)),
                        const SizedBox(height: 12),
                        TidePillButton(label: '重试', small: true, onTap: _load),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    Text('模型',
                        style: TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700, color: xi.text)),
                    const SizedBox(height: 6),
                    Text('当前这个聊天：$curLabel',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    for (final g in _groups) ...[
                      TideSectionTitle((g['name'] ?? g['id'] ?? '').toString()),
                      TideCard(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            for (final m in (g['models'] as List? ?? const []).whereType<Map>())
                              TideListTile(
                                leading: TideIconCircle(
                                  child: Text(initialOf((g['name'] ?? g['id'] ?? '?').toString())),
                                ),
                                title: (m['name'] ?? m['id'] ?? '').toString(),
                                subtitle: m['reasoning'] is Map ? '可选思考档位' : '不支持思考档位',
                                trailing: _isCurrent(
                                        g['id'].toString(), (m['id'] ?? '').toString())
                                    ? Icon(Icons.check_circle_rounded,
                                        color: xi.primary, size: 18)
                                    : null,
                                onTap: () => _pick(
                                    g['id'].toString(), Map<String, dynamic>.from(m)),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
    ));
  }
}
