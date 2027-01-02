import 'dart:convert';
import '../widgets/tr_text.dart';
import '../audio/xi_audio.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../api/engine_status.dart';
import '../files/files_cache.dart';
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
  // 目录栈：每层记请求路径 + 显示名，面包屑只显示名字不露完整路径
  final List<({String path, String name})> _stack = [(path: '', name: '工作区')];
  Map<String, List<Map<String, dynamic>>> _cache = {};
  List<Map<String, dynamic>> _items = const [];
  // 连接状态只认 EngineStatus；_stale 表示下面是本机记录。
  bool get _online => EngineStatus.I.isConnected;
  bool get _checked => EngineStatus.I.isChecked;
  bool _stale = true;
  bool _busy = false;
  bool _acting = false;
  int _loadGen = 0; // 导航代次：旧目录结果不许写进新目录
  bool _loadPending = false; // 加载中又导航/重试：排队补拉，不吞掉
  final _staleRetry = StaleRetry();

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _init();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_busy) _load();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<void> _init() async {
    _cache = await FilesCache.load();
    if (!mounted) return;
    setState(() => _items = _sorted(_cache[_stack.last.path] ?? const []));
    await _load();
  }

  Future<void> _load() async {
    if (_busy) {
      // 以前直接 return：加载中进文件夹/返回就永远不拉新目录，
      // 还拿旧目录的 stale=false 冒充新目录已确认。现在排队补拉。
      _loadPending = true;
      return;
    }
    _busy = true;
    if (mounted) setState(() {});
    final gen = ++_loadGen;
    final path = _stack.last.path; // 捕获路径，结果只写回这个目录
    try {
      if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
      final j = await XiApi.I.files(path);
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final sorted = _sorted(items);
      _cache[path] = sorted;
      FilesCache.save(_cache);
      if (mounted && gen == _loadGen && path == _stack.last.path) {
        setState(() {
          _items = sorted;
          _stale = false;
        });
      }
    } catch (e) {
      if (mounted && gen == _loadGen && path == _stack.last.path) {
        setState(() {
          _stale = true;
          _items = _sorted(_cache[path] ?? const []);
        });
      }
    } finally {
      _busy = false;
      if (mounted) setState(() {});
      if (_loadPending) {
        _loadPending = false;
        _load();
      } else if (mounted && _stale && path == _stack.last.path) {
        if (_staleRetry.claim()) {
          _load();
        } else if (EngineStatus.I.isOffline) {
          XiAutoLogin.ensure();
        }
      }
    }
  }

  // 文件夹在前、同类按名字排；同路径只留一份，列表不再乱序重复
  List<Map<String, dynamic>> _sorted(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in src) {
      final key = '${e['type']}:${e['path'] ?? e['name']}';
      if (seen.add(key)) out.add(e);
    }
    out.sort((a, b) {
      final da = a['type'] == 'dir' ? 0 : 1;
      final db = b['type'] == 'dir' ? 0 : 1;
      if (da != db) return da - db;
      return (a['name'] ?? '')
          .toString()
          .compareTo((b['name'] ?? '').toString());
    });
    return out;
  }

  void _enter(Map<String, dynamic> item) {
    final type = (item['type'] ?? '').toString();
    final path = (item['path'] ?? '').toString();
    if (type == 'dir') {
      _stack.add((path: path, name: (item['name'] ?? '').toString()));
      // 新目录先显示本机记录并标 stale，拉到最新才清
      setState(() {
        _items = _sorted(_cache[path] ?? const []);
        _stale = true;
      });
      _load();
    } else {
      _open(path, (item['name'] ?? '').toString(), item['size']);
    }
  }

  void _up() {
    if (_stack.length <= 1) return;
    _stack.removeLast();
    setState(() {
      _items = _sorted(_cache[_stack.last.path] ?? const []);
      _stale = true;
    });
    _load();
  }

  Future<void> _open(String path, String name, dynamic size) async {
    if (_acting) return;
    if (!_online) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('离线看不了文件内容，连上引擎再点')));
      return;
    }
    setState(() => _acting = true);
    try {
      final j = await XiApi.I.file(path);
      if (!mounted) return;
      final content = j['content'];
      // 尾部空行不占高度，内容少时框不显空；全空白按没有内容处理
      final text = content is String ? content.trimRight() : null;
      await showGlassDialog<void>(
        context: context,
        builder: (ctx) => XiDialog(
          icon: Icons.description_outlined,
          title: Text(name, overflow: TextOverflow.ellipsis),
          // 内容放内嵌卡里贴合文字高度；大小是附属信息，用小胶囊不抢眼
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TideCapsuleTag(
                  text != null && text.isNotEmpty
                      ? '文本 · ${_size(size)}'
                      : _size(size),
                  small: true),
              const SizedBox(height: XiSpace.sm),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: XiSpace.md, vertical: XiSpace.sm),
                decoration: BoxDecoration(
                  color: context.xi.soft,
                  borderRadius: BorderRadius.circular(XiRadius.bubble),
                  border: Border.all(color: context.xi.line),
                ),
                child: text != null && text.isNotEmpty
                    ? SelectableText(text,
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            height: 1.5,
                            color: context.xi.text))
                    : Text(j['binary'] == true ? '这是二进制文件或太大了，这里看不了' : '没有内容',
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            color: context.xi.muted)),
              ),
            ],
          ),
          actions: [
            TidePillButton(
                label: '关闭', primary: false, onTap: () => Navigator.pop(ctx)),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('打不开：${e is XiApiException ? e.message : '引擎还没连上'}')));
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _upload() async {
    if (_acting) return;
    Map<String, dynamic>? f;
    try {
      f = await XiPicker.pick('file');
    } on XiPickerException catch (e) {
      _snack(e.message);
      return;
    }
    if (f == null || !mounted) return;
    setState(() => _acting = true);
    final name = (f['name'] ?? 'file').toString();
    final b64 = (f['base64'] ?? '').toString();
    try {
      await XiApi.I.filesUpload(_stack.last.path, name, b64);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('传上去了：$name')));
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('没传上：${e is XiApiException ? e.message : '引擎还没连上'}')));
      }
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  void _snack(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  String _err(Object e) => e is XiApiException ? e.message : '引擎还没连上';

  Future<String?> _askName(String title, String hint, [String initial = '']) {
    final ctl = TextEditingController(text: initial);
    return showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.drive_file_rename_outline_rounded,
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TidePillButton(
              label: '算了', primary: false, onTap: () => Navigator.pop(ctx)),
          TidePillButton(
              label: '保存', onTap: () => Navigator.pop(ctx, ctl.text.trim())),
        ],
      ),
    );
  }

  Future<void> _mkdir() async {
    final name = await _askName('新建文件夹', '文件夹名字');
    if (name == null || name.isEmpty || !mounted) return;
    setState(() => _acting = true);
    try {
      await XiApi.I.filesManage('mkdir', _stack.last.path, name: name);
      _snack('建好了：$name');
      await _load();
    } catch (e) {
      _snack('没建上：${_err(e)}');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _menu(Map<String, dynamic> it) async {
    final isDir = it['type'] == 'dir';
    final name = (it['name'] ?? '').toString();
    final action = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: isDir ? Icons.folder_outlined : Icons.insert_drive_file_outlined,
        title: Text(name, overflow: TextOverflow.ellipsis),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!isDir)
            TideListTile(
              leading: const TideIconCircle(
                  child: Icon(Icons.edit_outlined, size: XiIconSize.sm)),
              title: '查看 / 编辑',
              showChevron: false,
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
          if (!isDir)
            TideListTile(
              leading: const TideIconCircle(
                  child: Icon(Icons.download_outlined, size: XiIconSize.sm)),
              title: '下载到手机',
              showChevron: false,
              onTap: () => Navigator.pop(ctx, 'download'),
            ),
          if (!isDir)
            TideListTile(
              leading: const TideIconCircle(
                  child: Icon(Icons.drive_file_rename_outline_rounded,
                      size: XiIconSize.sm)),
              title: '改名',
              showChevron: false,
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
          TideListTile(
            leading: const TideIconCircle(
                child: Icon(Icons.delete_outline_rounded, size: XiIconSize.sm)),
            title: '删除',
            showChevron: false,
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ]),
        actions: [
          TidePillButton(
              label: '算了', primary: false, onTap: () => Navigator.pop(ctx)),
        ],
      ),
    );
    if (action == null || !mounted) return;
    final path = (it['path'] ?? '').toString();
    switch (action) {
      case 'edit':
        await _edit(path, name);
      case 'download':
        await _download(path, name);
      case 'rename':
        final n = await _askName('改名', '新名字', name);
        if (n == null || n.isEmpty || n == name || !mounted) return;
        await _manage('rename', path, name: n, done: '改好了：$n');
      case 'delete':
        final ok = await showGlassDialog<bool>(
          context: context,
          builder: (ctx) => XiDialog(
            icon: Icons.delete_outline_rounded,
            danger: true,
            title: Text('删除「$name」？'),
            content: Text(isDir ? '文件夹和里面的东西都会删掉，撤不回来。' : '删掉后撤不回来。'),
            actions: [
              TidePillButton(
                  label: '算了',
                  primary: false,
                  onTap: () => Navigator.pop(ctx, false)),
              TidePillButton(
                  label: '确认删除',
                  primary: false,
                  danger: true,
                  onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        );
        if (ok == true) {
          await _manage('delete', path, confirm: true, done: '删掉了：$name');
        }
    }
  }

  Future<void> _manage(String op, String path,
      {String? name, bool confirm = false, required String done}) async {
    setState(() => _acting = true);
    try {
      await XiApi.I.filesManage(op, path, name: name, confirm: confirm);
      _snack(done);
      await _load();
    } catch (e) {
      _snack('没成：${_err(e)}');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _download(String path, String name) async {
    setState(() => _acting = true);
    try {
      final bytes = await XiApi.I.fileBytes(path);
      final ok = await XiAudio.saveBytes(
          name, 'application/octet-stream', base64Encode(bytes));
      _snack(ok ? '下载好了：$name' : '没保存');
    } catch (e) {
      _snack('下载没成：${_err(e)}');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _edit(String path, String name) async {
    setState(() => _acting = true);
    try {
      final j = await XiApi.I.file(path);
      if (!mounted) return;
      if (j['content'] is! String) {
        _snack('这是二进制文件或太大了，不能在这里编辑，可以下载到手机');
        return;
      }
      final ctl = TextEditingController(text: j['content'] as String);
      final save = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => XiDialog(
          icon: Icons.edit_outlined,
          title: Text(name, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: double.maxFinite,
            child: TextField(
              controller: ctl,
              maxLines: 14,
              minLines: 6,
              style: const TextStyle(fontSize: XiType.bodySmall, height: 1.5),
              decoration: const InputDecoration(
                  hintText: '文件内容', border: OutlineInputBorder()),
            ),
          ),
          actions: [
            TidePillButton(
                label: '算了',
                primary: false,
                onTap: () => Navigator.pop(ctx, false)),
            TidePillButton(label: '保存', onTap: () => Navigator.pop(ctx, true)),
          ],
        ),
      );
      if (save != true || !mounted) return;
      await XiApi.I.fileSave(path, ctl.text);
      _snack('保存好了（旧版引擎自动留了备份）');
      await _load();
    } catch (e) {
      _snack('没成：${_err(e)}');
    } finally {
      if (mounted) setState(() => _acting = false);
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
    final inFolder = _stack.length > 1;
    final dirs = _items.where((e) => e['type'] == 'dir').length;
    final files = _items.length - dirs;
    final offline = _checked && !_online;
    final hasActions = inFolder || offline || _online;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(
          title: Text('文件',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
        children: [
          // 头部只留：当前位置 + 项数 + 状态；动作有才出现，不再大卡堆说明
          TideCard(
            tier: XiGlassTier.hero,
            radius: XiRadius.hero,
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          inFolder
                              ? _stack.map((e) => e.name).join(' / ')
                              : '工作区',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: XiType.emphasis,
                              fontWeight: FontWeight.w600,
                              color: xi.text),
                        ),
                        const SizedBox(height: XiSpace.xs),
                        Text(
                          _items.isEmpty
                              ? '还没有文件'
                              : [
                                  if (dirs > 0) '$dirs 个文件夹',
                                  if (files > 0) '$files 个文件',
                                ].join(' · '),
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: XiSpace.md),
                  Flexible(
                    child: TideCapsuleTag(
                        EngineStatus.I.label(offlineSuffix: '本机记录'),
                        filled: _online),
                  ),
                ]),
                if (hasActions) ...[
                  const SizedBox(height: XiSpace.md),
                  // 窄屏/大字号下按钮自动换行，不横向溢出
                  Wrap(spacing: XiSpace.sm, runSpacing: XiSpace.sm, children: [
                    if (inFolder) ...[
                      TidePillButton(
                          label: '上一级',
                          small: true,
                          primary: false,
                          onTap: _busy ? null : _up),
                    ],
                    if (_online) ...[
                      TidePillButton(
                        label: _acting ? '传着…' : '传文件',
                        small: true,
                        onTap: !_acting ? _upload : null,
                      ),
                      TidePillButton(
                        label: '新建文件夹',
                        small: true,
                        primary: false,
                        onTap: _acting ? null : _mkdir,
                      ),
                    ],
                    if (offline || (_online && _stale)) ...[
                      TidePillButton(
                          label: _busy ? '重试中…' : '重试',
                          small: true,
                          primary: false,
                          onTap: _busy ? null : _load),
                    ],
                  ]),
                ],
              ],
            ),
          ),
          const SizedBox(height: XiSpace.md),
          if (_items.isEmpty)
            TideCard(
              padding: const EdgeInsets.symmetric(
                  horizontal: XiSpace.xl, vertical: XiSpace.xxl),
              child: Column(children: [
                Icon(Icons.folder_open_outlined,
                    size: XiIconSize.xl, color: xi.muted),
                const SizedBox(height: XiSpace.sm),
                Text(
                  (offline || _stale) ? '本机还没有这个文件夹的记录' : '这个文件夹空的',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
                ),
                if (_online) ...[
                  const SizedBox(height: XiSpace.md),
                  TidePillButton(
                      label: '传个文件进来',
                      small: true,
                      onTap: _acting ? null : _upload),
                ],
              ]),
            )
          else
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
              child: Column(
                children: [
                  for (var i = 0; i < _items.length; i++) ...[
                    if (i > 0)
                      Divider(
                          height: 1,
                          indent: XiSpace.lg + 34 + XiSpace.md,
                          endIndent: XiSpace.lg),
                    _row(xi, _items[i]),
                  ],
                ],
              ),
            ),
          const SizedBox(height: XiSpace.md),
          Center(
            child: Text('点文件可以查看 / 编辑，点「…」能下载到手机、改名或删除。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          ),
        ],
      ),
    ));
  }

  IconData _fileIcon(Map<String, dynamic> it) {
    if ((it['type'] ?? '') == 'dir') return Icons.folder_outlined;
    final name = (it['name'] ?? '').toString().toLowerCase();
    if (RegExp(r'\.(png|jpe?g|gif|webp|bmp)$').hasMatch(name)) {
      return Icons.image_outlined;
    }
    if (RegExp(r'\.(mp3|wav|m4a|ogg|flac)$').hasMatch(name)) {
      return Icons.music_note_outlined;
    }
    if (RegExp(r'\.(mp4|mov|mkv|webm)$').hasMatch(name)) {
      return Icons.movie_outlined;
    }
    if (RegExp(r'\.(zip|rar|7z|tar|gz)$').hasMatch(name)) {
      return Icons.folder_zip_outlined;
    }
    if (name.endsWith('.apk')) return Icons.install_mobile_outlined;
    return Icons.description_outlined;
  }

  Widget _row(XiPalette xi, Map<String, dynamic> it) {
    final isDir = (it['type'] ?? '') == 'dir';
    return TideListTile(
      leading: TideIconCircle(
        child: Icon(_fileIcon(it),
            size: XiIconSize.sm, color: isDir ? xi.accent : xi.primary),
      ),
      title: (it['name'] ?? '').toString(),
      subtitle: isDir ? null : _size(it['size']),
      showChevron: false,
      trailing: _online
          ? IconButton(
              icon: Icon(Icons.more_horiz_rounded, color: xi.muted),
              tooltip: '更多操作',
              onPressed: _acting ? null : () => _menu(it),
            )
          : (isDir ? Icon(Icons.chevron_right_rounded, color: xi.muted) : null),
      onTap: _acting ? null : () => _enter(it),
    );
  }
}
