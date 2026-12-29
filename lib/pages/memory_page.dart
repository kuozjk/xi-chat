import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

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
      await XiApi.I.memoryDelete((m['id'] ?? '').toString());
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
    final text = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('让她记住一件事'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: '比如：我喜欢喝热美式，不吃香菜'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('记住')),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    try {
      await XiApi.I.memoryAdd(text);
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
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(
        title: const Text('记忆'),
        actions: [
          IconButton(
              tooltip: '让她记住一件事',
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
              : _items.isEmpty
                  ? Center(child: Text('还没有记住的事', style: TextStyle(color: xi.muted)))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      itemCount: _items.length,
                      itemBuilder: (_, i) {
                        final m = _items[i];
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
                                    if (date.isNotEmpty)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(date,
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
    ));
  }
}
