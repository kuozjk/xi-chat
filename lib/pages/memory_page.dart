import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  bool _loading = true;
  String _err = '';
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.memory();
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

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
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
      await XiApi.I.memoryDelete((m['id'] ?? '').toString());
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没删成：$e')));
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
    return Scaffold(
      appBar: AppBar(title: const Text('记忆')),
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
              : _items.isEmpty
                  ? Center(child: Text('还没有记住的事', style: TextStyle(color: xi.muted)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => Divider(height: 1, color: xi.line),
                      itemBuilder: (_, i) {
                        final m = _items[i];
                        final date = _date(m['at']);
                        return ListTile(
                          title: Text((m['text'] ?? '').toString()),
                          subtitle: date.isEmpty
                              ? null
                              : Text(date, style: TextStyle(fontSize: 11, color: xi.muted)),
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline, size: 20, color: xi.muted),
                            onPressed: () => _delete(m),
                          ),
                        );
                      },
                    ),
    );
  }
}
