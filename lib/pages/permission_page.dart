import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class PermissionPage extends StatefulWidget {
  const PermissionPage({super.key});

  @override
  State<PermissionPage> createState() => _PermissionPageState();
}

class _PermissionPageState extends State<PermissionPage> {
  bool _loading = true;
  String _error = '';
  String _current = '';
  String _defaultPreset = '';
  List<Map<String, dynamic>> _log = const [];
  bool _busy = false;

  static const _presets = [
    ('read-only', '只看看', '只能看、查、说，不能改东西，也不能动手机'),
    ('workspace-write', '先问我再动', '只允许改这个聊天自己的文件，出范围会先问你'),
    ('danger-full-access', '放手干', '不用老问，顶部会一直提醒，点一下能收回'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final j = await XiApi.I.permission();
      List<Map<String, dynamic>> log = const [];
      try {
        final aj = await XiApi.I.approvals();
        log = (aj['log'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _current = (j['current'] ?? '').toString();
        _defaultPreset = (j['defaultPreset'] ?? '').toString();
        _log = log;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '这会儿还读不到权限设置（等引擎更新后再试）：$e';
        });
      }
    }
  }

  Future<void> _set(String preset) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final j = await XiApi.I.setPermission(preset);
      if (!mounted) return;
      setState(() {
        _current = (j['current'] ?? preset).toString();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('改好了')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('没改成：$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _decision(dynamic d) => switch (d.toString()) {
        'allowed-once' => '允许了',
        'rejected' => '拒绝了',
        'cancelled' => '收回了',
        _ => d.toString(),
      };

  String _label(String key) {
    for (final p in _presets) {
      if (p.$1 == key) return p.$2;
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(title: const Text('权限')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TideSectionTitle('这个聊天的权限', padding: const EdgeInsets.fromLTRB(8, 4, 8, 8)),
                if (_error.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: xi.soft, borderRadius: BorderRadius.circular(12)),
                    child: Text(_error, style: TextStyle(fontSize: 13, color: xi.text)),
                  ),
                  const SizedBox(height: 8),
                ],
                for (final p in _presets)
                  TideCard(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: TideListTile(
                      leading: TideIconCircle(
                          child: Icon(
                              p.$1.contains('read')
                                  ? Icons.visibility_outlined
                                  : (p.$1.contains('workspace')
                                      ? Icons.pan_tool_outlined
                                      : Icons.bolt_outlined),
                              size: 16,
                              color: xi.primary)),
                      title: p.$2,
                      subtitle: p.$3,
                      trailing: _current == p.$1
                          ? Icon(Icons.check_circle_rounded, color: xi.primary, size: 18)
                          : null,
                      onTap: _busy ? null : () => _set(p.$1),
                    ),
                  ),
                const SizedBox(height: 8),
                if (_defaultPreset.isNotEmpty)
                  Text('新聊天默认：${_label(_defaultPreset)}',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                Text('手机操控也走上面这套确认',
                    style: TextStyle(fontSize: 12, color: xi.muted)),
                const SizedBox(height: 16),
                TideSectionTitle('最近审批', padding: const EdgeInsets.fromLTRB(8, 12, 8, 6)),
                if (_log.isEmpty)
                  Text('还没有记录', style: TextStyle(fontSize: 12, color: xi.muted))
                else
                  TideCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (final it in _log)
                          TideListTile(
                            leading: TideIconCircle(
                                child: Icon(
                                    (it['decision'] ?? '').toString() == 'allow'
                                        ? Icons.check_rounded
                                        : Icons.close_rounded,
                                    size: 16,
                                    color: (it['decision'] ?? '').toString() == 'allow'
                                        ? xi.primary
                                        : xi.danger)),
                            title: (it['toolName'] ?? '工具').toString(),
                            subtitle: _decision(it['decision']) +
                                (it['auto'] == true ? '（本聊天放行）' : ''),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    ));
  }
}
