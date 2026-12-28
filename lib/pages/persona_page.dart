import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';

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
  List<Map<String, dynamic>> _list = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.persona();
      if (!mounted) return;
      setState(() {
        _name = (j['name'] ?? '').toString();
        _text = (j['text'] ?? '').toString();
        _mode = (j['mode'] ?? '').toString();
        _list = (j['list'] as List? ?? const [])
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

  Future<void> _edit() async {
    final nameCtl = TextEditingController(text: _name);
    final textCtl = TextEditingController(text: _text);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('改汐的人设'),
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
      await XiApi.I.savePersona(nameCtl.text, textCtl.text);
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
    return Scaffold(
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
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text('现在用的是：${_name.isEmpty ? '（没设置）' : _name}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                        _mode == 'global' ? '全局生效' : (_mode.isEmpty ? '' : '生效方式：$_mode'),
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 12),
                    if (_list.length > 1)
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final p in _list)
                            Chip(label: Text((p['name'] ?? p['id'] ?? '').toString())),
                        ],
                      ),
                    const SizedBox(height: 12),
                    SelectableText(_text,
                        style: const TextStyle(fontSize: 14, height: 1.6)),
                    const SizedBox(height: 16),
                    Text('改完存成一条覆盖设定，下一条回复起生效。',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ],
                ),
    );
  }
}
