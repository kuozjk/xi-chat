import 'dart:async';
import 'package:flutter/services.dart';
import '../widgets/tr_text.dart';
import 'package:http/http.dart' as http;
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../theme/theme_controller.dart';
import '../character/character.dart';
import 'about_page.dart';
import 'characters_page.dart';
import '../memory/local_memory.dart';
import 'notification_page.dart';
import 'our_days_page.dart';
import 'chat_page.dart';
import 'settings_page.dart';
import 'appearance_page.dart';
import 'voice_page.dart';
import 'model_page.dart';
import 'persona_page.dart';
import 'memory_page.dart';
import 'tasks_page.dart';
import 'plugins_page.dart';
import 'files_page.dart';
import '../widgets/glass.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _index = 0;
  StreamSubscription<Map<String, dynamic>>? _evSub;
  Timer? _evRetry;
  Timer? _bannerTimer;
  String _bannerText = '';
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 第一次进来就把通知权限要了（引擎进度/后台回复提醒都要用）
    XiNotify.request();
    _listenEvents();
    AppPrefs.I.addListener(_onPrefs);
    _checkOpenChat();
  }

  Future<void> _checkOpenChat() async {
    try {
      final open = await const MethodChannel('xi/audio').invokeMethod<bool>('consumeOpenChat');
      if (open == true && mounted) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatPage()));
      }
    } catch (_) {}
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppPrefs.I.removeListener(_onPrefs);
    WidgetsBinding.instance.removeObserver(this);
    _evSub?.cancel();
    _evRetry?.cancel();
    _bannerTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed) {
      _listenEvents();
      _checkOpenChat();
    }
  }

  Future<void> _listenEvents() async {
    try {
      await XiAutoLogin.ensure();
      if (!mounted) return;
      if (!XiApi.I.loggedIn) {
        _scheduleEvRetry();
        return;
      }
      await _evSub?.cancel();
      _evSub = XiApi.I.events().listen(_onGlobalEvent);
    } catch (_) {
      _scheduleEvRetry();
    }
  }

  void _scheduleEvRetry() {
    _evRetry?.cancel();
    _evRetry = Timer(const Duration(seconds: 5), () {
      if (mounted) _listenEvents();
    });
  }

  void _onGlobalEvent(Map<String, dynamic> ev) {
    if (ev['type'] != 'message') return;
    final m = ev['message'];
    if (m is! Map) return;
    if ((m['role'] ?? '') != 'assistant') return;
    if (m['live'] == true) return;
    final text = (m['text'] ?? '').toString().trim();
    if (text.isEmpty) return;
    if (XiNotify.chatOpen) return;
    final preview = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    XiNotify.show(CharacterStore.I.profile.name, preview);
    if (AppPrefs.I.notifyNew && !AppPrefs.I.inDnd) {
      setState(() => _bannerText = preview);
      _bannerTimer?.cancel();
      _bannerTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _bannerText = '');
      });
    }
  }

  void _openChatFromBanner() {
    _bannerTimer?.cancel();
    setState(() => _bannerText = '');
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatPage()));
  }

  @override
  Widget build(BuildContext context) {
    final simple = AppPrefs.I.simpleMode;
    final idx = _index.clamp(0, 2);
    return GlassRoot(child: Scaffold(
      body: Stack(
        children: [
          IndexedStack(
            index: idx,
children: const [_ChatsTab(), _DiscoverTab(), _MeTab()],
          ),
          if (_bannerText.isNotEmpty)
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 12,
              right: 12,
              child: GestureDetector(
                onTap: _openChatFromBanner,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  decoration: BoxDecoration(
                    color: context.xi.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? const Color(0x33FFFFFF)
                            : const Color(0xE6FFFFFF)),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 16,
                          offset: Offset(0, 6))
                    ],
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.chat_bubble_rounded,
                          size: 16, color: context.xi.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${CharacterStore.I.profile.name}：$_bannerText',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12, color: context.xi.text)),
                      ),
                      Icon(Icons.chevron_right,
                          size: 16, color: context.xi.muted),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: _TideNavBar(
        index: idx,
        simple: simple,
        onChanged: (i) => setState(() => _index = i),
      ),
    ));
  }
}

class _TideNavBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onChanged;
  final bool simple;
  const _TideNavBar({required this.index, required this.onChanged, this.simple = false});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const items = [
      (Icons.chat_bubble_outline, Icons.chat_bubble, '消息'),
      (Icons.people_outline, Icons.people, '动态'),
      (Icons.person_outline, Icons.person, '我的'),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: GlassBlur(
          borderRadius: BorderRadius.circular(24),
          blur: 14,
          child: SizedBox(
            height: 58,
            child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () => onChanged(i),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                        decoration: BoxDecoration(
                          color: index == i ? xi.soft : Colors.transparent,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(index == i ? items[i].$2 : items[i].$1,
                                    size: 21, color: index == i ? xi.primary : xi.muted),
                                if (i == 0)
                                  ValueListenableBuilder<int>(
                                    valueListenable: XiNotify.unread,
                                    builder: (_, n, __) => n <= 0
                                        ? const SizedBox.shrink()
                                        : Positioned(
                                            right: -6,
                                            top: -3,
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 4, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: xi.danger,
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(n > 99 ? '99+' : '$n',
                                                  style: const TextStyle(
                                                      fontSize: 9,
                                                      height: 1.1,
                                                      color: Colors.white,
                                                      fontWeight: FontWeight.w600)),
                                            ),
                                          ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 1),
                            Text(items[i].$3,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: index == i ? xi.primary : xi.muted,
                                  fontWeight: index == i ? FontWeight.w600 : FontWeight.w400,
                                )),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String tip;
  const _RoundIconButton({required this.icon, this.onTap, this.tip = ''});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tip,
          child: Semantics(
            button: true,
            label: tip.isEmpty ? null : tip,
            child: Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: xi.surface,
            border: Border.all(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0x33FFFFFF)
                    : const Color(0xF2FFFFFF),
                width: 1),
          ),
          child: Icon(icon, size: 19, color: xi.text),
        ),
          ),
        ),
      ),
    );
  }
}

class _TideAvatar extends StatelessWidget {
  final double size;
  final String text;
  const _TideAvatar({this.size = 40, this.text = '角'});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [xi.primary, xi.accent]),
        border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.5),
      ),
      child: Text(text,
          style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.42,
              fontWeight: FontWeight.w600)),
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
    CharacterStore.I.addListener(_onCharacterChanged);
    _load();
  }

  void _onCharacterChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    _retry?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (!XiApi.isLocalEngine) return;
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
      final j = await XiApi.I.sessionsRaw(characterId: CharacterStore.I.profile.id);
      if (!mounted) return;
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      // 会话隔离：旧会话首次归给当前角色，之后只显示当前角色的会话
      await CharacterStore.I.claimLegacySessions(
          items.map((e) => e['sessionId'].toString()).toList());
      final mine = items
          .where((e) => CharacterStore.I.ownsSession(e['sessionId'].toString()))
          .toList();
      if (!mounted) return;
      setState(() {
        _loggedIn = true;
        _loading = false;
        _items = mine;
        _bound = (j['bound'] ?? '').toString();
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loggedIn = false;
        });
        _scheduleRetry();
      }
    }
  }

  Future<void> _open(String? sessionId) async {
    if (sessionId != null) {
      await CharacterStore.I.registerSession(sessionId);
      try {
        await XiApi.I.setSession(sessionId, characterId: CharacterStore.I.profile.id);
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
      final id = await XiApi.I.newSession(characterId: CharacterStore.I.profile.id);
      if (id != null) await CharacterStore.I.registerSession(id);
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
    final next = await showGlassDialog<String>(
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

  Widget _chatRow(BuildContext context, Map<String, dynamic> item) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final title = ((item['title'] ?? '').toString().trim().isEmpty)
        ? '新聊天'
        : item['title'].toString();
    final sid = item['sessionId'].toString();
    final preview = (item['preview'] ?? item['lastText'] ?? '').toString().trim();
    final avatarText = (item['title'] ?? '').toString().trim().isEmpty
        ? ch.initial
        : title.substring(0, 1);
    return TideCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () => _open(sid),
      child: Row(
        children: [
          _TideAvatar(size: 40, text: avatarText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: xi.text)),
                    ),
                    const SizedBox(width: 8),
                    Text(_time(item['updatedAt']),
                        style: TextStyle(fontSize: 11, color: xi.muted)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  preview.isEmpty
                      ? (sid == _bound ? '正在聊这个' : '点开聊聊')
                      : preview,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: xi.muted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '改名字',
            onPressed: () =>
                _rename(item['sessionId'].toString(), (item['title'] ?? '').toString()),
            icon: Icon(Icons.more_horiz, size: 20, color: xi.muted),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final q = _query.trim().toLowerCase();
    final visible = _items
        .where((it) => q.isEmpty || (it['title'] ?? '').toString().toLowerCase().contains(q))
        .toList();
    return GlassRoot(child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
            children: [
              Row(
                children: [
                  Text('XiCore',
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: xi.text)),
                  const Spacer(),
                  _RoundIconButton(icon: Icons.add, tip: '新建对话', onTap: _new),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                width: 64,
                height: 3,
                margin: const EdgeInsets.only(left: 2),
                decoration: BoxDecoration(
                  color: xi.accent.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              if (_searching)
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: '搜聊天…',
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                )
              else
                GestureDetector(
                  onTap: () => setState(() => _searching = true),
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: Theme.of(context).brightness == Brightness.dark
                            ? const [Color(0x3AFFFFFF), Color(0x18FFFFFF)]
                            : const [Color(0xE0FFFFFF), Color(0xB0FFFFFF)],
                      ),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0x33FFFFFF)
                              : const Color(0xF2FFFFFF),
                          width: 1),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.search, size: 19, color: xi.muted),
                        const SizedBox(width: 8),
                        Text('搜聊天…', style: TextStyle(fontSize: 14, color: xi.muted)),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              TideCard(
                color: xi.soft,
                outline: false,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const CharactersPage()),
                ),
                child: Row(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        _TideAvatar(size: 56, text: ch.initial),
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Container(
                            width: 13,
                            height: 13,
                            decoration: BoxDecoration(
                              color: (_loggedIn && !_loading)
                              ? const Color(0xFF3DDC97)
                              : const Color(0xFFB0B7C3),
                              shape: BoxShape.circle,
                              border: Border.all(color: xi.soft, width: 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('当前角色 · ${ch.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: xi.text)),
                          const SizedBox(height: 2),
                          Text(
                              _loading
                                  ? '正在连接引擎…'
                                  : (_loggedIn ? '在线 · ${ch.relation}' : '未连接 · ${ch.relation}'),
                              style: TextStyle(fontSize: 11, color: xi.muted)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: xi.surface,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: xi.line, width: 0.7),
                      ),
                      child: Text('切换',
                          style: TextStyle(fontSize: 11, color: xi.primary, fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 6),
                child: Text('消息', style: TextStyle(fontSize: 12, color: xi.muted)),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Column(children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('正在连接引擎…', style: TextStyle(fontSize: 12)),
                  ]),
                )
              else if (!_loggedIn)
                TideCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  onTap: () => _open(null),
                  child: Row(
                    children: [
                      _TideAvatar(size: 40, text: ch.initial),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(ch.name,
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: xi.text)),
                            const SizedBox(height: 2),
                            Text(XiApi.I.lastError ?? (XiApi.isLocalEngine ? '本机引擎正在准备，点开看看' : '点开，输入暗号连接'),
                                style: TextStyle(fontSize: 11, color: xi.muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: Text('还没有聊天，点右上角 ＋ 新建',
                        style: TextStyle(color: xi.muted)),
                  ),
                )
              else
                for (final item in visible)
                  _chatRow(context, item),
            ],
          ),
        ),
      ),
    ));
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
    CharacterStore.I.addListener(_onCharacterChanged);
    _load();
  }

  void _onCharacterChanged() {
    if (mounted) _load();
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    super.dispose();
  }

  Future<Map<String, dynamic>> _fetchMoments() => XiApi.I.moments(
      characterId: CharacterStore.I.profile.id,
      includeLegacy: CharacterStore.I.isFirstCharacter);

  List<Map<String, dynamic>> _filterMoments(List<Map<String, dynamic>> items) {
    final cid = CharacterStore.I.profile.id;
    return items.where((m) {
      final owner = (m['characterId'] ?? '').toString();
      return owner == cid || (owner.isEmpty && CharacterStore.I.isFirstCharacter);
    }).toList();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await _fetchMoments();
      if (!mounted) return;
      setState(() {
        _items = _filterMoments((j['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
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
        final j = await _fetchMoments();
        if (!mounted) return;
        setState(() {
          _items = _filterMoments((j['items'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList());
          _busy = j['busy'] == true;
        });
        if (_busy) _watch();
      } catch (_) {}
    });
  }

  Future<void> _newMoment() async {
    try {
      await XiApi.I.momentNew(characterId: CharacterStore.I.profile.id, characterName: CharacterStore.I.profile.name);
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

  Future<void> _myMoment() async {
    final ctl = TextEditingController();
    final text = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('发一条朋友圈'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(hintText: '说点什么…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('发')),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    try {
      await XiApi.I.momentPost(text, characterId: CharacterStore.I.profile.id);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没发成：$e')));
      }
    }
  }

  Future<void> _like(Map<String, dynamic> m) async {
    try {
      await XiApi.I.momentLike((m['id'] ?? '').toString(), characterId: CharacterStore.I.profile.id);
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
    final text = await showGlassDialog<String>(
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
      await XiApi.I.momentComment((m['id'] ?? '').toString(), text, characterId: CharacterStore.I.profile.id, characterName: CharacterStore.I.profile.name);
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
    final ch = CharacterStore.I.profile;
    return GlassRoot(child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 8),
              child: Row(
                children: [
                  Text('动态',
                      style: TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w700, color: xi.text)),
                  const Spacer(),
                  _RoundIconButton(icon: Icons.add, tip: '发表新动态', onTap: _myMoment),
                  const SizedBox(width: 8),
                  _RoundIconButton(
                      icon: Icons.edit_outlined, tip: '写动态', onTap: _busy ? null : _newMoment),
                  const SizedBox(width: 8),
                  _RoundIconButton(icon: Icons.refresh_rounded, tip: '刷新', onTap: _load),
                ],
              ),
            ),
            Expanded(
              child: _loading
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
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          cacheExtent: 600,
                          itemCount: _items.length + 1,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return Column(children: [
                                if (_busy)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8, left: 4),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text('${ch.name}正在写一条新动态…',
                                          style: TextStyle(fontSize: 12, color: xi.muted)),
                                    ),
                                  ),
                                if (_items.isEmpty && !_busy)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 60),
                                    child: Center(
                                        child: Text('${ch.name}还没有发过动态',
                                            style: TextStyle(color: xi.muted))),
                                  ),
                              ]);
                            }
                            final m = _items[index - 1];
                            return TideCard(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 26,
                                          height: 26,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: (m['by'] ?? '') == 'me' ? xi.accent : null,
                                            gradient: (m['by'] ?? '') == 'me'
                                                ? null
                                                : const LinearGradient(colors: [
                                                    Color(0xFF1B7D8F),
                                                    Color(0xFF2E9FB5)
                                                  ]),
                                          ),
                                          child: Text((m['by'] ?? '') == 'me' ? '我' : ch.initial,
                                              style: const TextStyle(fontSize: 11, color: Colors.white)),
                                        ),
                                        const SizedBox(width: 8),
                                        Text((m['by'] ?? '') == 'me' ? '我' : ch.name,
                                            style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14,
                                                color: xi.text)),
                                        const Spacer(),
                                        Text(_ago(m['time']),
                                            style: TextStyle(
                                                fontSize: 11, color: xi.muted)),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Text((m['text'] ?? '').toString(),
                                        style: TextStyle(
                                            fontSize: 15, height: 1.5, color: xi.text)),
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
                                          icon: const Icon(Icons.chat_bubble_outline,
                                              size: 16),
                                          label: const Text('评论'),
                                        ),
                                      ],
                                    ),
                                    for (final c in ((m['comments'] as List?) ?? const [])
                                        .whereType<Map>())
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                            '${c['by'] == 'xi' ? ch.name : (c['by'] == 'me' ? '我' : '你')}：${(c['text'] ?? '').toString()}',
                                            style: TextStyle(
                                                fontSize: 13, height: 1.5, color: xi.text)),
                                      ),
                                  ],
                                ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    ));
  }
}

class _MeTab extends StatefulWidget {
  const _MeTab();

  @override
  State<_MeTab> createState() => _MeTabState();
}

class _MeTabState extends State<_MeTab> {
  Map<String, String>? _mood;
  String _modelLabel = '';
  int _memCount = 0;

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  void initState() {
    super.initState();
    _loadMood();
    _loadModel();
    _loadMemCount();
  }

  Future<void> _loadMemCount() async {
    try {
      await LocalMemoryStore.load();
      if (!mounted) return;
      setState(() => _memCount =
          LocalMemoryStore.forCharacter(CharacterStore.I.profile.id).length);
    } catch (_) {}
  }

  Future<void> _loadMood() async {
    try {
      await XiAutoLogin.ensure();
      final j = await XiApi.I.mood();
      if (!mounted) return;
      setState(() => _mood = {
            'mood': (j['mood'] ?? '').toString(),
            'energy': (j['energy'] ?? '').toString(),
            'doing': (j['doing'] ?? j['activity'] ?? '').toString(),
          });
    } catch (_) {}
  }

  Future<void> _loadModel() async {
    try {
      final j = await XiApi.I.currentModel();
      final sel = j['selected'];
      if (mounted && sel is Map) {
        final p = (sel['provider'] ?? '').toString();
        final m = (sel['model'] ?? '').toString();
        setState(() => _modelLabel =
            m.isEmpty ? p : (m.length > 18 ? '${m.substring(0, 18)}…' : m));
      }
    } catch (_) {}
  }

  String _themeLabel() {
    switch (ThemeController.I.mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '深色';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  Widget _divider(BuildContext context) => Divider(
      height: 1,
      color: context.xi.line,
      indent: 58,
      endIndent: 14);

  Widget _wave(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Container(
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
              ),
          ],
        ),
      );

  Widget _stat(BuildContext context, Color dot, String label, String value) {
    final xi = context.xi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, color: xi.muted)),
          ],
        ),
        const SizedBox(height: 6),
        Text(value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w700, color: xi.text)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final mood = _mood?['mood'] ?? '';
    final energy = _mood?['energy'] ?? '';
    final doing = _mood?['doing'] ?? '';
    return GlassRoot(child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: Listenable.merge([CharacterStore.I, AppPrefs.I, ThemeController.I]),
          builder: (context, _) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Row(
                children: [
                  Text('我的',
                      style: TextStyle(
                          fontSize: 26, fontWeight: FontWeight.w700, color: xi.text)),
                  const Spacer(),
                  IconButton(
                    tooltip: '设置',
                    onPressed: () => _open(const SettingsPage()),
                    icon: Icon(Icons.settings_outlined, color: xi.muted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              GestureDetector(
                onTap: () => _open(const SettingsPage()),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: const LinearGradient(
                        colors: [Color(0xFF1B7D8F), Color(0xFF2E9FB5)]),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          CharacterAvatar(character: ch, size: 60),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(ch.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white)),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(24),
                                      ),
                                      child: Text(ch.relation,
                                          style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF165868))),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                const Text('今天也在陪你',
                                    style: TextStyle(
                                        fontSize: 12, color: Color(0xFFD3F0F5))),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: Color(0xFFD3F0F5)),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _wave(context),
                      const SizedBox(height: 8),
                      Text(
                          [
                            if (mood.isNotEmpty) '心情 $mood',
                            if (energy.isNotEmpty) '精神 $energy',
                          ].join(' · '),
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFFD3F0F5))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TideCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('此刻', style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _stat(context, xi.primary, '心情', mood)),
                        Expanded(child: _stat(context, xi.accent, '精神', energy)),
                        Expanded(child: _stat(context, const Color(0xFFFFB020), '正在', doing)),
                      ],
                    ),
                  ],
                ),
              ),
              TideSectionTitle('常用', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.auto_awesome_outlined, size: 16)),
                      title: '外观',
                      trailingText: _themeLabel(),
                      onTap: () => _open(const AppearancePage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.graphic_eq_rounded, size: 16)),
                      title: '语音',
                      trailingText: AppPrefs.I.ttsLabel,
                      onTap: () => _open(const VoicePage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.diamond_outlined, size: 16)),
                      title: '模型',
                      trailingText: _modelLabel.isEmpty ? '管理' : _modelLabel,
                      onTap: () => _open(const ModelPage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.notifications_none_rounded, size: 16)),
                      title: '通知',
                      trailingText: '声音 · 震动',
                      onTap: () => _open(const NotificationPage()),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('角色的事', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.people_outline, size: 16)),
                      title: '全部角色',
                      trailingText: '${CharacterStore.I.characters.length} 个',
                      onTap: () => _open(const CharactersPage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.face_outlined, size: 16)),
                      title: '人设',
                      trailingText: ch.relation,
                      onTap: () => _open(const PersonaPage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.psychology_outlined, size: 16)),
                      title: '记忆',
                      trailingText: _memCount > 0 ? '$_memCount 条' : '',
                      onTap: () => _open(const MemoryPage()),
                    ),
                    _divider(context),
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.history_rounded, size: 16)),
                      title: '我们的日子',
                      trailingText: '$_memCount 条回忆',
                      onTap: () => _open(const OurDaysPage()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}
