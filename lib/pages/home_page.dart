import 'dart:async';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../api/xi_auto_login.dart';
import '../theme/tokens.dart';
import 'about_page.dart';
import 'my_xi_page.dart';
import 'chat_page.dart';
import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // 第一次进来就把通知权限要了（引擎进度/后台回复提醒都要用）
    XiNotify.request();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [_ChatsTab(), _DiscoverTab(), _MeTab()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        height: 64,
        backgroundColor: xi.surface,
        indicatorColor: xi.accent.withValues(alpha: 0.22),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: '消息'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: '发现'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我'),
        ],
      ),
    );
  }
}

class _ChatsTab extends StatefulWidget {
  const _ChatsTab();

  @override
  State<_ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<_ChatsTab> {
  List<Map<String, dynamic>> _items = const [];
  String _bound = '';
  bool _loading = true;
  bool _loggedIn = false;
  bool _searching = false;
  String _query = '';
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (!XiApi.base.contains('3083')) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 4), () {
      if (mounted && !_loggedIn) _load();
    });
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      setState(() {
        _loggedIn = false;
        _loading = false;
        _items = const [];
      });
      _scheduleRetry();
      return;
    }
    try {
      final j = await XiApi.I.sessionsRaw();
      if (!mounted) return;
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      setState(() {
        _loggedIn = true;
        _loading = false;
        _items = items;
        _bound = (j['bound'] ?? '').toString();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loggedIn = true;
        });
      }
    }
  }

  Future<void> _open(String? sessionId) async {
    if (sessionId != null) {
      try {
        await XiApi.I.setSession(sessionId);
      } catch (_) {}
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatPage()));
    _load();
  }

  Future<void> _new() async {
    if (!XiApi.I.loggedIn) {
      _open(null);
      return;
    }
    try {
      final id = await XiApi.I.newSession();
      if (!mounted) return;
      await _open(id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('新建没成')));
      }
    }
  }

  Future<void> _rename(String sessionId, String title) async {
    final ctl = TextEditingController(text: title);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('改个名字'),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('好'),
          ),
        ],
      ),
    );
    if (next == null || next.isEmpty || next == title) return;
    try {
      await XiApi.I.renameSession(sessionId, next);
      _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('改名没成')));
      }
    }
  }

  String _time(dynamic v) {
    if (v == null) return '';
    if (v is num) {
      final d = DateTime.fromMillisecondsSinceEpoch(v.toInt());
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    }
    final s = v.toString();
    if (s.length >= 16 && s.contains('T')) return s.substring(11, 16);
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: '搜聊天…', border: InputBorder.none),
                onChanged: (v) => setState(() => _query = v),
              )
            : const Text('消息', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _query = '';
            }),
            icon: Icon(_searching ? Icons.close : Icons.search),
          ),
          IconButton(onPressed: _new, icon: const Icon(Icons.add_circle_outline)),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            if (!_loggedIn)
              ListTile(
                leading: CircleAvatar(backgroundColor: xi.mine, child: Text('汐', style: TextStyle(color: xi.onMine))),
                title: const Text('汐'),
                subtitle: Text('点开，输入暗号连接', style: TextStyle(color: xi.muted)),
                onTap: () => _open(null),
              )
            else if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Center(child: Text('还没有聊天，点右上角 ＋ 新建', style: TextStyle(color: xi.muted))),
              )
            else
              for (final item in _items.where((it) =>
                  _query.trim().isEmpty ||
                  (it['title'] ?? '').toString().toLowerCase().contains(_query.trim().toLowerCase())))
                ListTile(
                  leading: CircleAvatar(backgroundColor: xi.mine, child: Text('汐', style: TextStyle(color: xi.onMine))),
                  title: Text(
                    ((item['title'] ?? '').toString().trim().isEmpty) ? '新聊天' : item['title'].toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_time(item['updatedAt']), style: TextStyle(color: xi.muted, fontSize: 12)),
                  trailing: item['sessionId'] == _bound
                      ? Text('当前', style: TextStyle(fontSize: 11, color: xi.primary))
                      : null,
                  onTap: () => _open(item['sessionId'].toString()),
                  onLongPress: () => _rename(item['sessionId'].toString(), (item['title'] ?? '').toString()),
                ),
          ],
        ),
      ),
    );
  }
}

class _DiscoverTab extends StatefulWidget {
  const _DiscoverTab();

  @override
  State<_DiscoverTab> createState() => _DiscoverTabState();
}

class _DiscoverTabState extends State<_DiscoverTab> {
  bool _loading = true;
  bool _busy = false;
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
      final j = await XiApi.I.moments();
      if (!mounted) return;
      setState(() {
        _items = (j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _busy = j['busy'] == true;
        _loading = false;
        _err = '';
      });
      if (_busy) _watch();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = '$e';
        });
      }
    }
  }

  void _watch() {
    Future<void>.delayed(const Duration(seconds: 3), () async {
      if (!mounted) return;
      try {
        final j = await XiApi.I.moments();
        if (!mounted) return;
        setState(() {
          _items = (j['items'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _busy = j['busy'] == true;
        });
        if (_busy) _watch();
      } catch (_) {}
    });
  }

  Future<void> _newMoment() async {
    try {
      await XiApi.I.momentNew();
      if (mounted) {
        setState(() => _busy = true);
        _watch();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没写成：$e')));
      }
    }
  }

  Future<void> _like(Map<String, dynamic> m) async {
    try {
      await XiApi.I.momentLike((m['id'] ?? '').toString());
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没点上：$e')));
      }
    }
  }

  Future<void> _comment(Map<String, dynamic> m) async {
    final ctl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('说点什么'),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('评论'),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    try {
      await XiApi.I.momentComment((m['id'] ?? '').toString(), text);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没评论上：$e')));
      }
    }
  }

  String _ago(dynamic v) {
    final ms = (v as num?)?.toInt() ?? 0;
    if (ms <= 0) return '';
    final d = DateTime.now().millisecondsSinceEpoch - ms;
    if (d < 60000) return '刚发';
    if (d < 3600000) return '${(d / 60000).floor()} 分钟前';
    if (d < 86400000) return '${(d / 3600000).floor()} 小时前';
    return '${(d / 86400000).floor()} 天前';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(
        title: const Text('朋友圈'),
        actions: [
          IconButton(
            tooltip: '让汐发一条',
            onPressed: _busy ? null : _newMoment,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('这会儿读不到朋友圈：$_err',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: xi.muted)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (_busy)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('汐正在写一条新动态…',
                            style: TextStyle(fontSize: 12, color: xi.muted)),
                      ),
                    if (_items.isEmpty && !_busy)
                      Padding(
                        padding: const EdgeInsets.only(top: 60),
                        child: Center(
                            child: Text('汐还没有发过动态',
                                style: TextStyle(color: xi.muted))),
                      ),
                    for (final m in _items)
                      Card(
                        elevation: 0,
                        color: xi.surface,
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: xi.line, width: 0.6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 13,
                                    backgroundColor: xi.mine,
                                    child: Text('汐',
                                        style: TextStyle(
                                            fontSize: 10, color: xi.onMine)),
                                  ),
                                  const SizedBox(width: 8),
                                  const Text('汐',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600)),
                                  const Spacer(),
                                  Text(_ago(m['time']),
                                      style: TextStyle(
                                          fontSize: 11, color: xi.muted)),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Text((m['text'] ?? '').toString(),
                                  style: const TextStyle(
                                      fontSize: 15, height: 1.5)),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  TextButton.icon(
                                    onPressed: () => _like(m),
                                    icon: Icon(
                                        m['liked'] == true
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                        size: 16),
                                    label: Text(m['liked'] == true ? '已赞' : '赞'),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _comment(m),
                                    icon: const Icon(Icons.chat_bubble_outline, size: 16),
                                    label: const Text('评论'),
                                  ),
                                ],
                              ),
                              if (m['comments'] is List)
                                for (final c in (m['comments'] as List).whereType<Map>())
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                        '${c['by'] == 'xi' ? '汐' : '你'}：${(c['text'] ?? '').toString()}',
                                        style: const TextStyle(fontSize: 13, height: 1.5)),
                                  ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}

class _MeTab extends StatefulWidget {
  const _MeTab();

  @override
  State<_MeTab> createState() => _MeTabState();
}

class _MeTabState extends State<_MeTab> {
  String _engine = '还没检查';

  Future<void> _check() async {
    setState(() => _engine = '正在连引擎…');
    try {
      final r = await http
          .get(Uri.parse('${XiApi.base}/'))
          .timeout(const Duration(seconds: 5));
      setState(() => _engine = '引擎有响应（HTTP ${r.statusCode}）');
    } catch (_) {
      setState(() => _engine = '没连上：先打开旧汐 App 让引擎跑着');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: const Text('我的汐'),
            subtitle: const Text('人设、记忆、语音'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MyXiPage()),
            ),
          ),
          ListTile(
            title: const Text('设置'),
            subtitle: const Text('权限、通知、外观'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
          ListTile(
            title: const Text('引擎'),
            subtitle: Text(_engine),
            trailing: TextButton(onPressed: _check, child: const Text('检查一下')),
          ),
          ListTile(
            title: const Text('关于'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AboutPage()),
            ),
          ),
        ],
      ),
    );
  }
}
