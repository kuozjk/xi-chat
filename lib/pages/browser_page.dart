import 'dart:convert';
import '../chat/model_error.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';

import '../browser/web_reader.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../xi_paths.dart';

const _menuText = TextStyle(fontFamilyFallback: ['NotoSansCJK', 'DejaVuSans']);

typedef WebSearcher = Future<List<WebSearchResult>> Function(String query);
typedef WebPageReader = Future<WebPageText> Function(Uri uri);

/// 一个标签页：像电脑浏览器一样，每个标签有自己的网页、标题和进度，
/// 切走再回来画面还在（原生 WebView 不销毁）。
class _Tab {
  _Tab(this.id);
  final int id;
  MethodChannel? channel;
  bool loading = false;
  double progress = 0;
  String title = '';
  String url = '';
  String error = '';
  bool canGoBack = false;
  bool canGoForward = false;
  bool desktop = false;
  int zoom = 100;
  List<WebSearchResult> results = const [];
  String lastQuery = '';
  WebPageText? readerPage;
  bool showReader = false;

  String get label {
    if (title.isNotEmpty) return title;
    if (lastQuery.isNotEmpty && results.isNotEmpty) return '搜索：$lastQuery';
    if (url.isNotEmpty) return Uri.tryParse(url)?.host ?? url;
    return '新标签页';
  }
}

/// 内置浏览器：像电脑浏览器一样实时操作——多标签、地址栏、点链接、
/// 填表单、滚动缩放、电脑版网页、页内查找；也能把这一页发给角色看。
/// 安卓上每个标签是原生 WebView 实时画面；搜索和正文提取走 WebReader。
/// 发给角色只回填输入框（onSendToCharacter），不替用户直接发送。
class BrowserPage extends StatefulWidget {
  final String initialInput;
  final WebSearcher? searcher;
  final WebPageReader? reader;
  final void Function(String text)? onSendToCharacter;

  /// 测试注入：关掉原生 WebView，只验标签/搜索/阅读/操作条。
  final bool? webViewEnabled;

  const BrowserPage({
    super.key,
    this.initialInput = '',
    this.searcher,
    this.reader,
    this.onSendToCharacter,
    this.webViewEnabled,
  });

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final _input = TextEditingController();
  final _findInput = TextEditingController();
  final List<_Tab> _tabs = [_Tab(0)];
  int _nextId = 1;
  int _active = 0;
  bool _findOpen = false;
  int _findActive = -1;
  int _findCount = 0;
  List<Map<String, String>> _history = [];
  List<Map<String, String>> _bookmarks = [];

  _Tab get _tab => _tabs[_active];
  bool get _useWebView =>
      widget.webViewEnabled ?? (!kIsWeb && Platform.isAndroid);

  @override
  void initState() {
    super.initState();
    final initial = widget.initialInput.trim();
    // 先恢复上次的标签/历史/收藏，再处理带进来的地址：
    // 有恢复的标签就不覆盖它，新开一个标签打开。
    _loadStore().then((_) {
      if (!mounted || initial.isEmpty) return;
      if (_tabs.any((t) => t.url.isNotEmpty)) {
        _newTab();
      }
      _input.text = initial;
      _submit(initial);
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _findInput.dispose();
    for (final t in _tabs) {
      t.channel?.setMethodCallHandler(null);
    }
    super.dispose();
  }

  // ---------- 标签 ----------
  void _syncInput() => _input.text = _tab.url;

  void _newTab({String url = ''}) {
    setState(() {
      _tabs.add(_Tab(_nextId++));
      _active = _tabs.length - 1;
      _findOpen = false;
      _syncInput();
    });
    _persistTabs();
    if (url.isNotEmpty) _openUrl(url);
  }

  /// 标签存本机：退出重进还在（网址/标题/电脑版/缩放/当前标签）。
  void _persistTabs() {
    _saveStore();
  }

  void _switchTab(int i) {
    if (i == _active) return;
    setState(() {
      _active = i;
      _findOpen = false;
      _findCount = 0;
      _syncInput();
    });
    _persistTabs();
  }

  void _closeTab(int i) {
    _tabs[i].channel?.setMethodCallHandler(null);
    setState(() {
      _tabs.removeAt(i);
      if (_tabs.isEmpty) _tabs.add(_Tab(_nextId++));
      if (i < _active) _active--;
      if (_active >= _tabs.length) _active = _tabs.length - 1;
      _syncInput();
    });
    _persistTabs();
  }

  // ---------- 本机历史/收藏 ----------
  File get _storeFile => XiPaths.file('xi_browser.json');

  Future<void> _loadStore() async {
    try {
      final j = jsonDecode(await _storeFile.readAsString());
      if (j is Map && mounted) {
        List<Map<String, String>> parse(dynamic v) => (v as List? ?? const [])
            .whereType<Map>()
            .map((e) => {
                  'title': (e['title'] ?? '').toString(),
                  'url': (e['url'] ?? '').toString(),
                })
            .where((e) => e['url']!.isNotEmpty)
            .toList();
        final savedTabs =
            (j['tabs'] as List? ?? const []).whereType<Map>().take(20).toList();
        setState(() {
          _history = parse(j['history']);
          _bookmarks = parse(j['bookmarks']);
          if (savedTabs.isNotEmpty) {
            _tabs
              ..clear()
              ..addAll(savedTabs.map((e) {
                final t = _Tab(_nextId++);
                t.url = (e['url'] ?? '').toString();
                t.title = (e['title'] ?? '').toString();
                t.desktop = e['desktop'] == true;
                t.zoom = ((e['zoom'] as num?)?.toInt() ?? 100).clamp(50, 200);
                return t;
              }));
            _active = ((j['activeTab'] as num?)?.toInt() ?? 0)
                .clamp(0, _tabs.length - 1);
            _syncInput();
          }
        });
      }
    } catch (_) {}
  }

  /// 写完回读验落盘，失败返回 false 不假报收藏好。标签一并存。
  Future<bool> _saveStore() async {
    try {
      final data = jsonEncode({
        'history': _history,
        'bookmarks': _bookmarks,
        'tabs': [
          for (final t in _tabs)
            {
              'url': t.url,
              'title': t.title,
              'desktop': t.desktop,
              'zoom': t.zoom,
            },
        ],
        'activeTab': _active,
      });
      await _storeFile.writeAsString(data, flush: true);
      return await _storeFile.readAsString() == data;
    } catch (_) {
      return false;
    }
  }

  void _remember(String title, String url) {
    if (url.isEmpty) return;
    _history.removeWhere((e) => e['url'] == url);
    _history.insert(0, {'title': title.isEmpty ? url : title, 'url': url});
    if (_history.length > 50) _history = _history.sublist(0, 50);
    _saveStore();
  }

  bool get _isBookmarked => _bookmarks.any((e) => e['url'] == _tab.url);

  Future<void> _toggleBookmark() async {
    final tab = _tab;
    if (tab.url.isEmpty) {
      _snack('还没打开网页，没什么可收藏');
      return;
    }
    final before = List<Map<String, String>>.from(_bookmarks);
    final wasBookmarked = _isBookmarked;
    setState(() {
      if (wasBookmarked) {
        _bookmarks.removeWhere((e) => e['url'] == tab.url);
      } else {
        _bookmarks.insert(0, {
          'title': tab.title.isEmpty ? tab.url : tab.title,
          'url': tab.url,
        });
      }
    });
    if (!await _saveStore()) {
      if (mounted) setState(() => _bookmarks = before);
      _snack('没存上，收藏还是原来的，再试一次');
      return;
    }
    _snack(wasBookmarked ? '取消收藏了' : '收藏好了');
  }

  void _snack(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  // ---------- 搜索 / 打开 ----------
  Future<void> _submit(String raw) async {
    final s = raw.trim();
    if (s.isEmpty) return;
    FocusScope.of(context).unfocus();
    final uri = normalizeWebInput(s);
    if (uri != null) {
      await _openUrl(uri.toString());
      return;
    }
    final tab = _tab;
    setState(() {
      tab.loading = true;
      tab.progress = 0.15;
      tab.error = '';
      tab.lastQuery = s;
      tab.showReader = false;
      tab.readerPage = null;
    });
    try {
      final results = await (widget.searcher ?? WebReader.search)(s);
      if (!mounted) return;
      setState(() {
        tab.results = results;
        tab.loading = false;
        tab.progress = 1;
        tab.title = '';
        tab.url = '';
        _syncInput();
      });
      _persistTabs();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        tab.loading = false;
        tab.progress = 0;
        tab.error = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  Future<void> _openUrl(String url) async {
    final tab = _tab;
    setState(() {
      tab.error = '';
      tab.showReader = false;
      tab.readerPage = null;
      tab.results = const [];
      tab.url = url;
      tab.loading = true;
      tab.progress = 0.1;
      _syncInput();
    });
    _remember(tab.title, url);
    if (_useWebView && tab.channel != null) {
      try {
        await tab.channel!.invokeMethod('loadUrl', {'url': url});
        return;
      } catch (e) {
        if (mounted) {
          setState(() {
            tab.loading = false;
            tab.error = '网页打不开：${humanErrorText(e, layer: '网络')}';
          });
        }
        return;
      }
    }
    if (_useWebView) return; // 等 WebView 建好后由 initialUrl 打开
    await _readCurrent(url: url);
  }

  Future<void> _readCurrent({String? url}) async {
    final tab = _tab;
    final target = url ?? tab.url;
    if (target.isEmpty) return;
    setState(() {
      tab.loading = true;
      tab.error = '';
    });
    try {
      WebPageText? page;
      if (_useWebView && tab.channel != null && url == null) {
        try {
          final raw = await tab.channel!.invokeMethod<String>('extractText');
          final decoded = raw == null ? null : jsonDecode(raw);
          final j = decoded is String ? jsonDecode(decoded) : decoded;
          if (j is Map && (j['text'] ?? '').toString().trim().length >= 20) {
            page = WebPageText(
              title: (j['title'] ?? tab.title).toString(),
              url: (j['url'] ?? target).toString(),
              text: (j['text'] ?? '').toString(),
            );
          }
        } catch (_) {}
      }
      page ??= await (widget.reader ?? WebReader.read)(Uri.parse(target));
      if (!mounted) return;
      setState(() {
        tab.readerPage = page;
        tab.showReader = true;
        tab.title = page!.title;
        tab.url = page.url;
        tab.loading = false;
        tab.progress = 1;
        _syncInput();
      });
      _remember(page.title, page.url);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        tab.loading = false;
        tab.error = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  Future<void> _sendToCharacter() async {
    var page = _tab.readerPage;
    if (page == null) {
      await _readCurrent();
      page = _tab.readerPage;
    }
    if (page == null || !mounted) return;
    final text = page.toShareText();
    if (widget.onSendToCharacter != null) {
      widget.onSendToCharacter!(text);
      Navigator.of(context).pop();
    } else {
      await Clipboard.setData(ClipboardData(text: text));
      _snack('已复制这一页，回聊天粘贴发给角色');
    }
  }

  // ---------- 原生 WebView ----------
  void _onWebViewCreated(_Tab tab, int id) {
    final ch = MethodChannel('xi/webview_$id');
    tab.channel = ch;
    ch.setMethodCallHandler((call) async {
      if (!mounted) return null;
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final isActive = identical(tab, _tab);
      switch (call.method) {
        case 'onPageStarted':
          setState(() {
            tab.loading = true;
            tab.error = '';
            tab.url = (args['url'] ?? tab.url).toString();
            if (isActive) _syncInput();
          });
        case 'onProgress':
          final p = (args['progress'] as num?)?.toDouble() ?? 0;
          setState(() {
            tab.progress = (p / 100).clamp(0, 1).toDouble();
            tab.loading = p < 100;
          });
        case 'onTitle':
          setState(() => tab.title = (args['title'] ?? '').toString());
        case 'onPageFinished':
          setState(() {
            tab.loading = false;
            tab.progress = 1;
            tab.url = (args['url'] ?? tab.url).toString();
            final t = (args['title'] ?? '').toString();
            if (t.isNotEmpty) tab.title = t;
            tab.canGoBack = args['canGoBack'] == true;
            tab.canGoForward = args['canGoForward'] == true;
            if (isActive) _syncInput();
          });
          _remember(tab.title, tab.url);
        case 'onError':
          setState(() {
            tab.loading = false;
            tab.error = (args['message'] ?? '网页打不开').toString();
          });
        case 'onFindResult':
          if (isActive) {
            setState(() {
              _findActive = (args['active'] as num?)?.toInt() ?? -1;
              _findCount = (args['count'] as num?)?.toInt() ?? 0;
            });
          }
        case 'onDownload':
          if (isActive) _snack('这个链接是下载文件，浏览器里打不开');
      }
      return null;
    });
    if (tab.desktop) {
      ch.invokeMethod(
          'setDesktopMode', {'enabled': true}).catchError((_) => null);
    }
    if (tab.zoom != 100) {
      ch.invokeMethod('setZoom', {'percent': tab.zoom}).catchError((_) => null);
    }
    if (tab.url.isNotEmpty) {
      ch.invokeMethod('loadUrl', {'url': tab.url}).catchError((_) => null);
    }
  }

  Future<void> _webAction(String method, [Map<String, dynamic>? args]) async {
    final ch = _tab.channel;
    if (ch == null) return;
    try {
      await ch.invokeMethod(method, args);
    } catch (_) {}
  }

  Future<void> _toggleDesktop() async {
    final tab = _tab;
    if (tab.url.isEmpty) {
      _snack('先打开一个网页，再切电脑版');
      return;
    }
    setState(() => tab.desktop = !tab.desktop);
    _persistTabs();
    await _webAction('setDesktopMode', {'enabled': tab.desktop});
    _snack(tab.desktop ? '电脑版网页' : '手机版网页');
  }

  Future<void> _setZoom(int percent) async {
    final tab = _tab;
    if (tab.url.isEmpty) {
      _snack('先打开一个网页，再缩放');
      return;
    }
    setState(() => tab.zoom = percent.clamp(50, 200));
    _persistTabs();
    await _webAction('setZoom', {'percent': tab.zoom});
  }

  void _runFind(String q) {
    setState(() {
      _findActive = -1;
      _findCount = 0;
    });
    _webAction('find', {'query': q.trim()});
  }

  /// 历史/收藏列表：历史可单条删、也可清空，删完验落盘，
  /// 没存上退回原样并明说，不假报删好了。
  void _showList(String title, List<Map<String, String>> items,
      {bool deletable = false}) {
    final xi = context.xi;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> removeWhere(
              bool Function(Map<String, String>) test, String doneMsg) async {
            final before = List<Map<String, String>>.from(_history);
            setState(() => _history = _history.where((e) => !test(e)).toList());
            setSheet(() {});
            if (!await _saveStore()) {
              if (mounted) setState(() => _history = before);
              setSheet(() {});
              _snack('没删成，历史还是原来的，再试一次');
              return;
            }
            _snack(doneMsg);
          }

          final shown = deletable ? _history : items;
          return SafeArea(
            child: Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              decoration: BoxDecoration(
                color: Theme.of(ctx).brightness == Brightness.dark
                    ? XiBrand.deepSea2
                    : Colors.white,
                borderRadius: BorderRadius.circular(XiRadius.sheet),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Expanded(
                    child: Text(title,
                        style: TextStyle(
                            fontSize: XiType.title,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                  ),
                  if (deletable && shown.isNotEmpty)
                    TextButton(
                      onPressed: () => removeWhere((_) => true, '历史清空了'),
                      child: const Text('清空全部'),
                    ),
                ]),
                const SizedBox(height: XiSpace.sm),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('还没有', style: TextStyle(color: xi.muted)),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      // shrinkWrap 保留：弹层高度随内容，去了会撑满屏
                      shrinkWrap: true,
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final e = shown[i];
                        return TideListTile(
                          leading: TideIconCircle(
                              size: 34,
                              child: Icon(Icons.language_rounded,
                                  size: XiIconSize.md, color: xi.primary)),
                          title: e['title'] ?? '',
                          subtitle: e['url'],
                          showChevron: !deletable,
                          trailing: deletable
                              ? IconButton(
                                  tooltip: '删掉这条历史',
                                  icon: Icon(Icons.delete_outline_rounded,
                                      size: 20, color: xi.muted),
                                  onPressed: () => removeWhere(
                                      (x) => x['url'] == e['url'], '这条历史删掉了'),
                                )
                              : null,
                          onTap: () {
                            Navigator.pop(ctx);
                            _openUrl(e['url'] ?? '');
                          },
                        );
                      },
                    ),
                  ),
              ]),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final tab = _tab;
    return GlassRoot(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(tab.label == '新标签页' ? '浏览器' : tab.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          actions: [
            IconButton(
              tooltip: tr(_isBookmarked ? '取消收藏' : '收藏这一页'),
              onPressed: tab.url.isEmpty ? null : _toggleBookmark,
              icon: Icon(_isBookmarked
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded),
            ),
            PopupMenuButton<String>(
              tooltip: tr('浏览器菜单'),
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (v) {
                switch (v) {
                  case 'reload':
                    if (_useWebView) {
                      _webAction('reload');
                    } else if (tab.url.isNotEmpty) {
                      _readCurrent(url: tab.url);
                    }
                  case 'bookmark':
                    _toggleBookmark();
                  case 'desktop':
                    _toggleDesktop();
                  case 'find':
                    setState(() => _findOpen = true);
                  case 'zoomIn':
                    _setZoom(tab.zoom + 10);
                  case 'zoomOut':
                    _setZoom(tab.zoom - 10);
                  case 'zoomReset':
                    _setZoom(100);
                  case 'history':
                    _showList('历史记录', _history, deletable: true);
                  case 'bookmarks':
                    _showList('收藏', _bookmarks);
                  case 'copy':
                    Clipboard.setData(ClipboardData(text: tab.url));
                    _snack('链接已复制');
                }
              },
              // 每项带图标和当前状态；没打开网页时禁用并写明原因，
              // 不再一排光秃秃的灰字让人猜为什么点不了。
              itemBuilder: (_) {
                final hasPage = tab.url.isNotEmpty;
                PopupMenuItem<String> item(
                        String value, IconData icon, String title,
                        {String? subtitle, bool enabled = true}) =>
                    PopupMenuItem<String>(
                      value: value,
                      enabled: enabled,
                      child: Row(children: [
                        Icon(icon,
                            size: 19, color: enabled ? xi.primary : xi.muted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(title, style: _menuText),
                                if (subtitle != null)
                                  Text(subtitle,
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: xi.muted,
                                          fontFamilyFallback: const [
                                            'NotoSansCJK',
                                            'DejaVuSans'
                                          ])),
                              ]),
                        ),
                      ]),
                    );
                const needPage = '先打开一个网页';
                return [
                  item('reload', Icons.refresh_rounded, '刷新',
                      subtitle: hasPage ? null : needPage, enabled: hasPage),
                  item(
                      'bookmark',
                      _isBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      _isBookmarked ? '取消收藏' : '收藏这一页',
                      subtitle: hasPage ? null : needPage,
                      enabled: hasPage),
                  CheckedPopupMenuItem<String>(
                    value: 'desktop',
                    checked: tab.desktop,
                    enabled: hasPage,
                    child: Text('电脑版网页', style: _menuText),
                  ),
                  item('find', Icons.find_in_page_outlined, '页内查找',
                      subtitle: hasPage ? null : needPage, enabled: hasPage),
                  item('zoomIn', Icons.zoom_in_rounded, '放大',
                      subtitle: hasPage ? '现在 ${tab.zoom}%' : needPage,
                      enabled: hasPage && tab.zoom < 200),
                  item('zoomOut', Icons.zoom_out_rounded, '缩小',
                      subtitle: hasPage ? '现在 ${tab.zoom}%' : needPage,
                      enabled: hasPage && tab.zoom > 50),
                  item('zoomReset', Icons.fit_screen_outlined, '缩放恢复 100%',
                      enabled: hasPage && tab.zoom != 100),
                  const PopupMenuDivider(),
                  item('history', Icons.history_rounded, '历史记录',
                      subtitle:
                          _history.isEmpty ? '还没有' : '${_history.length} 条'),
                  item('bookmarks', Icons.bookmarks_outlined, '收藏',
                      subtitle: _bookmarks.isEmpty
                          ? '还没有'
                          : '${_bookmarks.length} 条'),
                  item('copy', Icons.link_rounded, '复制链接',
                      subtitle: hasPage ? null : needPage, enabled: hasPage),
                ];
              },
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(children: [
            _tabStrip(context),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    textInputAction: TextInputAction.go,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      hintText: tr('搜点什么，或输入网址'),
                      prefixIcon: Icon(
                          tab.url.startsWith('https://')
                              ? Icons.lock_rounded
                              : Icons.search_rounded,
                          size: 18),
                      suffixIcon: _input.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: () => setState(() => _input.clear()),
                            ),
                      isDense: true,
                      filled: true,
                      fillColor: xi.soft,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(XiRadius.capsule),
                        borderSide: BorderSide(color: xi.line, width: 0.7),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(XiRadius.capsule),
                        borderSide: BorderSide(color: xi.line, width: 0.7),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(XiRadius.capsule),
                        borderSide: const BorderSide(
                            color: XiBrand.primaryGradA, width: 0.9),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _submit,
                  ),
                ),
                const SizedBox(width: XiSpace.sm),
                TidePillButton(
                    label: '打开',
                    primary: true,
                    onTap: () => _submit(_input.text)),
              ]),
            ),
            if (_findOpen) _findBar(context),
            SizedBox(
              height: 3,
              child: tab.loading
                  ? LinearProgressIndicator(
                      value: tab.progress > 0 && tab.progress < 1
                          ? tab.progress
                          : null,
                      minHeight: 3,
                      color: xi.primary,
                      backgroundColor: xi.soft,
                    )
                  : const SizedBox.shrink(),
            ),
            if (tab.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TideCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(children: [
                    Icon(Icons.wifi_off_rounded, color: xi.danger, size: 20),
                    const SizedBox(width: XiSpace.sm),
                    Expanded(
                        child: Text(tab.error,
                            style: TextStyle(
                                fontSize: XiType.bodySmall, color: xi.text))),
                    TidePillButton(
                        label: '重试',
                        small: true,
                        onTap: () => tab.url.isNotEmpty
                            ? _openUrl(tab.url)
                            : _submit(tab.lastQuery)),
                  ]),
                ),
              ),
            Expanded(child: _body(context)),
            _toolbar(context),
          ]),
        ),
      ),
    );
  }

  /// 标签栏：像电脑浏览器顶上那排标签，点切换、× 关闭、+ 新开。
  Widget _tabStrip(BuildContext context) {
    final xi = context.xi;
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        children: [
          for (var i = 0; i < _tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Semantics(
                button: true,
                selected: i == _active,
                label: '标签页 ${_tabs[i].label}',
                child: GestureDetector(
                  onTap: () => _switchTab(i),
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 168),
                    padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
                    decoration: BoxDecoration(
                      gradient: i == _active
                          ? const LinearGradient(colors: [
                              XiBrand.primaryGradA,
                              XiBrand.primaryGradB
                            ])
                          : null,
                      color: i == _active ? null : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                          color: i == _active ? Colors.transparent : xi.line,
                          width: 0.7),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.language_rounded,
                          size: 15, color: i == _active ? xi.onMine : xi.muted),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(_tabs[i].label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: i == _active
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: i == _active ? xi.onMine : xi.muted)),
                      ),
                      IconButton(
                        tooltip: '关闭标签页',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 30, minHeight: 30),
                        onPressed: () => _closeTab(i),
                        icon: Icon(Icons.close_rounded,
                            size: 15,
                            color: i == _active ? xi.onMine : xi.muted),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: xi.soft,
              shape: BoxShape.circle,
              border: Border.all(color: xi.line, width: 0.7),
            ),
            child: IconButton(
              tooltip: '新标签页',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              onPressed: () => _newTab(),
              icon: Icon(Icons.add_rounded, size: 20, color: xi.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _findBar(BuildContext context) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _findInput,
            autofocus: true,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: tr('在这一页里找'),
              isDense: true,
              filled: true,
              fillColor: xi.soft,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(XiRadius.capsule),
                borderSide: BorderSide.none,
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            onSubmitted: _runFind,
            onChanged: _runFind,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          _findCount > 0 ? '${_findActive + 1}/$_findCount' : '0 处',
          style: TextStyle(fontSize: XiType.caption, color: xi.muted),
        ),
        IconButton(
          tooltip: '上一个',
          visualDensity: VisualDensity.compact,
          onPressed: _findCount > 0 ? () => _webAction('findPrev') : null,
          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
        ),
        IconButton(
          tooltip: '下一个',
          visualDensity: VisualDensity.compact,
          onPressed: _findCount > 0 ? () => _webAction('findNext') : null,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
        ),
        IconButton(
          tooltip: '关掉查找',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            setState(() => _findOpen = false);
            _webAction('clearFind');
          },
          icon: const Icon(Icons.close_rounded, size: 18),
        ),
      ]),
    );
  }

  Widget _body(BuildContext context) {
    final xi = context.xi;
    // 网页层常驻：切到新标签/阅读模式也不销毁其他标签的实时画面
    final webLayer = _useWebView && _tabs.any((t) => t.url.isNotEmpty)
        ? IndexedStack(
            index: _active,
            children: [
              for (final t in _tabs)
                if (t.url.isEmpty)
                  const SizedBox.expand()
                else
                  AndroidView(
                    key: ValueKey('tab-${t.id}'),
                    viewType: 'xi/webview',
                    creationParams: {'initialUrl': t.url},
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: (id) => _onWebViewCreated(t, id),
                  ),
            ],
          )
        : null;
    final overlay = _overlay(context);
    if (webLayer == null) return overlay ?? const SizedBox.expand();
    if (overlay == null) return webLayer;
    return Stack(fit: StackFit.expand, children: [
      webLayer,
      ColoredBox(color: xi.bg, child: overlay),
    ]);
  }

  Widget? _overlay(BuildContext context) {
    final xi = context.xi;
    final tab = _tab;
    if (tab.showReader && tab.readerPage != null) {
      final page = tab.readerPage!;
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        children: [
          Row(children: [
            const TideCapsuleTag('阅读模式', filled: true),
            const SizedBox(width: XiSpace.sm),
            Expanded(
              child: Text(page.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
            ),
          ]),
          const SizedBox(height: XiSpace.md),
          Text(page.title,
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w700, color: xi.text)),
          const SizedBox(height: XiSpace.md),
          SelectableText(page.text,
              style: TextStyle(
                  fontSize: XiType.emphasis, height: 1.65, color: xi.text)),
        ],
      );
    }
    if (tab.results.isNotEmpty && tab.url.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        children: [
          Text('找到 ${tab.results.length} 条，点一条打开',
              style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          const SizedBox(height: XiSpace.sm),
          for (final r in tab.results)
            Padding(
              padding: const EdgeInsets.only(bottom: XiSpace.sm),
              child: TideCard(
                onTap: () => _openUrl(r.url),
                padding: const EdgeInsets.all(14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.title,
                          style: TextStyle(
                              fontSize: XiType.emphasis,
                              fontWeight: FontWeight.w600,
                              color: xi.text)),
                      const SizedBox(height: 4),
                      Text(r.host,
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.primary)),
                      if (r.snippet.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(r.snippet,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: XiType.bodySmall,
                                height: 1.45,
                                color: xi.muted)),
                      ],
                    ]),
              ),
            ),
        ],
      );
    }
    if (_useWebView && tab.url.isNotEmpty) return null; // 直接看实时网页
    // 新标签页：快捷方式（收藏+最近）+ 说明，像电脑浏览器首页
    final shortcuts = <Map<String, String>>[];
    final seen = <String>{};
    for (final e in [..._bookmarks, ..._history]) {
      if (seen.add(e['url'] ?? '')) shortcuts.add(e);
      if (shortcuts.length >= 8) break;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
      children: [
        TideCard(
          tier: XiGlassTier.hero,
          radius: XiRadius.hero,
          padding: const EdgeInsets.all(XiSpace.lg),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.travel_explore_outlined, size: 22, color: xi.primary),
              const SizedBox(width: XiSpace.sm),
              Text('查资料、看网页',
                  style: TextStyle(
                      fontSize: XiType.title,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
            ]),
            const SizedBox(height: XiSpace.sm),
            Text(
              tab.loading
                  ? '正在打开…'
                  : '像电脑浏览器一样用：多标签、点链接、填表单、电脑版网页都在菜单里。打开后可以发给角色一起看。',
              style: TextStyle(
                  fontSize: XiType.bodySmall, height: 1.5, color: xi.muted),
            ),
          ]),
        ),
        if (shortcuts.isNotEmpty) ...[
          const SizedBox(height: XiSpace.lg),
          Text('常去的',
              style: TextStyle(
                  fontSize: XiType.bodySmall,
                  fontWeight: FontWeight.w600,
                  color: xi.text)),
          const SizedBox(height: XiSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in shortcuts)
                ActionChip(
                  avatar:
                      Icon(Icons.language_rounded, size: 16, color: xi.primary),
                  label: Text(e['title'] ?? '',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: () => _openUrl(e['url'] ?? ''),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _toolbar(BuildContext context) {
    final xi = context.xi;
    final tab = _tab;
    Widget btn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
          tooltip: tip,
          onPressed: onTap,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 40, height: 44),
          icon: Icon(icon, size: 22, color: onTap == null ? xi.muted : xi.text),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: xi.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: xi.line, width: 0.7),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 12,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Row(children: [
        btn(Icons.arrow_back_rounded, '后退',
            _useWebView && tab.canGoBack ? () => _webAction('goBack') : null),
        btn(
            Icons.arrow_forward_rounded,
            '前进',
            _useWebView && tab.canGoForward
                ? () => _webAction('goForward')
                : null),
        btn(
            tab.loading ? Icons.close_rounded : Icons.refresh_rounded,
            tab.loading ? '停止加载' : '刷新',
            _useWebView
                ? () => _webAction(tab.loading ? 'stop' : 'reload')
                : (tab.url.isEmpty ? null : () => _readCurrent(url: tab.url))),
        btn(Icons.add_box_outlined, '新标签页', () => _newTab()),
        btn(
            Icons.article_outlined,
            tab.showReader ? '回到网页' : '阅读模式',
            tab.url.isEmpty
                ? null
                : () {
                    if (tab.showReader) {
                      setState(() => tab.showReader = false);
                    } else {
                      _readCurrent();
                    }
                  }),
        const SizedBox(width: 4),
        Flexible(
          child: TidePillButton(
            label: '发给角色看',
            primary: true,
            small: true,
            onTap: tab.url.isEmpty ? null : _sendToCharacter,
          ),
        ),
      ]),
    );
  }
}
