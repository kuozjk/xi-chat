import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';

class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  final List<String> _stack = [''];
  bool _loading = true;
  String _err = '';
  String _current = '';
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.files(_stack.last);
      if (!mounted) return;
      setState(() {
        _current = (j['path'] ?? '').toString();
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

  void _enter(Map<String, dynamic> item) {
    final type = (item['type'] ?? '').toString();
    final path = (item['path'] ?? '').toString();
    if (type == 'dir') {
      _stack.add(path);
      _load();
    } else {
      _open(path, (item['name'] ?? '').toString());
    }
  }

  void _up() {
    if (_stack.length > 1) {
      _stack.removeLast();
      _load();
    }
  }

  Future<void> _open(String path, String name) async {
    try {
      final j = await XiApi.I.file(path);
      if (!mounted) return;
      final content = j['content'];
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(name, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: double.maxFinite,
            height: 360,
            child: content is String
                ? SingleChildScrollView(
                    child: SelectableText(content, style: const TextStyle(fontSize: 12, height: 1.4)))
                : Center(child: Text(j['binary'] == true ? '这是二进制文件或太大了，这里看不了' : '没有内容',
                    style: const TextStyle(fontSize: 13))),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关')),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打不开：$e')));
      }
    }
  }

  String _size(dynamic v) {
    final n = (v as num?)?.toDouble() ?? 0;
    if (n < 1024) return '${n.toInt()} B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(
        title: const Text('文件'),
        actions: [
          if (_stack.length > 1)
            IconButton(onPressed: _up, icon: const Icon(Icons.arrow_upward_rounded), tooltip: '上一级'),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: xi.soft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(_current.isEmpty ? '工作区' : _current,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: xi.muted)),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _err.isNotEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('读不到：$_err', textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                        ),
                      )
                    : _items.isEmpty
                        ? Center(child: Text('这个文件夹空的', style: TextStyle(color: xi.muted)))
                        : ListView.builder(
                            itemCount: _items.length,
                            itemBuilder: (_, i) {
                              final it = _items[i];
                              final isDir = (it['type'] ?? '') == 'dir';
                              return ListTile(
                                dense: true,
                                leading: Icon(isDir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
                                    color: isDir ? xi.accent : xi.muted),
                                title: Text((it['name'] ?? '').toString(),
                                    maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: isDir ? null : Text(_size(it['size']),
                                    style: TextStyle(fontSize: 11, color: xi.muted)),
                                onTap: () => _enter(it),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
