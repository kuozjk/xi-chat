import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../audio/xi_audio.dart';
import '../picker/xi_picker.dart';
import '../widgets/media_attachments.dart';
import '../chat/file_kind.dart';
import '../character/character_switch.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/tide_x_badge.dart';
import '../theme/theme_controller.dart';
import '../character/character.dart';
import 'characters_page.dart';
import '../memory/local_memory.dart';
import '../memory/memory_merge.dart';
import '../moments/moment_text.dart';
import 'our_days_page.dart';
import 'chat_page.dart';
import 'settings_page.dart';
import 'persona_page.dart';
import 'memory_page.dart';
import 'voice_page.dart';
import '../widgets/glass.dart';
import '../design/xicore_design.dart';
import '../app_version.dart';
import '../widgets/foreground_poll.dart';
import '../widgets/key_banner.dart';
import '../chat/chat_delete.dart';
import '../chat/chat_extras.dart';
import '../chat/session_cache.dart';
import '../chat/message_split.dart';
import '../moments/moments_cache.dart';
import '../our_days/our_days_cache.dart';

/// 消息搜索的真实范围：本机列表里每个会话的标题 + 最近一条消息
/// （preview / lastText）。不搜全部历史消息，界面上会把范围写明，
/// 不假装是全量搜索。
bool chatSearchMatches(Map<String, dynamic> item, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  for (final k in const ['title', 'preview', 'lastText']) {
    if (stripHiddenTimeMarkers((item[k] ?? '').toString())
        .toLowerCase()
        .contains(q)) {
      return true;
    }
  }
  return false;
}

class HomePage extends StatefulWidget {
  /// 首次引导「开始聊」直达当前角色聊天，返回仍回消息页。
  final bool openChatOnStart;
  const HomePage({super.key, this.openChatOnStart = false});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _index = 0;
  StreamSubscription<Map<String, dynamic>>? _evSub;
  Timer? _evRetry;
  Timer? _bannerTimer;
  ForegroundPoller? _senseTimer;
  String _bannerText = '';
  bool _resumed = true;

  /// 陪看摘要自动刷新：开了日常感知时，应用开着每 5 分钟把新摘要
  /// 推给引擎（applyToEngine 只在摘要过期时真推）；没开感知什么都不做。
  void _refreshSense() {
    if (!AppPrefs.I.usageStats && !AppPrefs.I.notifyDigest) return;
    XiAutoLogin.ensure().then((_) => CharacterStore.I.applyToEngine());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 新消息提醒开着才要通知权限；欢迎页/通知页关了就不弹权限框
    if (AppPrefs.I.notifyNew) XiNotify.request();
    // 未读按聊天落盘，启动先读回来，行红点和底栏总数都靠它。
    XiNotify.loadUnread();
    _listenEvents();
    AppPrefs.I.addListener(_onPrefs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final asset = CharacterStore.I.profile.avatarAsset;
      if (mounted && asset.isNotEmpty && !asset.endsWith('.b64')) {
        precacheImage(AssetImage(asset), context);
      }
    });
    _checkOpenChat();
    if (widget.openChatOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const ChatPage()));
        }
      });
    }
    // 前台每 5 分钟刷；切后台暂停，回前台立刻刷（见生命周期回调）。
    _senseTimer = ForegroundPoller(
        interval: const Duration(minutes: 5), onTick: _refreshSense)
      ..start();
  }

  Future<void> _checkOpenChat() async {
    try {
      final open = await const MethodChannel('xi/audio')
          .invokeMethod<bool>('consumeOpenChat');
      if (open == true && mounted) {
        Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const ChatPage()));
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
    _senseTimer?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed) {
      _listenEvents();
      _checkOpenChat();
      _refreshSense(); // 回到前台先把陪看摘要刷成新的
    }
  }

  Future<void> _listenEvents() async {
    try {
      await XiAutoLogin.ensure();
      if (!mounted) return;
      if (!XiApi.I.loggedIn || EngineStatus.I.isOffline) {
        _scheduleEvRetry();
        if (!XiApi.I.loggedIn) return;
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

  DateTime? _lastEnsureAt;

  void _onGlobalEvent(Map<String, dynamic> ev) {
    if (ev['type'] == 'offline') {
      // 事件流断了/会话失效：统一走自动登录恢复，状态只认 EngineStatus。
      // 事件流自己会重连，重连时读的是新 cookie。
      final now = DateTime.now();
      if (_lastEnsureAt == null ||
          now.difference(_lastEnsureAt!) > const Duration(seconds: 5)) {
        _lastEnsureAt = now;
        XiAutoLogin.ensure();
      }
      return;
    }
    if (ev['type'] != 'message' || ev['replay'] == true) return;
    final m = ev['message'];
    if (m is! Map) return;
    if ((m['role'] ?? '') != 'assistant') return;
    if (m['live'] == true) return;
    final text = stripHiddenTimeMarkers((m['text'] ?? '').toString()).trim();
    if (text.isEmpty) return;
    // 未读记到它所属的聊天头上；正打开看的就是这个聊天时 markUnread
    // 自己会跳过。通知开关/勿扰只管弹不弹提醒，不影响未读数。
    final chatId =
        unreadChatIdForEvent(ev, CharacterStore.I.profile.activeSessionId);
    // 已删聊天迟到的消息：不计未读、不弹提醒，删掉的不能冒回来。
    if (SessionCache.isDeleted(chatId)) return;
    // 同一条只提醒一次：聊天页还有一条 SSE 连接会收到同一事件，
    // 重连还会重放；未读/系统通知/横幅各自认领同一消息键去重。
    final dedupKey = notifyDedupKeyForMessage(m, chatId, text);
    XiNotify.markUnread(chatId, messageId: dedupKey);
    // 正在看这个聊天（或聊天页刚打开、会话还没解析出来）就不弹提醒，
    // 但要把这条认领成已看，离开后重放不能再补弹一条。
    if (XiNotify.chatOpen &&
        (XiNotify.openChatId.isEmpty || XiNotify.openChatId == chatId)) {
      XiNotify.markSeen(dedupKey);
      return;
    }
    final preview = text.length > 80 ? '${text.substring(0, 80)}…' : text;
    XiNotify.show(CharacterStore.I.profile.name, preview, dedupKey: dedupKey);
    if (AppPrefs.I.notifyNew && !AppPrefs.I.inDnd) {
      // 横幅也只出一次：同一条被重放时不再顶出来。
      XiNotify.claimNotification('banner:$dedupKey').then((first) {
        if (!first || !mounted) return;
        setState(() => _bannerText = preview);
        _bannerTimer?.cancel();
        _bannerTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _bannerText = '');
        });
      });
    }
  }

  void _openChatFromBanner() {
    _bannerTimer?.cancel();
    setState(() => _bannerText = '');
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ChatPage()));
  }

  @override
  Widget build(BuildContext context) {
    final idx = _index.clamp(0, 2);
    return GlassRoot(
        child: Scaffold(
      body: Stack(
        children: [
          IndexedStack(
            index: idx,
            children: [
              _ChatsTab(visible: idx == 0),
              _DiscoverTab(visible: idx == 1),
              _MeTab(visible: idx == 2)
            ],
          ),
          if (_bannerText.isNotEmpty)
            HomeMessageBanner(
              text: '${CharacterStore.I.profile.name}：$_bannerText',
              onTap: _openChatFromBanner,
              onClose: () {
                _bannerTimer?.cancel();
                setState(() => _bannerText = '');
              },
            ),
        ],
      ),
      // 底栏胶囊（成品图）：选中内胶囊 + 消息未读红点（真实总数）。
      // 简单/盲人模式组件自动加大。
      bottomNavigationBar: ValueListenableBuilder<int>(
        valueListenable: XiNotify.unread,
        builder: (_, n, __) => XiBottomNav(
          index: idx,
          badges: [n, 0, 0],
          onChanged: (i) => setState(() => _index = i),
        ),
      ),
    ));
  }
}

/// 首页顶部新消息横幅。位置在页签标题行（SafeArea + 6 边距 +
/// 36 高标题）下方，不再压着「XiCore」标题；底色用实色
/// xiOverlaySurface，不用只有 12% 白的 xi.surface——以前半透明
/// 压在标题上，两边字叠一起看不清。
class HomeMessageBanner extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  final VoidCallback? onClose;
  const HomeMessageBanner(
      {super.key, required this.text, required this.onTap, this.onClose});

  /// 距状态栏下沿的偏移：标题行占 6+36，再留 14 间距。
  static const topOffset = 56.0;

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Positioned(
      top: MediaQuery.of(context).padding.top + topOffset,
      left: 12,
      right: 12,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: xiOverlaySurface(dark),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
                color: XiBrand.cyan.withValues(alpha: dark ? 0.55 : 0.7),
                width: 1.2),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 6))
            ],
          ),
          child: Row(
            children: [
              Icon(Icons.chat_bubble_rounded, size: 16, color: xi.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: xi.text)),
              ),
              if (onClose != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(Icons.close_rounded, size: 16, color: xi.muted),
                  ),
                )
              else
                Icon(Icons.chevron_right, size: 16, color: xi.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 未读红点（带数字）：聊天行显示该聊天的未读，底栏显示总未读。
/// 0 条不占地方。
class UnreadBadge extends StatelessWidget {
  final int count;
  const UnreadBadge({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Semantics(
      label: '$count 条未读',
      child: Container(
        constraints: const BoxConstraints(minWidth: 16),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(
          color: context.xi.danger,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(count > 99 ? '99+' : '$count',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 10,
                height: 1.1,
                color: Colors.white,
                fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// 圆形玻璃图标钮（成品图顶栏）：统一走共用 XiIconButton，
/// 禁用（离线/忙）置灰一眼看出点不了；简单/盲人自动放大。
class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String tip;
  const _RoundIconButton({required this.icon, this.onTap, this.tip = ''});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: Tooltip(
        message: tip,
        child:
            XiIconButton(icon, onTap: onTap, label: tip.isEmpty ? null : tip),
      ),
    );
  }
}

class _ChatsTab extends StatefulWidget {
  const _ChatsTab({this.visible = true});

  /// 是否是当前 tab：切回来立刻补拉，不看旧预览/旧未读。
  final bool visible;

  @override
  State<_ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<_ChatsTab> {
  List<Map<String, dynamic>> _items = const [];
  String _bound = '';
  bool _loading = true;
  // 连接状态只认 EngineStatus 这一份，不再自己判 cookie/请求成败。
  bool get _loggedIn => EngineStatus.I.isConnected;
  bool _stale = true; // 显示的是本机缓存会话，还没拉到引擎最新
  bool _fetching = false;
  bool _loadPending = false; // 加载中切角色/刷新：排队补拉，不吞掉
  Future<void>? _loadFuture;
  int _loadGen = 0; // 加载代次：旧角色/旧请求结果不许写进新角色
  String _loadedCharacterId = '';
  String _loadedKey = '';
  final _staleRetry = StaleRetry();
  bool _searching = false;
  String _query = '';
  final _searchCtl = TextEditingController();
  Timer? _retry;
  // 自动登录等待的超时定时器：Future.timeout 的定时器取消不掉，
  // 页面卸载后还挂着（测试 Pending timers、真机白等）。自己管，
  // dispose 时取消并放行等待，_loadInner 随即因代次不符退出。
  Timer? _ensureTimer;
  Completer<void>? _ensureWait;

  Future<void> _ensureWithTimeout() async {
    final done = Completer<void>();
    _ensureWait = done;
    _ensureTimer = Timer(const Duration(seconds: 2), () {
      if (!done.isCompleted) done.complete();
    });
    XiAutoLogin.ensure().then((_) {
      if (!done.isCompleted) done.complete();
    }, onError: (_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      await done.future;
    } finally {
      _ensureTimer?.cancel();
      _ensureTimer = null;
      if (identical(_ensureWait, done)) _ensureWait = null;
    }
  }

  void _closeSearch() {
    _searchCtl.clear();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  bool _isCurrent(int gen, String cid) =>
      mounted && gen == _loadGen && cid == CharacterStore.I.profile.id;

  /// 当前角色 + 它的会话归属/最近会话：任一变了列表都得重拉；
  /// 改名等不变的通知不重拉，免得加载途中认领旧会话自触发死循环。
  String get _characterKey {
    final p = CharacterStore.I.profile;
    return '${p.id}|${p.sessionIds.join(',')}|${p.activeSessionId}';
  }

  @override
  void initState() {
    super.initState();
    _loadedCharacterId = CharacterStore.I.profile.id;
    _loadedKey = _characterKey;
    CharacterStore.I.addListener(_onCharacterChanged);
    EngineStatus.I.addListener(_onEngineStatus);
    SessionCache.deletedIds.addListener(_onDeletedChanged);
    _load();
  }

  void _onCharacterChanged() {
    if (!mounted) return;
    if (_characterKey == _loadedKey) {
      setState(() {}); // 改名等不换角色不换归属：只刷界面，不清列表不重拉
      return;
    }
    final switched = CharacterStore.I.profile.id != _loadedCharacterId;
    _loadedCharacterId = CharacterStore.I.profile.id;
    _loadedKey = _characterKey;
    if (switched) {
      // 作废在途加载；先清上一角色的会话和绑定，不串到新角色头上。
      _loadGen++;
      _retry?.cancel();
      setState(() {
        _items = const [];
        _bound = '';
        _loading = true;
        _stale = true;
      });
    }
    // 在途时 _load 只排队，旧请求一结束立刻补拉，不等手动刷新。
    _load();
  }

  /// 聊天被删（本页/聊天内/补删都算）：列表立刻拿掉，绑定指向已删的
  /// 一并清掉，不等下一次刷新。
  void _onDeletedChanged() {
    if (!mounted) return;
    final deleted = SessionCache.deletedIds.value;
    setState(() {
      _items = _items
          .where((e) => !deleted.contains((e['sessionId'] ?? '').toString()))
          .toList();
      if (deleted.contains(_bound)) {
        _bound = CharacterStore.I.profile.activeSessionId;
      }
    });
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    // 引擎刚连上而本页还是本机缓存：自动拉最新，不用等手动重试。
    if (EngineStatus.I.isConnected && _stale && !_fetching) _load();
  }

  @override
  void didUpdateWidget(_ChatsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从别的 tab 切回来：预览/未读/排序可能已变，立刻补拉。
    if (!oldWidget.visible && widget.visible && !_fetching) _load();
  }

  @override
  void dispose() {
    _loadGen++;
    CharacterStore.I.removeListener(_onCharacterChanged);
    EngineStatus.I.removeListener(_onEngineStatus);
    SessionCache.deletedIds.removeListener(_onDeletedChanged);
    _retry?.cancel();
    _ensureTimer?.cancel();
    if (_ensureWait != null && !_ensureWait!.isCompleted) {
      _ensureWait!.complete();
    }
    _searchCtl.dispose();
    super.dispose();
  }

  void _scheduleRetry() {
    if (!XiApi.isLocalEngine) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 4), () {
      if (mounted && !EngineStatus.I.isConnected) _load();
    });
  }

  Future<void> _load() {
    if (_fetching) {
      // 以前直接 return：加载中切角色被吞，旧结果写完/失败后新角色
      // 没人拉、列表串人或一直转。现在排队，await 的人等补拉完。
      _loadPending = true;
      return _loadFuture ?? Future<void>.value();
    }
    _fetching = true;
    final future = Zone.root.run(_loadLoop);
    _loadFuture = future;
    return future;
  }

  Future<void> _loadLoop() async {
    try {
      var lastCid = '';
      do {
        _loadPending = false;
        lastCid = CharacterStore.I.profile.id;
        _loadedCharacterId = lastCid;
        _loadedKey = _characterKey;
        await _loadInner(++_loadGen, lastCid);
        // 引擎在加载途中连上、这次又失败标了 stale：边沿通知已被
        // _fetching 挡掉，每连接代次有界自动重试一次，不等手动点。
        if (!_loadPending &&
            mounted &&
            lastCid == CharacterStore.I.profile.id &&
            _stale &&
            _staleRetry.claim()) {
          _loadPending = true;
        }
      } while (
          mounted && (_loadPending || lastCid != CharacterStore.I.profile.id));
    } finally {
      _fetching = false;
      _loadPending = false;
      _loadFuture = null;
    }
  }

  Future<void> _loadInner(int gen, String cid) async {
    // 离线先显示本机缓存会话（按角色隔离），不转圈不清空
    final cached = await SessionCache.load(cid);
    if (_isCurrent(gen, cid) && cached.isNotEmpty && _items.isEmpty) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    }
    try {
      await _ensureWithTimeout();
    } catch (_) {}
    if (!_isCurrent(gen, cid)) return;
    try {
      // 离线删掉的聊天连上先补删引擎那份，再拉列表，不复活。
      await ChatDelete.flushPending();
      if (!_isCurrent(gen, cid)) return;
      final j = await XiApi.I.sessionsRaw(characterId: cid);
      if (!_isCurrent(gen, cid)) return;
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => !SessionCache.isDeleted(e['sessionId'].toString()))
          .toList();
      // 会话隔离：旧会话首次归给当前角色，之后只显示当前角色的会话。
      // 认领前已验代次：旧角色的会话不许认领到新角色头上。
      await CharacterStore.I.claimLegacySessions(
          items.map((e) => e['sessionId'].toString()).toList());
      if (!_isCurrent(gen, cid)) return;
      final mine = items
          .where((e) => CharacterStore.I.ownsSession(e['sessionId'].toString()))
          .toList();
      await SessionCache.save(cid, mine);
      if (!_isCurrent(gen, cid)) return;
      final bound = (j['bound'] ?? '').toString();
      setState(() {
        _stale = false;
        _loading = false;
        _items = mine;
        _bound = SessionCache.isDeleted(bound)
            ? CharacterStore.I.profile.activeSessionId
            : bound;
      });
    } catch (_) {
      // 旧角色的失败不许清新角色的 loading/stale，补拉会定性。
      if (_isCurrent(gen, cid)) {
        setState(() {
          _loading = false;
          _stale = true; // 下面是本机缓存会话，不冒充引擎最新
        });
        _scheduleRetry();
      }
    }
  }

  Future<void> _open(String? sessionId) async {
    if (sessionId != null && SessionCache.isDeleted(sessionId)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这个聊天已删除')));
      _load();
      return;
    }
    if (sessionId != null) {
      await CharacterStore.I.registerSession(sessionId);
      try {
        await XiApi.I
            .setSession(sessionId, characterId: CharacterStore.I.profile.id);
      } catch (_) {}
    }
    if (!mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ChatPage()));
    _load();
  }

  Future<void> _new() async {
    if (!XiApi.I.loggedIn) {
      _open(null);
      return;
    }
    try {
      final id =
          await XiApi.I.newSession(characterId: CharacterStore.I.profile.id);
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
      builder: (ctx) => XiDialog(
        icon: Icons.edit_outlined,
        title: const Text('改个名字'),
        content: TextField(controller: ctl, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('好'),
          ),
        ],
      ),
    );
    if (next == null || next.isEmpty || next == title) return;
    if (SessionCache.isDeleted(sessionId)) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('这个聊天已删除，改不了名')));
      }
      _load();
      return;
    }
    try {
      await XiApi.I.renameSession(sessionId, next);
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('改名没成：${e is XiApiException ? e.message : '引擎没回话'}')));
      }
    }
  }

  /// 聊天行菜单（长按或点 …）：常用在前（置顶/改名字），
  /// 删除最后红色隔离——规矩由 showXiMenuSheet 保证。
  Future<void> _chatMenu(Map<String, dynamic> item) async {
    final sid = item['sessionId'].toString();
    final title = (item['title'] ?? '').toString();
    final pinned = PinnedChats.isPinned(sid);
    await showXiMenuSheet(context,
        title: title.trim().isEmpty ? '新聊天' : title,
        actions: [
          XiMenuAction(
            icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            label: pinned ? '取消置顶' : '置顶聊天',
            subtitle: '置顶的排在列表最前（只在本机）',
            onTap: () {
              final ok = PinnedChats.toggle(sid);
              if (mounted) {
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(ok
                        ? (PinnedChats.isPinned(sid) ? '置顶了' : '已取消置顶')
                        : '没存上，再试一次')));
              }
            },
          ),
          XiMenuAction(
            icon: Icons.edit_outlined,
            label: '改名字',
            onTap: () => _rename(sid, title),
          ),
          XiMenuAction(
            icon: Icons.delete_outline_rounded,
            label: '删除聊天',
            subtitle: '只删这个聊天的记录，角色和记忆不删',
            danger: true,
            onTap: () => _deleteChat(item),
          ),
        ]);
  }

  Future<void> _deleteChat(Map<String, dynamic> item) async {
    final sid = item['sessionId'].toString();
    if (!await ChatDelete.confirm(context,
        title: (item['title'] ?? '').toString())) {
      return;
    }
    if (!mounted) return;
    final result = await ChatDelete.delete(
      characterId: CharacterStore.I.profile.id,
      sessionId: sid,
      orderedSessionIds: _items.map((e) => e['sessionId'].toString()).toList(),
    );
    if (!mounted) return;
    if (result.localOk) {
      setState(() {
        _items = _items.where((e) => e['sessionId'].toString() != sid).toList();
        if (_bound == sid) {
          _bound = result.fallbackSessionId.isNotEmpty
              ? result.fallbackSessionId
              : CharacterStore.I.profile.activeSessionId;
        }
      });
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.message)));
    if (result.localOk) _load();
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
    final preview = stripHiddenTimeMarkers(
            (item['preview'] ?? item['lastText'] ?? '').toString())
        .trim();
    final big = AppPrefs.I.simpleMode || AppPrefs.I.blindMode;
    // 列表行无实时模糊（流畅铁律）：轻玻璃分组卡，行内只排版。
    return Padding(
      key: ValueKey('chat-$sid'),
      padding: const EdgeInsets.only(bottom: 10),
      child: XiGroupCard(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: big ? 16 : 14),
        onTap: () => _open(sid),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () => _chatMenu(item),
          child: Semantics(
            button: true,
            label: '和$title聊天${preview.isEmpty ? '' : '，最近说：$preview'}',
            child: Row(
              children: [
                // 头像右上角是这个聊天自己的未读数，点进看完就清零。
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    CharacterAvatar(character: ch, size: big ? 58 : 52),
                    Positioned(
                      right: -4,
                      top: -4,
                      child: ValueListenableBuilder<Map<String, int>>(
                        valueListenable: XiNotify.unreadByChat,
                        builder: (_, map, __) =>
                            UnreadBadge(count: map[sid] ?? 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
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
                                    fontSize: big ? 18 : 16.5,
                                    fontWeight: FontWeight.w600,
                                    color: xi.text)),
                          ),
                          if (PinnedChats.isPinned(sid)) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.push_pin_rounded,
                                size: 13, color: xi.primary),
                          ],
                          const SizedBox(width: 8),
                          Text(_time(item['updatedAt']),
                              style: TextStyle(fontSize: 12, color: xi.muted)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        preview.isEmpty
                            ? (sid == _bound ? '正在聊这个' : '点开聊聊')
                            : preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: big ? 14.5 : 13, color: xi.muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '聊天菜单：置顶、改名字、删除聊天',
                  onPressed: () => _chatMenu(item),
                  icon: Icon(Icons.more_horiz, size: 20, color: xi.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final q = _query.trim();
    final visible = PinnedChats.sortPinnedFirst(
        _items.where((it) => chatSearchMatches(it, q)).toList(),
        PinnedChats.all());
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          // builder 懒构建：以前 ListView(children) 每次重建都把全部
          // 聊天行 widget 先造一遍，聊天多了搜索打字/未读刷新都卡。
          // 第 0 项是头部（含空态），后面每行一个聊天、带 key 复用。
          child: ListView.builder(
            cacheExtent: 320,
            // 聊天少时列表不满屏也要能下拉刷新（三页统一）
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
            itemCount: 1 + visible.length + (visible.isEmpty ? 0 : 1),
            itemBuilder: (context, i) {
              if (i > 0 && i <= visible.length) {
                return _chatRow(context, visible[i - 1]);
              }
              if (i > visible.length) {
                // 列表尾提示（成品图）：新建入口在哪写明
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                  child: Center(
                    child: Text(
                        AppPrefs.I.simpleMode
                            ? '点右上角「新聊天」，可以新建聊天'
                            : '点右上角 + 可以新建聊天',
                        style: TextStyle(fontSize: 13, color: xi.muted)),
                  ),
                );
              }
              final simple = AppPrefs.I.simpleMode;
              final blind = AppPrefs.I.blindMode;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const TideXBadge(size: 44),
                      const SizedBox(width: 12),
                      Text('XiCore',
                          style: TextStyle(
                              fontSize: blind ? 32 : 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.5,
                              color: xi.text)),
                      const Spacer(),
                      // 简单模式：大按钮写明「新聊天」，不用猜 + 是什么
                      if (simple)
                        XiPrimaryButton(
                            label: '新聊天', icon: Icons.add, onTap: _new)
                      else
                        _RoundIconButton(
                            icon: Icons.add, tip: '新建聊天', onTap: _new),
                    ],
                  ),
                  // 盲人模式：页头一条真实状态（共几个对话），读屏可读，
                  // 不假装「正在朗读」——朗读由读屏/自带朗读负责。
                  if (blind) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      label: '消息页，共 ${_items.length} 个对话',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: XiGlass.selectedFill,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                              color: XiGlass.selectedBorder, width: 1.2),
                        ),
                        child: Row(children: [
                          Icon(Icons.volume_up_outlined,
                              size: 22, color: XiGlass.selectedText),
                          const SizedBox(width: 10),
                          Expanded(
                              child: Text('消息页，共 ${_items.length} 个对话',
                                  style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                      color: xi.text))),
                        ]),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (_searching) ...[
                    Row(
                      children: [
                        Expanded(
                          child: XiSearchField(
                            controller: _searchCtl,
                            autofocus: true,
                            hint: '搜聊天名字或最近说的话…',
                            onChanged: (v) => setState(() => _query = v),
                            onClear: _query.isEmpty
                                ? null
                                : () {
                                    _searchCtl.clear();
                                    setState(() => _query = '');
                                  },
                          ),
                        ),
                        TextButton(
                            onPressed: _closeSearch,
                            child: Text('取消',
                                style: TextStyle(
                                    fontSize: 15, color: xi.primary))),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, top: 8),
                      // 搜索范围写明：只搜标题和最近一条，不假装全量
                      child: Text('能搜聊天名字和最近说的一句话',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                    ),
                    const SizedBox(height: 12),
                    // 搜索态顶部新建入口（成品图）：搜不到也能直接开新聊
                    XiGroupCard(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      onTap: _new,
                      child: Row(children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  XiBrand.primaryGradA,
                                  XiBrand.primaryGradB
                                ]),
                          ),
                          child: const Icon(Icons.add,
                              size: 24, color: XiBrand.onPrimary),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('新建聊天',
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: xi.text)),
                              const SizedBox(height: 2),
                              Text('选一个角色，开始一段新对话',
                                  style: TextStyle(
                                      fontSize: 12.5, color: xi.muted)),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right, size: 18, color: xi.muted),
                      ]),
                    ),
                    XiSectionTitle(
                        q.isEmpty ? '全部聊天' : '搜索结果 ${visible.length} 条',
                        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8)),
                  ] else ...[
                    Semantics(
                      button: true,
                      label: '搜索，输入聊天名字或最近说的话',
                      child: GestureDetector(
                        onTap: () => setState(() => _searching = true),
                        child: Container(
                          constraints: BoxConstraints(
                              minHeight: (simple || blind) ? 56 : 48),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            gradient: xiGlassGradient(
                                dark: Theme.of(context).brightness ==
                                    Brightness.dark,
                                tier: XiGlassTier.capsule),
                            borderRadius: BorderRadius.circular(999),
                            border: xiGlassBorder(
                                dark: Theme.of(context).brightness ==
                                    Brightness.dark,
                                tier: XiGlassTier.capsule),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.search, size: 20, color: xi.muted),
                              const SizedBox(width: 10),
                              Flexible(
                                  child: Text('搜聊天名字或最近说的话…',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: blind ? 17 : 14.5,
                                          color: xi.muted))),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    // 当前角色主角大卡（成品图 A2）：固定在列表头，
                    // 随列表滚所以不用真模糊。
                    XiHeroCard(
                      padding: const EdgeInsets.all(18),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const CharactersPage()),
                      ),
                      child: LayoutBuilder(builder: (context, constraints) {
                        // 窄屏/大字号：切换钮整宽放下面，标题与
                        // 已连接胶囊不被挤截断
                        final stackSwitch =
                            simple || constraints.maxWidth < 380;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    CharacterAvatar(character: ch, size: 72),
                                    Positioned(
                                      right: 1,
                                      bottom: 1,
                                      child: Container(
                                        width: 14,
                                        height: 14,
                                        decoration: BoxDecoration(
                                          color: (_loggedIn && !_loading)
                                              ? XiBrand.mint
                                              : XiBrand.mist3,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: XiBrand.deepSea,
                                              width: 2.5),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // 大字号下标题换行显示全，不省略
                                      Text('当前角色 · ${ch.name}',
                                          style: TextStyle(
                                              fontSize: blind ? 24 : 21,
                                              fontWeight: FontWeight.w700,
                                              color: xi.text)),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          XiStatusPill(
                                            EngineStatus.I.isChecking
                                                ? '确认中 · 本机数据'
                                                : EngineStatus.I.label(),
                                            tone: _loggedIn
                                                ? XiTone.ok
                                                : XiTone.warn,
                                          ),
                                          if (ch.relation.isNotEmpty)
                                            Text(ch.relation,
                                                style: TextStyle(
                                                    fontSize: 12.5,
                                                    color: xi.muted)),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                if (!stackSwitch) ...[
                                  const SizedBox(width: 10),
                                  XiSecondaryButton(
                                    label: '切换角色',
                                    onTap: () => Navigator.of(context).push(
                                      MaterialPageRoute(
                                          builder: (_) =>
                                              const CharactersPage()),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            // 简单模式/窄屏：切换角色整宽大按钮（成品图）
                            if (stackSwitch) ...[
                              const SizedBox(height: 14),
                              XiSecondaryButton(
                                label: '切换角色',
                                expand: true,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) => const CharactersPage()),
                                ),
                              ),
                            ],
                          ],
                        );
                      }),
                    ),
                    const XiSectionTitle('消息',
                        padding: EdgeInsets.fromLTRB(4, 18, 4, 8)),
                  ],
                  const KeyReminderBanner(),
                  if (!_loading &&
                      (EngineStatus.I.isOffline || (_stale && _loggedIn)))
                    TideCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Row(children: [
                        Icon(Icons.cloud_off_outlined,
                            size: 18, color: xi.muted),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(
                                EngineStatus.I.isOffline
                                    ? '引擎还没连上，先看本机聊天'
                                    : '已连接，但会话刚才没拉到，下面是本机聊天',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted))),
                        XiSecondaryButton(label: '重试', onTap: _load),
                      ]),
                    ),
                  if (q.isNotEmpty && visible.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        children: [
                          Text('没搜到「$q」', style: TextStyle(color: xi.muted)),
                          const SizedBox(height: 4),
                          Text('换个词试试，或者看看全部聊天',
                              style: TextStyle(fontSize: 11, color: xi.muted)),
                          TextButton(
                              onPressed: _closeSearch,
                              child: const Text('取消搜索，看全部')),
                        ],
                      ),
                    )
                  else if (_loading && _items.isEmpty)
                    TideCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      onTap: () => _open(null),
                      child: Row(
                        children: [
                          CharacterAvatar(character: ch, size: 40),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(ch.name,
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: xi.text)),
                                const SizedBox(height: 2),
                                Text('正在确认引擎连接，本机聊天先在这儿，点开看看',
                                    style: TextStyle(
                                        fontSize: 11, color: xi.muted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (EngineStatus.I.isOffline && visible.isEmpty)
                    TideCard(
                      margin: const EdgeInsets.only(bottom: 10),
                      onTap: () => _open(null),
                      child: Row(
                        children: [
                          CharacterAvatar(character: ch, size: 40),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(ch.name,
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: xi.text)),
                                const SizedBox(height: 2),
                                Text(
                                    XiApi.I.lastError ??
                                        (XiApi.isLocalEngine
                                            ? '本机引擎正在准备，点开看看'
                                            : '点开，输入暗号连接'),
                                    style: TextStyle(
                                        fontSize: 11, color: xi.muted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (visible.isEmpty)
                    XiHeroCard(
                      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                      child: Column(
                        children: [
                          CharacterAvatar(character: ch, size: 88),
                          const SizedBox(height: 16),
                          Text(ch.name,
                              style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  color: xi.text)),
                          const SizedBox(height: 6),
                          Text(
                              ch.template.desc.isEmpty
                                  ? '还没有聊天记录，发一句就开始'
                                  : ch.template.desc,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: xi.muted)),
                          const SizedBox(height: 18),
                          XiPrimaryButton(
                              label: '开始聊',
                              expand: true,
                              onTap: () => _open(null)),
                          const SizedBox(height: 8),
                          Text('可以先打个招呼，或者直接说今天想做什么',
                              style: TextStyle(fontSize: 11, color: xi.muted)),
                        ],
                      ),
                    )
                ],
              );
            },
          ),
        ),
      ),
    ));
  }
}

class _DiscoverTab extends StatefulWidget {
  const _DiscoverTab({this.visible = true});

  /// 是否是当前 tab：切回来立刻补拉，不看旧动态。
  final bool visible;

  @override
  State<_DiscoverTab> createState() => _DiscoverTabState();
}

class _DiscoverTabState extends State<_DiscoverTab> {
  bool _loading = true;
  bool _busy = false;
  // 连接状态只认 EngineStatus；_stale 表示下面是本机缓存动态。
  bool get _connected => EngineStatus.I.isConnected;
  bool _stale = true;
  bool _fetching = false;
  bool _loadPending = false; // 加载中切角色/刷新：排队补拉，不吞掉
  Future<void>? _loadFuture;
  int _loadGen = 0; // 加载代次：旧角色/旧请求结果不许写进新角色
  int _watchGen = 0; // watch 代次：切角色/已写完就作废旧链
  bool _watching = false;
  String _watchCharacterId = '';
  int _watchLoadGen = -1; // 起链时的加载代次：之后有新加载就换新链
  String _loadedKey = '';
  final _staleRetry = StaleRetry();
  String _err = '';
  String _momentError = '';
  List<Map<String, dynamic>> _items = const [];

  /// 当前角色 + 旧动态归属标记：任一变了，上一份动态都不能再冒充当前。
  String get _characterKey =>
      '${CharacterStore.I.profile.id}|${CharacterStore.I.isFirstCharacter}';

  bool _isCurrent(int gen, String cid) =>
      mounted && gen == _loadGen && cid == CharacterStore.I.profile.id;

  /// 删/改等操作回包时还在不在原角色：不在就不动界面、
  /// 更不许拿新角色的 _items 存进旧角色缓存。
  bool _onCharacter(String cid) =>
      mounted && cid == CharacterStore.I.profile.id;

  @override
  void initState() {
    super.initState();
    _loadedKey = _characterKey;
    CharacterStore.I.addListener(_onCharacterChanged);
    EngineStatus.I.addListener(_onEngineStatus);
    _load();
  }

  void _onCharacterChanged() {
    if (!mounted) return;
    if (_characterKey == _loadedKey) {
      setState(() {}); // 改名等不换角色：只刷标题，不清动态不重拉
      return;
    }
    _loadedKey = _characterKey;
    // 作废在途加载和 watch 链；新角色的忙碌态还没拉到，先不冒充旧角色在写。
    _loadGen++;
    _watchGen++;
    _watching = false;
    _watchCharacterId = '';
    setState(() {
      _items = const [];
      _loading = true;
      _busy = false;
      _stale = true;
      _err = '';
      _momentError = '';
    });
    // 在途时 _load 只排队，旧请求一结束立刻补拉新角色，不等手动刷新。
    _load();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_fetching) _load();
  }

  @override
  void didUpdateWidget(_DiscoverTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从别的 tab 切回来：新动态/点赞评论可能已变，立刻补拉。
    if (!oldWidget.visible && widget.visible && !_fetching) _load();
  }

  @override
  void dispose() {
    _loadGen++;
    _watchGen++;
    CharacterStore.I.removeListener(_onCharacterChanged);
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<Map<String, dynamic>> _fetchMoments(String cid, bool includeLegacy) =>
      XiApi.I.moments(characterId: cid, includeLegacy: includeLegacy);

  List<Map<String, dynamic>> _filterMoments(
      List<Map<String, dynamic>> items, String cid, bool includeLegacy) {
    return items.where((m) {
      final owner = (m['characterId'] ?? '').toString();
      return owner == cid || (owner.isEmpty && includeLegacy);
    }).toList();
  }

  Future<void> _load() {
    if (_fetching) {
      // 以前直接 return：加载中切角色被吞，旧结果因 cid 不符 return 后
      // 新角色没人拉、_loading 一直转。现在排队，await 的人等补拉完。
      _loadPending = true;
      return _loadFuture ?? Future<void>.value();
    }
    _fetching = true;
    final future = Zone.root.run(_loadLoop);
    _loadFuture = future;
    return future;
  }

  Future<void> _loadLoop() async {
    try {
      var lastCid = '';
      do {
        _loadPending = false;
        lastCid = CharacterStore.I.profile.id;
        await _loadInner(
            ++_loadGen, lastCid, CharacterStore.I.isFirstCharacter);
        // 引擎在加载途中连上、这次又失败标了 stale：边沿通知已被
        // _fetching 挡掉，每连接代次有界自动重试一次，不等手动点。
        if (!_loadPending &&
            mounted &&
            lastCid == CharacterStore.I.profile.id &&
            _stale &&
            _staleRetry.claim()) {
          _loadPending = true;
        }
      } while (
          mounted && (_loadPending || lastCid != CharacterStore.I.profile.id));
    } finally {
      _fetching = false;
      _loadPending = false;
      _loadFuture = null;
    }
  }

  Future<void> _loadInner(int gen, String cid, bool includeLegacy) async {
    // 离线先显示本机缓存动态（按角色隔离），不转圈不清空
    final cached =
        _filterMoments(await MomentsCache.load(cid), cid, includeLegacy);
    if (_isCurrent(gen, cid) && cached.isNotEmpty) {
      setState(() {
        _items = cached;
        _loading = false;
      });
    }
    try {
      await XiAutoLogin.ensure();
    } catch (_) {}
    if (!_isCurrent(gen, cid)) return;
    try {
      if (_connected) {
        await _flushPendingDeletes(cid);
        await _flushPendingOps(cid);
      }
      if (!_isCurrent(gen, cid)) return;
      final j = await _fetchMoments(cid, includeLegacy);
      if (!_isCurrent(gen, cid)) return;
      final items = await _withoutPending(
          cid,
          _filterMoments(
              (j['items'] as List? ?? const [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList(),
              cid,
              includeLegacy));
      if (!_isCurrent(gen, cid)) return;
      await MomentsCache.save(cid, items);
      if (!_isCurrent(gen, cid)) return;
      setState(() {
        _items = items;
        _busy = j['busy'] == true;
        _momentError = _busy ? '' : (j['lastError'] ?? '').toString();
        _loading = false;
        _stale = false;
        _err = '';
      });
      if (_busy) {
        _watch();
      } else {
        _stopWatch(); // 已写完：睡着的旧 watch 不许再回来覆盖
      }
    } catch (e) {
      // 旧角色的失败不许清新角色的 loading/stale/错误，补拉会定性。
      if (_isCurrent(gen, cid)) {
        setState(() {
          _loading = false;
          _stale = true; // 下面是本机缓存动态
          _err = _humanErr(e);
        });
      }
    }
  }

  void _stopWatch() {
    _watchGen++;
    _watching = false;
    _watchCharacterId = '';
  }

  /// 盯着「正在写」直到写完：同一角色只留一条链，重复调用不叠链；
  /// 切角色后旧链醒来/回包都因代次不符直接退出，不拉新角色不写界面。
  void _watch() {
    final cid = CharacterStore.I.profile.id;
    // 同角色同加载代次才算同一条链；手动刷新等新加载之后再调 _watch，
    // 说明旧链盯的是刷新前的状态，换新链、旧链回包作废，不叠链也不串写。
    if (_watching && _watchCharacterId == cid && _watchLoadGen == _loadGen) {
      return;
    }
    final gen = ++_watchGen;
    _watchLoadGen = _loadGen;
    final includeLegacy = CharacterStore.I.isFirstCharacter;
    _watching = true;
    _watchCharacterId = cid;
    _watchLoop(gen, cid, includeLegacy);
  }

  bool _watchCurrent(int gen, String cid) =>
      mounted && gen == _watchGen && cid == CharacterStore.I.profile.id;

  Future<void> _watchLoop(int gen, String cid, bool includeLegacy) async {
    try {
      while (_watchCurrent(gen, cid)) {
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!_watchCurrent(gen, cid)) return;
        final j = await _fetchMoments(cid, includeLegacy);
        if (!_watchCurrent(gen, cid)) return;
        final items = await _withoutPending(
            cid,
            _filterMoments(
                (j['items'] as List? ?? const [])
                    .whereType<Map>()
                    .map((e) => Map<String, dynamic>.from(e))
                    .toList(),
                cid,
                includeLegacy));
        if (!_watchCurrent(gen, cid)) return;
        await MomentsCache.save(cid, items);
        if (!_watchCurrent(gen, cid)) return;
        setState(() {
          _items = items;
          _busy = j['busy'] == true;
          _momentError = _busy ? '' : (j['lastError'] ?? '').toString();
          _loading = false;
          _stale = false;
          _err = '';
        });
        if (!_busy) return;
      }
    } catch (e) {
      // 刷新失败如实反馈并解开忙碌态，不假装还在写、也不静默卡死；
      // 旧链的失败不许动新角色的状态。
      if (_watchCurrent(gen, cid)) {
        setState(() {
          _busy = false;
          _loading = false;
          _stale = true;
          _err = '刷新动态失败：${_humanErr(e)}';
        });
      }
    } finally {
      // 只有本代链能清 watching，新链的标记不许被旧链摘掉。
      if (gen == _watchGen) {
        _watching = false;
        _watchCharacterId = '';
      }
    }
  }

  bool get _offline => EngineStatus.I.isOffline && !_loading;

  void _offlineHint() {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('引擎还没连上，动态暂时发不了，连上再试')));
  }

  /// 报错说人话：原始异常（英文/地址/状态码）不直接甩给用户。
  String _humanErr(Object e) {
    final raw = e.toString().replaceFirst('Exception: ', '').trim();
    final low = raw.toLowerCase();
    if (low.contains('socket') ||
        low.contains('timeout') ||
        low.contains('connection') ||
        low.contains('network') ||
        low.contains('failed host') ||
        low.contains('econnrefused')) {
      return '连不上引擎，稍后再试';
    }
    final han = RegExp(r'[\u4e00-\u9fff]').allMatches(raw).length;
    if (han >= 2 && raw.length <= 60) return raw;
    return '引擎那边没处理好，稍后再试';
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 离线删掉的动态连上后补删引擎那份；没删成的继续藏着不复活。
  Future<void> _flushPendingDeletes(String cid) async {
    final pending = await MomentsCache.pendingDeletes(cid);
    for (final id in pending) {
      try {
        await XiApi.I.momentDelete(id, characterId: cid);
        await MomentsCache.setPendingDelete(cid, id, false);
      } catch (_) {}
    }
  }

  Future<List<Map<String, dynamic>>> _withoutPending(
      String cid, List<Map<String, dynamic>> items) async {
    final pending = await MomentsCache.pendingDeletes(cid);
    final kept = pending.isEmpty
        ? items
        : items
            .where((m) => !pending.contains((m['id'] ?? '').toString()))
            .toList();
    // 离线改/删评论的待办套上去，刷新不把旧内容顶回来
    return MomentsCache.applyPendingOps(cid, kept);
  }

  /// 离线改动态/删评论连上后补同步引擎；没同步成的继续留待办，
  /// 本机显示的还是改后样子，不复活。
  Future<void> _flushPendingOps(String cid) async {
    for (final op in await MomentsCache.pendingOps(cid)) {
      try {
        if (op['type'] == 'edit') {
          await XiApi.I.momentEdit(
              (op['id'] ?? '').toString(), (op['text'] ?? '').toString(),
              characterId: cid);
        } else if (op['type'] == 'commentDelete') {
          await XiApi.I.momentCommentDelete(
            (op['id'] ?? '').toString(),
            characterId: cid,
            commentId: (op['commentId'] ?? '').toString(),
            commentTime: (op['commentTime'] as num?)?.toInt(),
            commentText: (op['commentText'] ?? '').toString(),
          );
        } else {
          continue;
        }
        await MomentsCache.clearPendingOp(cid, op);
      } catch (_) {}
    }
  }

  Future<void> _deleteMoment(Map<String, dynamic> m) async {
    final text = (m['text'] ?? '').toString().trim();
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline,
        danger: true,
        title: const Text('删掉这条动态？'),
        content: Text(
            text.isEmpty ? '删掉后找不回来，评论也一起没了。' : '$text\n\n删掉后找不回来，评论也一起没了。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cid = CharacterStore.I.profile.id;
    final id = (m['id'] ?? '').toString();
    // 先在本机记待删并验落盘：离线删也不会重进复活。
    final marked = await MomentsCache.setPendingDelete(cid, id, true);
    if (!marked) {
      _snack('没删成，再试一次');
      return;
    }
    if (_onCharacter(cid)) {
      setState(() => _items =
          _items.where((e) => (e['id'] ?? '').toString() != id).toList());
    }
    if (_offline) {
      _snack('已在本机删掉，连上引擎后会自动同步删除，不会再冒出来');
      return;
    }
    try {
      await XiApi.I.momentDelete(id, characterId: cid);
      await MomentsCache.setPendingDelete(cid, id, false);
      _snack('已删掉');
    } catch (_) {
      _snack('已在本机删掉，连上引擎后会自动同步删除，不会再冒出来');
    }
  }

  Future<void> _editMoment(Map<String, dynamic> m) async {
    // 离线也能改：先记本机待办，连上自动同步，不用等引擎。
    final initial = (m['text'] ?? '').toString();
    final ctl = TextEditingController(text: initial)
      ..selection = TextSelection.collapsed(offset: initial.length);
    var error = '';
    final res = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => XiDialog(
          icon: Icons.edit_outlined,
          title: const Text('改这条动态'),
          content: TextField(
            controller: ctl,
            autofocus: true,
            minLines: 3,
            maxLines: 8,
            // 原动态超 500 字时上限跟着原文走，不打开编辑就被截断
            maxLength: initial.length > 500 ? initial.length : 500,
            onChanged: (_) {
              if (error.isNotEmpty) setLocal(() => error = '');
            },
            decoration: InputDecoration(
                hintText: '说点什么…', errorText: error.isEmpty ? null : error),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
            FilledButton(
                onPressed: () {
                  final v = ctl.text.trim();
                  final hasAtts =
                      (m['attachments'] as List?)?.isNotEmpty == true;
                  if (v.isEmpty && !hasAtts) {
                    setLocal(() => error = '动态不能改成空的');
                    return;
                  }
                  Navigator.pop(ctx, v);
                },
                child: const Text('保存')),
          ],
        ),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 500), ctl.dispose);
    if (res == null || !mounted) return;
    final cid = CharacterStore.I.profile.id;
    final mid = (m['id'] ?? '').toString();
    if (_offline) {
      if (!await MomentsCache.setPendingEdit(cid, mid, res)) {
        _snack('没改成，再试一次');
        return;
      }
      if (_onCharacter(cid)) {
        setState(() {
          _items = [
            for (final e in _items)
              if ((e['id'] ?? '').toString() == mid) {...e, 'text': res} else e,
          ];
        });
        await MomentsCache.save(cid, _items);
      }
      _snack('已在本机改好，连上引擎后会自动同步，不会变回去');
      return;
    }
    try {
      final j = await XiApi.I.momentEdit(mid, res, characterId: cid);
      if (!_onCharacter(cid)) return;
      setState(() {
        _items = [
          for (final e in _items)
            if ((e['id'] ?? '').toString() == (m['id'] ?? '').toString())
              {...e, 'text': res, 'editedAt': j['editedAt']}
            else
              e,
        ];
      });
      await MomentsCache.save(cid, _items);
      _snack('改好了');
    } catch (e) {
      _snack('没改成：${_humanErr(e)}');
    }
  }

  Future<void> _deleteComment(
      Map<String, dynamic> m, Map<String, dynamic> c) async {
    // 离线也能删：先记本机待办，连上自动同步。
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline,
        danger: true,
        title: const Text('删掉这条评论？'),
        content: Text((c['text'] ?? '').toString()),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cid = CharacterStore.I.profile.id;
    if (_offline) {
      final marked = await MomentsCache.addPendingCommentDelete(
        cid,
        (m['id'] ?? '').toString(),
        commentId: (c['id'] ?? '').toString(),
        commentTime: (c['time'] as num?)?.toInt(),
        commentText: (c['text'] ?? '').toString(),
      );
      if (!marked) {
        _snack('没删成，再试一次');
        return;
      }
      if (_onCharacter(cid)) {
        final applied = await MomentsCache.applyPendingOps(cid, _items);
        if (_onCharacter(cid)) {
          setState(() => _items = applied);
          await MomentsCache.save(cid, _items);
        }
      }
      _snack('已在本机删掉，连上引擎后会自动同步，不会再冒出来');
      return;
    }
    try {
      final j = await XiApi.I.momentCommentDelete(
        (m['id'] ?? '').toString(),
        characterId: cid,
        commentId: (c['id'] ?? '').toString(),
        commentTime: (c['time'] as num?)?.toInt(),
        commentText: (c['text'] ?? '').toString(),
      );
      if (!_onCharacter(cid)) return;
      setState(() {
        _items = [
          for (final e in _items)
            if ((e['id'] ?? '').toString() == (m['id'] ?? '').toString())
              {...e, 'comments': j['comments'] ?? const []}
            else
              e,
        ];
      });
      await MomentsCache.save(cid, _items);
      _snack('评论已删掉');
    } catch (e) {
      _snack('没删成：${_humanErr(e)}');
    }
  }

  Future<void> _newMoment() async {
    if (_offline) {
      _offlineHint();
      return;
    }
    setState(() => _momentError = '');
    final cid = CharacterStore.I.profile.id;
    try {
      await XiApi.I.momentNew(
          characterId: cid,
          characterName: CharacterStore.I.profile.name,
          voiceMode: AppPrefs.I.replyVoice && AppPrefs.I.ttsMode != 'system'
              ? AppPrefs.I.ttsMode
              : '',
          voice: customVoiceName(CharacterStore.I.profile.voiceId));
      // 请求途中切了角色：旧角色在写不许标到新角色头上，
      // 切回旧角色时 _load 会如实拉到 busy 再起 watch。
      if (mounted && cid == CharacterStore.I.profile.id) {
        setState(() => _busy = true);
        _watch();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没写成：${_humanErr(e)}')));
      }
    }
  }

  Future<void> _myMoment() async {
    if (_offline) {
      _offlineHint();
      return;
    }
    final result = await showGlassDialog<(String, List<Map<String, dynamic>>)>(
      context: context,
      builder: (ctx) => const _MomentComposer(),
    );
    if (result == null) return;
    final (text, atts) = result;
    if (text.isEmpty && atts.isEmpty) return;
    try {
      await XiApi.I.momentPost(text,
          characterId: CharacterStore.I.profile.id, attachments: atts);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没发成：${_humanErr(e)}')));
      }
    }
  }

  Future<void> _like(Map<String, dynamic> m) async {
    if (_offline) {
      _offlineHint();
      return;
    }
    try {
      await XiApi.I.momentLike((m['id'] ?? '').toString(),
          characterId: CharacterStore.I.profile.id);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没点上：${_humanErr(e)}')));
      }
    }
  }

  Future<void> _comment(Map<String, dynamic> m) async {
    if (_offline) {
      _offlineHint();
      return;
    }
    final ctl = TextEditingController();
    var error = '';
    final text = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => XiDialog(
          icon: Icons.mode_comment_outlined,
          title: const Text('说点什么'),
          content: TextField(
              controller: ctl,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 200,
              onChanged: (_) {
                if (error.isNotEmpty) setLocal(() => error = '');
              },
              decoration: InputDecoration(
                  hintText: tr('说点什么…（最多 200 字）'),
                  errorText: error.isEmpty ? null : error)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
            FilledButton(
              onPressed: () {
                final v = ctl.text.trim();
                if (v.isEmpty) {
                  setLocal(() => error = '先写点内容');
                  return;
                }
                Navigator.pop(ctx, v);
              },
              child: const Text('评论'),
            ),
          ],
        ),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 500), ctl.dispose);
    if (text == null || text.isEmpty) return;
    try {
      await XiApi.I.momentComment((m['id'] ?? '').toString(), text,
          characterId: CharacterStore.I.profile.id,
          characterName: CharacterStore.I.profile.name);
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没评论上：${_humanErr(e)}')));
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
    // 列表前导提示（离线/错误/忙/空态）单独成表，动态卡走 builder
    // 懒构建：以前全部动态（含图片视频附件的归一化拷贝）每次重建
    // 都先造一遍，点赞/评论一次全表跟着重造。
    final lead = <Widget>[
      // 有动态时顶部分享入口（成品图）：点开就是发动态编辑器
      if (_items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: XiGroupCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onTap: _offline ? null : _myMoment,
            child: Row(children: [
              CharacterAvatar(character: ch, size: 40),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(_offline ? '离线，发不了动态' : '分享此刻…',
                      style: TextStyle(fontSize: 14.5, color: xi.muted))),
              XiPrimaryButton(label: '发动态', onTap: _offline ? null : _myMoment),
            ]),
          ),
        ),
      if (!_loading && (EngineStatus.I.isOffline || (_stale && _connected)))
        TideCard(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Icon(Icons.cloud_off_outlined, size: 18, color: xi.muted),
            const SizedBox(width: 10),
            Expanded(
                child: Text(
                    EngineStatus.I.isConnected
                        ? '已连接，但动态刚才没拉到，下面是本机动态${_err.isEmpty ? '' : '（$_err）'}'
                        : (_items.isEmpty
                            ? '引擎还没连上，本机还没有缓存动态'
                            : '引擎还没连上，先看本机动态'),
                    style: TextStyle(fontSize: 12, color: xi.muted))),
            XiSecondaryButton(label: '重试', onTap: _load),
          ]),
        ),
      if (_momentError.isNotEmpty && !_busy)
        TideCard(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Icon(Icons.error_outline_rounded, size: 18, color: xi.danger),
            const SizedBox(width: 10),
            Expanded(
                child: Text(_momentError,
                    style: TextStyle(fontSize: 12, color: xi.text))),
            XiSecondaryButton(label: '重试', onTap: _offline ? null : _newMoment),
          ]),
        ),
      if (_busy)
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 4),
          child: Text('${ch.name}正在写一条新动态…',
              style: TextStyle(fontSize: 12, color: xi.muted)),
        ),
      // 空态主角卡（成品图 A3）：头像 + 一句话 + 发一条主按钮，
      // 也可以让角色先发；离线时按钮禁用并写明原因（顶栏同理）。
      if (_items.isEmpty && !_busy && !_loading)
        XiHeroCard(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
          child: Column(
            children: [
              CharacterAvatar(character: ch, size: 92),
              const SizedBox(height: 20),
              Text('${ch.name} 还没有发过动态',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
              const SizedBox(height: 8),
              Text(
                  _offline
                      ? '连上引擎后就能发动态，也可以让 ${ch.name} 先发一条'
                      : '发一条，或者让 ${ch.name} 先发一条给你看',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: xi.muted)),
              const SizedBox(height: 22),
              XiPrimaryButton(
                  label: '发一条',
                  expand: true,
                  onTap: _offline ? null : _myMoment),
              const SizedBox(height: 10),
              XiSecondaryButton(
                  label: '让${ch.name}发一条',
                  expand: true,
                  onTap: (_busy || _offline) ? null : _newMoment),
            ],
          ),
        ),
    ];
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 6),
              child: XiPageTitle(
                title: '动态',
                actions: [
                  _RoundIconButton(
                      icon: Icons.edit_outlined,
                      tip: _offline ? '离线，发不了动态' : '我发动态',
                      onTap: _offline ? null : _myMoment),
                  _RoundIconButton(
                      icon: Icons.auto_awesome_outlined,
                      tip: _offline ? '离线，发不了动态' : '让角色发一条',
                      onTap: (_busy || _offline) ? null : _newMoment),
                  _RoundIconButton(
                      icon: Icons.refresh_rounded, tip: '刷新', onTap: _load),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: XiStatusPill(
                  EngineStatus.I.isChecking
                      ? '连接中'
                      : EngineStatus.I.label(offlineSuffix: '本机动态'),
                  tone: _connected ? XiTone.ok : XiTone.warn,
                  actionLabel: '刷新',
                  onTap: _load,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('${ch.name} 的动态',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: XiText.section(xi)),
              ),
            ),
            Expanded(
              child: _loading && _items.isEmpty
                  ? Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text('正在连接引擎…',
                            style: TextStyle(fontSize: 12, color: xi.muted)),
                      ]),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        cacheExtent: 320,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: lead.length + _items.length,
                        itemBuilder: (context, i) {
                          if (i < lead.length) return lead[i];
                          final m = _items[i - lead.length];
                          return Padding(
                            key: ValueKey(
                                'moment-${(m['id'] ?? '').toString().isNotEmpty ? m['id'] : '${m['time']}-${(m['text'] ?? '').toString().hashCode}'}'),
                            padding: const EdgeInsets.only(bottom: 12),
                            child: XiGroupCard(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if ((m['by'] ?? '') == 'me')
                                        Container(
                                          width: 40,
                                          height: 40,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: const LinearGradient(
                                                colors: [
                                                  XiBrand.primaryGradA,
                                                  XiBrand.primaryGradB
                                                ]),
                                          ),
                                          child: const Text('我',
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  color: XiBrand.onPrimary)),
                                        )
                                      else
                                        CharacterAvatar(
                                            character: ch, size: 40),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                                (m['by'] ?? '') == 'me'
                                                    ? '我'
                                                    : ch.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 15.5,
                                                    color: xi.text)),
                                            Text(
                                                '${_ago(m['time'])}${m['editedAt'] != null ? ' · 已编辑' : ''}',
                                                style: TextStyle(
                                                    fontSize: 12,
                                                    color: xi.muted)),
                                          ],
                                        ),
                                      ),
                                      // 改/删收进 … 菜单，删除红色隔离（同规矩）
                                      IconButton(
                                        tooltip: '这条动态的操作',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () =>
                                            showXiMenuSheet(context, actions: [
                                          if ((m['by'] ?? '') == 'me')
                                            XiMenuAction(
                                              icon: Icons.edit_outlined,
                                              label: '改这条动态',
                                              onTap: () => _editMoment(m),
                                            ),
                                          XiMenuAction(
                                            icon: Icons.delete_outline_rounded,
                                            label: '删掉这条动态',
                                            danger: true,
                                            onTap: () => _deleteMoment(m),
                                          ),
                                        ]),
                                        icon: Icon(Icons.more_horiz,
                                            size: 20, color: xi.muted),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  if ((m['text'] ?? '').toString().isNotEmpty)
                                    // 长动态折叠明示可展开，不静默截断；
                                    // 链接可点、图片按安全规则渲染（MomentText 内）。
                                    MomentText(
                                      (m['text'] ?? '').toString(),
                                      fontSize: 15,
                                    ),
                                  MediaAttachments(
                                    attachments: ((m['attachments'] as List?) ??
                                            const [])
                                        .whereType<Map>()
                                        .map((e) => normalizeAttachment(
                                            Map<String, dynamic>.from(e)))
                                        .toList(),
                                    onOpenFile: (a) => Navigator.of(context)
                                        .push(MaterialPageRoute(
                                            builder: (_) => ChatFilePreviewPage(
                                                attachment: a))),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      // 点赞/评论数都是真实数据：赞只有
                                      // liked 状态（无总数不编数字），
                                      // 评论数按实际条数。
                                      TextButton.icon(
                                        onPressed:
                                            _offline ? null : () => _like(m),
                                        style: TextButton.styleFrom(
                                          foregroundColor: m['liked'] == true
                                              ? XiGlass.stop
                                              : xi.muted,
                                          disabledForegroundColor:
                                              xi.muted.withValues(alpha: 0.45),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4, vertical: 6),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        icon: Icon(
                                            m['liked'] == true
                                                ? Icons.favorite
                                                : Icons.favorite_border,
                                            size: 19),
                                        label: Text(
                                            m['liked'] == true ? '已点赞' : '赞',
                                            style:
                                                const TextStyle(fontSize: 13)),
                                      ),
                                      const SizedBox(width: 18),
                                      TextButton.icon(
                                        onPressed:
                                            _offline ? null : () => _comment(m),
                                        style: TextButton.styleFrom(
                                          foregroundColor: xi.muted,
                                          disabledForegroundColor:
                                              xi.muted.withValues(alpha: 0.45),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4, vertical: 6),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        icon: const Icon(
                                            Icons.chat_bubble_outline,
                                            size: 18),
                                        label: Text(
                                            ((m['comments'] as List?) ??
                                                        const [])
                                                    .isEmpty
                                                ? '评论'
                                                : '${((m['comments'] as List?) ?? const []).length} 条评论',
                                            style:
                                                const TextStyle(fontSize: 13)),
                                      ),
                                    ],
                                  ),
                                  for (final c
                                      in ((m['comments'] as List?) ?? const [])
                                          .whereType<Map>())
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: MomentText(
                                                '${c['by'] == 'xi' ? ch.name : (c['by'] == 'me' ? '我' : '你')}：${(c['text'] ?? '').toString()}',
                                                fontSize: 13),
                                          ),
                                          IconButton(
                                            tooltip: '删掉这条评论',
                                            visualDensity:
                                                VisualDensity.compact,
                                            constraints: const BoxConstraints(
                                                minWidth: 32, minHeight: 32),
                                            padding: EdgeInsets.zero,
                                            onPressed: () => _deleteComment(m,
                                                Map<String, dynamic>.from(c)),
                                            icon: Icon(Icons.close_rounded,
                                                size: 15, color: xi.muted),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    ));
  }
}

/// 发动态：文字 + 图片/视频/语音/文件附件（先上传拿到附件再发）。
class _MomentComposer extends StatefulWidget {
  const _MomentComposer();
  @override
  State<_MomentComposer> createState() => _MomentComposerState();
}

class _MomentComposerState extends State<_MomentComposer> {
  final _ctl = TextEditingController();
  final List<Map<String, dynamic>> _atts = [];
  bool _busy = false;
  bool _recording = false;

  bool get _canPost =>
      !_busy && (_ctl.text.trim().isNotEmpty || _atts.isNotEmpty);

  @override
  void initState() {
    super.initState();
    // 输入变化要刷新「发」按钮可用态，空的不能发（以前点发直接关窗）
    _ctl.addListener(_onText);
  }

  void _onText() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctl.removeListener(_onText);
    _ctl.dispose();
    super.dispose();
  }

  void _hint(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _add(String kind) async {
    if (_atts.length >= 9) {
      _hint('一条动态最多带 9 个附件');
      return;
    }
    Map<String, dynamic>? f;
    try {
      f = await XiPicker.pick(kind);
    } on XiPickerException catch (e) {
      _hint(e.message);
      return;
    }
    if (f == null || !mounted) return;
    final b64 = (f['base64'] ?? '').toString();
    if (b64.isEmpty) return;
    setState(() => _busy = true);
    try {
      final att = await XiApi.I.upload(
          name: (f['name'] ?? 'file').toString(),
          mime: (f['mime'] ?? 'application/octet-stream').toString(),
          base64Data: b64);
      if (mounted) setState(() => _atts.add(att));
    } catch (e) {
      _hint('没加上，稍后再试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _record() async {
    if (!_recording) {
      final ok = await XiAudio.startRecord();
      if (!ok) {
        _hint('麦克风没允许，说不了话');
        return;
      }
      setState(() => _recording = true);
      return;
    }
    setState(() {
      _recording = false;
      _busy = true;
    });
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) {
        _hint('没录上，多说一会儿');
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 2000) {
        _hint('太短了，多说一会儿');
        return;
      }
      final att = await XiApi.I.upload(
          name: 'voice-${DateTime.now().millisecondsSinceEpoch}.wav',
          mime: 'audio/wav',
          base64Data: base64Encode(bytes));
      if (mounted) setState(() => _atts.add(att));
    } catch (e) {
      _hint('语音没加上，稍后再试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _addBtn(IconData icon, String label, VoidCallback? onTap) {
    final xi = context.xi;
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16, color: xi.primary),
      label: Text(label, style: TextStyle(fontSize: 12, color: xi.text)),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        side: BorderSide(color: xi.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return XiDialog(
      icon: Icons.dynamic_feed_outlined,
      title: const Text('发一条动态'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctl,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            textInputAction: TextInputAction.newline,
            // 上限明示：带计数，超了打不进去，不发出去才被引擎悄悄截断
            maxLength: 500,
            decoration: InputDecoration(hintText: tr('说点什么…（最多 500 字）')),
          ),
          if (_atts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < _atts.length; i++)
                  Chip(
                    avatar: Icon(
                        switch (attachmentKind(_atts[i])) {
                          'image' => Icons.image_outlined,
                          'video' => Icons.videocam_outlined,
                          'voice' => Icons.graphic_eq_rounded,
                          _ => Icons.insert_drive_file_outlined,
                        },
                        size: 15,
                        color: xi.primary),
                    label: Text((_atts[i]['name'] ?? '附件').toString(),
                        style: const TextStyle(fontSize: 11)),
                    onDeleted:
                        _busy ? null : () => setState(() => _atts.removeAt(i)),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _addBtn(Icons.photo_outlined, '图片',
                  _busy ? null : () => _add('image')),
              _addBtn(Icons.videocam_outlined, '视频',
                  _busy ? null : () => _add('video')),
              _addBtn(
                  _recording ? Icons.stop_rounded : Icons.mic_none_rounded,
                  _recording ? '停下' : '语音',
                  _busy && !_recording ? null : _record),
              _addBtn(Icons.insert_drive_file_outlined, '文件',
                  _busy ? null : () => _add('file')),
            ],
          ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('正在上传…',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('算了')),
        FilledButton(
            onPressed: _canPost
                ? () =>
                    Navigator.pop(context, (_ctl.text.trim(), List.of(_atts)))
                : null,
            child: const Text('发')),
      ],
    );
  }
}

class _MeTab extends StatefulWidget {
  const _MeTab({this.visible = true});

  /// 是否是当前 tab：IndexedStack 里非当前 tab 也活着，
  /// 不可见时 30 秒刷新要停，切回来立刻补一拍。
  final bool visible;

  @override
  State<_MeTab> createState() => _MeTabState();
}

class _MeTabState extends State<_MeTab> with WidgetsBindingObserver {
  Map<String, String>? _mood;
  // 没数完之前是 null，界面显示「…」，不先报一个假的 0 条
  int? _memCount;
  bool _memRemoteKnown = false;
  int? _daysCount;
  // 连接状态只认 EngineStatus；心情/模型/记忆拉没拉到是数据新鲜度，
  // 不再拿任意一个接口成功冒充「已连接」。
  bool get _online => EngineStatus.I.isConnected;
  bool _refreshing = false;
  bool _refreshPending = false; // 刷新中切角色/再刷新：排队补拉，不吞掉
  Future<void>? _refreshFuture;
  int _refreshGen = 0; // 刷新代次：旧角色结果不许写进新角色
  final _staleRetry = StaleRetry();
  DateTime? _updatedAt;
  ForegroundPoller? _timer;
  String _loadedCharacterId = '';

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _refresh();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CharacterStore.I.addListener(_onCharacter);
    EngineStatus.I.addListener(_onEngineStatus);
    _refresh();
    // 前台且是当前 tab 才 30 秒刷；后台/切到别的 tab 暂停，
    // 回来立刻补一拍。
    _timer = ForegroundPoller(
        interval: const Duration(seconds: 30), onTick: _refresh)
      ..setVisible(widget.visible)
      ..start();
  }

  @override
  void didUpdateWidget(_MeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      _timer?.setVisible(widget.visible);
    }
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    // 刚连上而本页还是本机数据：立刻刷新，不等 30 秒定时器。
    if (EngineStatus.I.isConnected && !_memRemoteKnown && !_refreshing) {
      _refresh();
    }
  }

  @override
  void dispose() {
    _refreshGen++;
    _timer?.dispose();
    CharacterStore.I.removeListener(_onCharacter);
    EngineStatus.I.removeListener(_onEngineStatus);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onCharacter() {
    if (CharacterStore.I.profile.id != _loadedCharacterId) {
      // 作废在途刷新；切角色先清上一角色的统计和更新时间，不串数
      _refreshGen++;
      if (mounted) {
        setState(() {
          _mood = null;
          _memCount = null;
          _memRemoteKnown = false;
          _daysCount = null;
          _updatedAt = null;
        });
      }
      // 在途时 _refresh 只排队，旧刷新一结束立刻补拉新角色，
      // 不再靠 30 秒轮询才回过神。
      _refresh();
    }
  }

  bool _isCurrent(int gen, String cid) =>
      mounted && gen == _refreshGen && cid == CharacterStore.I.profile.id;

  Future<void> _refresh() {
    if (_refreshing) {
      _refreshPending = true;
      return _refreshFuture ?? Future<void>.value();
    }
    _refreshing = true;
    final future = _refreshLoop();
    _refreshFuture = future;
    return future;
  }

  Future<void> _refreshLoop() async {
    try {
      var lastCid = '';
      do {
        _refreshPending = false;
        lastCid = CharacterStore.I.profile.id;
        await _refreshInner(
            ++_refreshGen, lastCid, CharacterStore.I.isMainCharacter);
        // 引擎在刷新途中连上、远端又没拉到：边沿通知已被 _refreshing
        // 挡掉，每连接代次有界自动重试一次，不等 30 秒轮询。
        if (!_refreshPending &&
            mounted &&
            lastCid == CharacterStore.I.profile.id &&
            !_memRemoteKnown &&
            _staleRetry.claim()) {
          _refreshPending = true;
        }
      } while (mounted &&
          (_refreshPending || lastCid != CharacterStore.I.profile.id));
    } finally {
      _refreshing = false;
      _refreshPending = false;
      _refreshFuture = null;
    }
  }

  Future<void> _refreshInner(int gen, String cid, bool isMain) async {
    _loadedCharacterId = cid;
    try {
      await LocalMemoryStore.load();
      final local = LocalMemoryStore.forCharacter(cid);
      // 与记忆页/我们的日子同一口径：本机 + 上次拉到的缓存，规范化去重
      final cached = await OurDaysCache.load(cid);
      var count = unifiedMemoryCount(local.map((e) => e.text),
          cached.map((e) => (e['text'] ?? '').toString()));
      int? days;
      final localTs = <int>[
        ...local.map((e) => e.createdAt),
        for (final e in cached) _memTs(e),
      ].where((t) => t > 0).toList();
      if (localTs.isNotEmpty) {
        days = _togetherDays(localTs.reduce((a, b) => a < b ? a : b));
      }
      if (_isCurrent(gen, cid)) {
        setState(() {
          _memCount = count;
          _memRemoteKnown = false;
          _daysCount = days;
        });
      }
      await XiAutoLogin.ensure();
      if (!_isCurrent(gen, cid)) return;
      final results = await Future.wait([
        XiApi.I
            .mood()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
        XiApi.I
            .currentModel()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
        XiApi.I
            .memory()
            .then<Map<String, dynamic>?>((v) => v)
            .catchError((_) => null),
      ]);
      if (!_isCurrent(gen, cid)) return;
      final moodJ = results[0], memJ = results[2];
      Map<String, String>? mood;
      if (moodJ != null) {
        mood = {
          'mood': (moodJ['mood'] ?? '').toString(),
          'energy': (moodJ['energy'] ?? '').toString(),
        };
      }
      if (memJ != null) {
        // isMain 是刷新开始时捕获的，不现取——切角色后现取会把
        // 旧记忆错归/错存到旧角色缓存。
        final remote = filterMemoryOwner(
            (memJ['items'] as List? ?? const [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e)),
            characterId: cid,
            isMain: isMain);
        count = unifiedMemoryCount(local.map((e) => e.text),
            remote.map((e) => (e['text'] ?? '').toString()));
        OurDaysCache.save(cid, remote);
        // 天数与我们的日子同一口径：合并后最早那条（同文取更早）。
        final ts = <int>[
          ...local.map((e) => e.createdAt),
          for (final e in remote) _memTs(e),
        ].where((t) => t > 0).toList();
        days = ts.isEmpty
            ? null
            : _togetherDays(ts.reduce((a, b) => a < b ? a : b));
      }
      setState(() {
        // 离线/拉不到就清掉旧心情，不拿过期数据冒充此刻；
        // 刷新失败不更新时间，不装刚刷新成功。
        _mood = mood;
        _memCount = count;
        _memRemoteKnown = memJ != null;
        _daysCount = days;
        if (memJ != null) _updatedAt = DateTime.now();
      });
    } catch (_) {
      // 旧角色的失败不许清新角色的心情，排队补拉会定性。
      if (_isCurrent(gen, cid)) {
        setState(() {
          _mood = null;
        });
      }
    }
  }

  // 和「我们的日子」同一口径：第一天就是在一起第 1 天。
  int _togetherDays(int firstTs) {
    final first = DateTime.fromMillisecondsSinceEpoch(firstTs);
    final now = DateTime.now();
    final diff = DateTime(now.year, now.month, now.day)
        .difference(DateTime(first.year, first.month, first.day))
        .inDays;
    return diff < 0 ? 1 : diff + 1;
  }

  int _memTs(Map<String, dynamic> m) {
    final v = m['at'] ?? m['createdAt'] ?? m['updatedAt'];
    if (v is num) return v.toInt();
    return DateTime.tryParse(v?.toString() ?? '')?.millisecondsSinceEpoch ?? 0;
  }

  String get _statusLabel {
    final t = _updatedAt;
    final time = t == null
        ? ''
        : ' · ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} 更新';
    if (EngineStatus.I.isChecking) return '确认中 · 本机数据$time';
    return _online ? '已连接$time' : '离线 · 本机数据$time';
  }

  Widget _stat(BuildContext context, String label, String value) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: xi.muted)),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value.isEmpty ? '—' : value,
                maxLines: 1,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w700, color: xi.text)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final mood = _mood?['mood'] ?? '';
    final energy = _mood?['energy'] ?? '';
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: Listenable.merge([
            CharacterStore.I,
            AppPrefs.I,
            ThemeController.I,
            EngineStatus.I
          ]),
          builder: (context, _) => RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                cacheExtent: 320,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  XiPageTitle(
                    title: '我的',
                    actions: [
                      _RoundIconButton(
                        icon: Icons.settings_outlined,
                        tip: '设置',
                        onTap: () => _open(const SettingsPage()),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: XiStatusPill(
                      _statusLabel,
                      tone: _online ? XiTone.ok : XiTone.warn,
                      actionLabel: '刷新',
                      onTap: _refresh,
                    ),
                  ),
                  const SizedBox(height: 14),
                  // 当前角色主角大卡（成品图 A1）
                  XiHeroCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                CharacterAvatar(character: ch, size: 80),
                                Positioned(
                                  right: 2,
                                  bottom: 2,
                                  child: Container(
                                    width: 15,
                                    height: 15,
                                    decoration: BoxDecoration(
                                      color: _online
                                          ? XiBrand.mint
                                          : XiBrand.mist3,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: XiBrand.deepSea, width: 2.5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('当前角色',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 2,
                                          color: xi.primary)),
                                  const SizedBox(height: 4),
                                  Text(ch.name,
                                      style: TextStyle(
                                          fontSize: 28,
                                          fontWeight: FontWeight.w700,
                                          height: 1.1,
                                          color: xi.text)),
                                  if (ch.relation.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    // 窄屏大字号下胶囊缩放不溢出
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: XiPill(ch.relation, active: true),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Text(
                                      ch.sessionIds.isEmpty
                                          ? '还没有聊天记录，发一句就开始'
                                          : '和你聊过 ${ch.sessionIds.length} 个对话',
                                      style: TextStyle(
                                          fontSize: 13, color: xi.muted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (ch.template.desc.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(ch.template.desc,
                              style: TextStyle(
                                  fontSize: 13, height: 1.45, color: xi.muted)),
                        ],
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: XiPrimaryButton(
                                  label: '开始聊',
                                  expand: true,
                                  onTap: () => _open(const ChatPage())),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: XiSecondaryButton(
                                  label: '听听声音',
                                  expand: true,
                                  onTap: () => _open(const VoicePage())),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  XiSectionTitle(
                      _mood != null
                          ? '此刻'
                          : (_online ? '此刻 · 心情没拉到' : '此刻 · 离线，心情看不到'),
                      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8)),
                  XiGroupCard(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _stat(context, '心情', mood)),
                        Container(
                            width: 0.7,
                            height: 52,
                            color: xi.line.withValues(alpha: 0.7)),
                        Expanded(child: _stat(context, '精神', energy)),
                        Container(
                            width: 0.7,
                            height: 52,
                            color: xi.line.withValues(alpha: 0.7)),
                        Expanded(
                            child: _stat(
                                context,
                                '记忆',
                                _memCount == null
                                    ? '…'
                                    : '$_memCount 条${_memRemoteKnown ? '' : '（本机）'}')),
                      ],
                    ),
                  ),
                  const XiSectionTitle('角色与记忆',
                      padding: EdgeInsets.fromLTRB(4, 20, 4, 8)),
                  XiGroupCard(
                    child: Column(
                      children: [
                        XiListRow(
                          icon: Icons.people_outline,
                          title: '全部角色',
                          subtitle: '切换、新建、编辑角色都在这里；消息页点角色卡也是到这一页',
                          trailing: Text(
                              '${CharacterStore.I.characters.length} 个',
                              style:
                                  TextStyle(fontSize: 13.5, color: xi.muted)),
                          divider: true,
                          onTap: () => _open(const CharactersPage()),
                        ),
                        XiListRow(
                          icon: Icons.face_outlined,
                          title: '人设',
                          subtitle: '性格与说话方式',
                          trailing: ch.relation.isEmpty
                              ? null
                              : Text(ch.relation,
                                  style: TextStyle(
                                      fontSize: 13.5, color: xi.muted)),
                          divider: true,
                          onTap: () => _open(const PersonaPage()),
                        ),
                        XiListRow(
                          icon: Icons.psychology_outlined,
                          title: '记忆',
                          subtitle: '它记住的关于你的事',
                          trailing: Text(
                              _memCount == null
                                  ? '…'
                                  : (_memRemoteKnown
                                      ? '$_memCount 条'
                                      : '本机 $_memCount 条'),
                              style:
                                  TextStyle(fontSize: 13.5, color: xi.muted)),
                          divider: true,
                          onTap: () => _open(const MemoryPage()),
                        ),
                        XiListRow(
                          icon: Icons.history_rounded,
                          title: '我们的日子',
                          subtitle: '一起走过的日子',
                          trailing: Text(
                              _daysCount == null ? '还没有' : '在一起 $_daysCount 天',
                              style:
                                  TextStyle(fontSize: 13.5, color: xi.muted)),
                          onTap: () => _open(const OurDaysPage()),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: Text('XiCore $kAppVersion',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ),
                ],
              )),
        ),
      ),
    ));
  }
}
