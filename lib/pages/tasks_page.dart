import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  bool _loading = true;
  String _err = '';
  bool _busy = false;
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.tasks();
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

  Future<void> _new() async {
    final title = TextEditingController();
    final prompt = TextEditingController();
    final time = TextEditingController(text: '09:00');
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建定时任务'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: '名字')),
            TextField(controller: prompt, decoration: const InputDecoration(labelText: '要做什么'), maxLines: 3),
            TextField(controller: time, decoration: const InputDecoration(labelText: '每天几点（HH:MM）')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('建')),
        ],
      ),
    );
    if (ok != true) return;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await XiApi.I.taskNew(title.text.trim(), prompt.text.trim(), time.text.trim());
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('建好了')));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没建成：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(String id) async {
    try {
      await XiApi.I.taskRun(id);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('跑起来了')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没跑成：$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(
        title: const Text('定时任务'),
        actions: [IconButton(onPressed: _new, icon: const Icon(Icons.add))],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('读不到：$_err', textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                  ),
                )
              : _items.isEmpty
                  ? Center(
                      child: Text('还没有定时任务，点右上角 ＋ 新建',
                          style: TextStyle(color: xi.muted)))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      children: [
                        for (final t in _items)
                          TideCard(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: TideListTile(
                              leading: TideIconCircle(
                                  child: Icon(Icons.schedule_rounded,
                                      size: 16, color: xi.primary)),
                              title: (t['title'] ?? '').toString(),
                              subtitle: [
                                (t['time'] ?? '').toString(),
                                (t['prompt'] ?? '').toString(),
                              ].where((s) => s.isNotEmpty).join(' · '),
                              trailing: TextButton(
                                onPressed: () => _run((t['id'] ?? '').toString()),
                                child: const Text('跑一次'),
                              ),
                            ),
                          ),
                      ],
                    ),
    ));
  }
}
