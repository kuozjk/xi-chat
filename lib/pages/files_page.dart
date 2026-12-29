import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../picker/xi_picker.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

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
      await showGlassDialog<void>(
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

  Future<void> _upload() async {
    if (_current.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先点进一个文件夹再传')));
      return;
    }
    final f = await XiPicker.pick('file');
    if (f == null || !mounted) return;
    final name = (f['name'] ?? 'file').toString();
    final b64 = (f['base64'] ?? '').toString();
    try {
      await XiApi.I.filesUpload(_current, name, b64);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('传上去了：$name')));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没传上：$e')));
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
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(
        title: const Text('文件'),
        actions: [
          if (_stack.length > 1)
            IconButton(onPressed: _up, icon: const Icon(Icons.arrow_upward_rounded), tooltip: '上一级'),
          IconButton(onPressed: _upload, icon: const Icon(Icons.upload_file_outlined), tooltip: '传文件到这个文件夹'),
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
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: _items.length,
                            itemBuilder: (_, i) {
                              final it = _items[i];
                              final isDir = (it['type'] ?? '') == 'dir';
                              return TideCard(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: TideListTile(
                                  leading: TideIconCircle(
                                    child: Icon(
                                        isDir
                                            ? Icons.folder_outlined
                                            : Icons.insert_drive_file_outlined,
                                        size: 16,
                                        color: isDir ? xi.accent : xi.primary),
                                  ),
                                  title: (it['name'] ?? '').toString(),
                                  subtitle: isDir ? null : _size(it['size']),
                                  onTap: () => _enter(it),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    ));
  }
}
