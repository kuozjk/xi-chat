import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/tokens.dart';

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
      if (!mounted) return;
      setState(() {
        _current = (j['current'] ?? '').toString();
        _defaultPreset = (j['defaultPreset'] ?? '').toString();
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

  String _label(String key) {
    for (final p in _presets) {
      if (p.$1 == key) return p.$2;
    }
    return key;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('权限')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('这个聊天的权限', style: TextStyle(fontSize: 13, color: xi.muted)),
                const SizedBox(height: 8),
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
                  Card(
                    elevation: 0,
                    color: xi.surface,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: xi.line, width: 0.6)),
                    child: ListTile(
                      title: Text(p.$2),
                      subtitle: Text(p.$3, style: TextStyle(fontSize: 12, color: xi.muted)),
                      trailing: _current == p.$1
                          ? Icon(Icons.check_circle, color: xi.primary)
                          : null,
                      onTap: _busy ? null : () => _set(p.$1),
                    ),
                  ),
                const SizedBox(height: 8),
                if (_defaultPreset.isNotEmpty)
                  Text('新聊天默认：${_label(_defaultPreset)}',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                Text('手机操控确认方式、审批卡，后面接上',
                    style: TextStyle(fontSize: 12, color: xi.muted)),
              ],
            ),
    );
  }
}
