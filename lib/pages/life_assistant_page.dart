import 'dart:convert';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../audio/xi_audio.dart';
import '../character/character.dart';
import '../life/sense_context.dart';
import '../life/sensitive_apps.dart';
import '../life/proactive_cache.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 关心我的日常：生活提醒 / 日常感知 / 主动关心 / 手机操控。
/// 四块各自独立开关，不再被「生活提醒」一个开关误藏；
/// 默认全关，数据只在本机（主动关心走本机引擎）。
class LifeAssistantPage extends StatefulWidget {
  const LifeAssistantPage({super.key});

  @override
  State<LifeAssistantPage> createState() => _LifeAssistantPageState();
}

class _LifeAssistantPageState extends State<LifeAssistantPage>
    with WidgetsBindingObserver {
  static const _ch = MethodChannel('xi/audio');

  List<Map<String, dynamic>> _items = const [];
  bool _remindersChecked = false;
  final Set<Object> _deleting = {};

  Map<String, dynamic>? _proactive;
  bool _proactiveChecked = false;
  bool _proactiveLoadFailed = false;
  bool _proactiveBusy = false;
  // 显示的是本机缓存、还没和引擎对齐（进门即时显示，后台刷新）
  bool _proactiveStale = true;
  int _proactiveGen = 0; // 旧刷新结果不覆盖刚保存的新设置
  // 乐观保存队列：点下立即显示，后台逐个同步，连续切换不吞
  Future<void> _proactiveQueue = Future<void>.value();
  int _proactiveSaveSeq = 0;
  int _proactivePending = 0;
  final Map<String, int> _proactiveKeySeq = {}; // 每项最后一次切换的序号
  final Map<int, Map<String, dynamic>> _proactivePendingBodies = {};
  bool _proactiveReloadQueued = false; // 同步期间想刷新，队列空了再拉
  final _staleRetry = StaleRetry();

  bool? _a11yOn;

  bool? _usageGranted;
  List<Map<String, dynamic>> _usage = const [];

  bool? _notifGranted;
  List<Map<String, dynamic>> _notifItems = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EngineStatus.I.addListener(_onEngineStatus);
    _loadReminders();
    _loadUsage();
    _loadNotif();
    _initProactive();
    _loadA11y();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && (_proactive == null || _proactiveStale)) {
      _loadProactive();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置回来立刻刷新权限真假，不再停在旧状态
    if (state == AppLifecycleState.resumed) {
      _loadUsage();
      _loadNotif();
      _loadA11y();
    }
  }

  void _snack(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  // ---------- 生活提醒 ----------

  Future<void> _loadReminders() async {
    List<Map<String, dynamic>> items = const [];
    try {
      final r = await _ch.invokeMethod<List>('reminderList');
      items = _sortedReminders((r ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => (e['title'] ?? '').toString().trim().isNotEmpty)
          .toList());
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = items;
      _remindersChecked = true;
    });
  }

  // 同一提醒只留一份，按时间再按名字排
  List<Map<String, dynamic>> _sortedReminders(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in src) {
      final id = (e['id'] ?? '').toString();
      final key = id.isNotEmpty
          ? id
          : '${e['title']}|${e['hour']}|${e['minute']}|${e['repeat']}';
      if (seen.add(key)) out.add(e);
    }
    out.sort((a, b) {
      final t = _minutesOf(a).compareTo(_minutesOf(b));
      if (t != 0) return t;
      return (a['title'] ?? '')
          .toString()
          .compareTo((b['title'] ?? '').toString());
    });
    return out;
  }

  int _minutesOf(Map<String, dynamic> m) =>
      ((m['hour'] as num?)?.toInt() ?? 8) * 60 +
      ((m['minute'] as num?)?.toInt() ?? 0);

  String _timeText(Map<String, dynamic> m) {
    final h = ((m['hour'] as num?)?.toInt() ?? 8).toString().padLeft(2, '0');
    final min =
        ((m['minute'] as num?)?.toInt() ?? 0).toString().padLeft(2, '0');
    return '$h:$min';
  }

  Future<void> _addReminder() async {
    final draft = await showGlassDialog<_ReminderDraft>(
      context: context,
      builder: (_) => const _AddReminderDialog(),
    );
    if (draft == null || !mounted) return;
    // 先上列表给反馈，原生保存回来再对齐；以前等保存+重读
    // 两段走完才出现，点完像没加上。失败把这一条撤掉并明说。
    final tempId = 'temp-${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _items = _sortedReminders([
        ..._items,
        {
          'id': tempId,
          'title': draft.title,
          'hour': draft.time.hour,
          'minute': draft.time.minute,
          'repeat': draft.repeat,
        },
      ]);
    });
    try {
      await _ch.invokeMethod('reminderAdd', {
        'title': draft.title,
        'hour': draft.time.hour,
        'minute': draft.time.minute,
        'repeat': draft.repeat,
      });
      await _loadReminders();
      // 如实说：总开关/通知开关关着时到点不会响，不假报。
      final hh = draft.time.hour.toString().padLeft(2, '0');
      final mm = draft.time.minute.toString().padLeft(2, '0');
      if (!AppPrefs.I.lifeReminders) {
        _snack('加上了，但上面的总开关关着，打开后每天 $hh:$mm 才会响');
      } else if (!AppPrefs.I.notifyRemind) {
        _snack('加上了，但通知页「生活提醒」关着，打开后每天 $hh:$mm 才会响');
      } else {
        _snack('加上了，每天 $hh:$mm 提醒你');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            _items = _items.where((e) => e['id'] != tempId).toList());
      }
      _snack('没加上，稍等一下再试');
    }
  }

  Future<void> _removeReminder(Map<String, dynamic> m) async {
    final id = m['id'];
    if (id == null || _deleting.contains(id)) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.notifications_off_outlined,
        danger: true,
        title: const Text('删掉这个提醒？'),
        content: Text('${_timeText(m)} · ${m['title']}，删了就不再提醒。'),
        actions: [
          TidePillButton(
              label: '算了',
              primary: false,
              onTap: () => Navigator.pop(ctx, false)),
          TidePillButton(
              label: '删掉', danger: true, onTap: () => Navigator.pop(ctx, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting.add(id));
    try {
      await _ch.invokeMethod('reminderDelete', {'id': id});
      await _loadReminders();
    } catch (_) {
      _snack('没删掉，稍等一下再试');
    } finally {
      if (mounted) setState(() => _deleting.remove(id));
    }
  }

  // ---------- 日常感知 ----------

  Future<void> _loadUsage() async {
    if (!AppPrefs.I.usageStats) return;
    bool? granted;
    List<Map<String, dynamic>> usage = const [];
    try {
      granted = await _ch.invokeMethod<bool>('usageGranted') == true;
      if (granted) {
        final r = await _ch.invokeMethod<List>('usageToday');
        usage = _sortedUsage((r ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => (e['app'] ?? '').toString().trim().isNotEmpty)
            .toList());
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _usageGranted = granted;
      if (granted == true) _usage = usage;
    });
  }

  List<Map<String, dynamic>> _sortedUsage(List<Map<String, dynamic>> src) {
    final byApp = <String, Map<String, dynamic>>{};
    for (final e in src) {
      final app = (e['app'] ?? '').toString();
      final old = byApp[app];
      if (old == null ||
          ((e['minutes'] as num?) ?? 0) > ((old['minutes'] as num?) ?? 0)) {
        byApp[app] = e;
      }
    }
    final out = byApp.values.toList()
      ..sort((a, b) =>
          ((b['minutes'] as num?) ?? 0).compareTo((a['minutes'] as num?) ?? 0));
    return out;
  }

  Future<void> _loadNotif() async {
    // 开关状态先同步给原生监听：关着时原生不采集、已记的也清掉，
    // 不能只在 Dart 侧不读、后台还一直记
    try {
      await _ch
          .invokeMethod('setNotifyDigest', {'on': AppPrefs.I.notifyDigest});
    } catch (_) {}
    if (!AppPrefs.I.notifyDigest) {
      if (mounted) {
        setState(() {
          _notifGranted = null;
          _notifItems = const [];
        });
      }
      return;
    }
    bool? granted;
    List<Map<String, dynamic>> items = const [];
    try {
      granted = await _ch.invokeMethod<bool>('notifAccessGranted') == true;
      if (granted) {
        final raw = await _ch.invokeMethod<String>('notifRecent');
        final list = raw == null ? const [] : jsonDecode(raw) as List;
        items = _dedupNotif(list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _notifGranted = granted;
      if (granted == true) _notifItems = items;
    });
  }

  List<Map<String, dynamic>> _dedupNotif(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in src) {
      final key = '${e['app']}|${e['title']}|${e['text']}';
      if (seen.add(key)) out.add(e);
      if (out.length >= 10) break;
    }
    return out;
  }

  Future<void> _clearNotif() async {
    try {
      await _ch.invokeMethod('notifClear');
      if (mounted) setState(() => _notifItems = const []);
    } catch (_) {
      _snack('没清掉，稍等一下再试');
    }
  }

  Future<void> _openNative(String method) async {
    try {
      await _ch.invokeMethod(method);
    } catch (_) {
      _snack('打不开系统设置，手动去系统设置里找 XiCore');
    }
  }

  // ---------- 主动关心 ----------

  /// 进门即时显示：先上本机上次确认的配置，后台再和引擎对齐。
  /// 以前要等 ensure（登录+人设/模型同步）再等 proactive 请求，
  /// 两段串行，点开「主动找你」长时间不知道开没开。
  Future<void> _initProactive() async {
    final cached = await ProactiveCache.load();
    if (mounted && cached != null && _proactive == null) {
      setState(() {
        _proactive = cached;
        _proactiveChecked = true;
        _proactiveStale = true;
      });
    }
    await _loadProactive();
  }

  Future<void> _loadProactive() async {
    // 有乐观保存还在同步：现在拉回来的是旧设置，会把刚选的盖掉。
    // 先记下，队列空了自动补拉一次对齐。
    if (_proactivePending > 0) {
      _proactiveReloadQueued = true;
      return;
    }
    final gen = ++_proactiveGen;
    Map<String, dynamic>? cfg;
    var failed = false;
    try {
      // 已连上就直接拉，不再串行等 ensure 的人设/模型同步；
      // 没连上才走 ensure 登录恢复。
      if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
      final j = await XiApi.I.proactive();
      final p = j['proactive'];
      cfg = p is Map ? Map<String, dynamic>.from(p) : null;
      failed = cfg == null;
    } catch (_) {
      failed = true;
    }
    if (!mounted || gen != _proactiveGen) return;
    setState(() {
      // 拉不到不假装关着：没缓存保留未知给重试；有缓存保留旧值但标 stale
      if (cfg != null) _proactive = cfg;
      _proactiveChecked = true;
      _proactiveStale = failed;
      _proactiveLoadFailed = failed && _proactive == null;
    });
    if (cfg != null) ProactiveCache.save(cfg);
    // 在途失败而引擎已连上：本代自动重试一次，不等用户点
    if (failed && _staleRetry.claim()) {
      _loadProactive();
      return;
    }
    // 设备时区变了（出国/改系统时区）就同步给引擎，任务按新时区重建
    final tz = await XiAudio.deviceTimeZone();
    if (tz.isNotEmpty && cfg != null && cfg['timeZone'] != tz && mounted) {
      await _saveProactive({'timeZone': tz});
    }
  }

  /// 保存主动关心设置：先本地乐观生效、立即显示，后台排队同步引擎。
  ///
  /// 以前是 await 引擎（最长 25 秒）回来才 setState，开关点了半天
  /// 不动；同步期间 busy 还把后面的连点直接吞掉，看着像没反应。
  /// 现在点下立刻变，连续切换逐个排队同步、不吞；同步失败只回滚
  /// 还没被后续切换覆盖的那几项并明说，后续已选的不受牵连。
  Future<void> _saveProactive(Map<String, dynamic> body) {
    final seq = ++_proactiveSaveSeq;
    // 乐观生效前的旧值（回滚用）；同一项连点时只有最后一次的
    // 失败才回滚，中间那次失败不能把最后选的冲掉。
    final prev = <String, (bool, Object?)>{
      for (final k in body.keys)
        k: (_proactive?.containsKey(k) ?? false, _proactive?[k]),
    };
    for (final k in body.keys) {
      _proactiveKeySeq[k] = seq;
    }
    _proactivePendingBodies[seq] = body;
    _proactivePending++;
    _proactiveGen++; // 在途旧刷新回来不许覆盖刚选的设置
    if (mounted) {
      setState(() {
        _proactive = {...?_proactive, ...body};
        _proactiveChecked = true;
        _proactiveLoadFailed = false;
        _proactiveBusy = true;
      });
    } else {
      _proactive = {...?_proactive, ...body};
      _proactiveBusy = true;
    }
    // 本地先存一份：切走再回来显示的还是刚选的，不闪回旧值；
    // 同步失败回滚时下面会把缓存一起退回去。
    ProactiveCache.save(_proactive!);
    final op = _proactiveQueue.then((_) => _syncProactive(seq, body, prev));
    // 队列本身不许被一次失败毒死，后面的照常同步
    _proactiveQueue = op.catchError((_) {});
    return op;
  }

  Future<void> _syncProactive(int seq, Map<String, dynamic> body,
      Map<String, (bool, Object?)> prev) async {
    var needReload = false;
    try {
      var send = body;
      // 每次保存都带设备时区，引擎不再写死上海
      if (!send.containsKey('timeZone')) {
        final tz = await XiAudio.deviceTimeZone();
        if (tz.isNotEmpty) send = {...send, 'timeZone': tz};
      }
      final j = await XiApi.I.setProactiveCfg(send);
      final p = j['proactive'];
      // 保存验结果：引擎读回和刚选的对不上就不报改好了。
      // 已被后续切换覆盖的项不验（引擎读回的自然是旧值）。
      var mismatch = p is! Map;
      if (p is Map) {
        for (final e in body.entries) {
          if (e.key == 'timeZone') continue;
          if (_proactiveKeySeq[e.key] != seq) continue;
          final back = p[e.key];
          final same = back is num && e.value is num
              ? back.toInt() == (e.value as num).toInt()
              : back == e.value;
          if (!same) mismatch = true;
        }
      }
      if (p is Map) {
        // 引擎读回为准，但排在后面的乐观选择要盖回去，
        // 不能让先发的那次响应把刚连点的结果冲掉。
        final merged = Map<String, dynamic>.from(p);
        final later = _proactivePendingBodies.entries
            .where((e) => e.key > seq)
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));
        for (final e in later) {
          merged.addAll(e.value);
        }
        _proactiveGen++;
        if (mounted) {
          setState(() {
            _proactive = merged;
            _proactiveLoadFailed = false;
            _proactiveStale = false;
          });
        } else {
          _proactive = merged;
          _proactiveStale = false;
        }
        ProactiveCache.save(merged);
      } else if (mounted) {
        setState(() => _proactiveStale = true);
      }
      if (mismatch) {
        _snack('还没确认改好，显示的是引擎读回的设置，再点一次试试');
        needReload = true;
      } else if (p is Map && p['applying'] == true) {
        _snack('正在生效，提醒建好就对上了');
        Future.delayed(const Duration(seconds: 4), () {
          if (mounted) _loadProactive();
        });
      }
    } catch (e) {
      // 回滚：只退还没被后续切换覆盖的项，退回点之前的样子
      final rolled = {...?_proactive};
      var changed = false;
      for (final entry in prev.entries) {
        if (_proactiveKeySeq[entry.key] != seq) continue;
        if (entry.value.$1) {
          rolled[entry.key] = entry.value.$2;
        } else {
          rolled.remove(entry.key);
        }
        changed = true;
      }
      if (changed) {
        _proactive = rolled;
        ProactiveCache.save(rolled);
        if (mounted) setState(() {});
      }
      _snack(EngineStatus.I.isConnected
          ? '没改成，已经退回原来的了：${e is XiApiException ? e.message : '点重试再试一次'}'
          : '没改成，已经退回原来的了：${e is XiApiException ? e.message : '引擎还没连上'}');
      needReload = true;
    } finally {
      _proactivePendingBodies.remove(seq);
      _proactivePending--;
      if (_proactivePending <= 0) {
        _proactivePending = 0;
        _proactiveBusy = false;
        if (mounted) setState(() {});
        // 同步期间被挡下的刷新/失败后的对齐，队列空了再拉，
        // 拉回来的不会再盖掉乐观选择。
        if (needReload || _proactiveReloadQueued) {
          _proactiveReloadQueued = false;
          if (mounted) _loadProactive();
        }
      } else if (needReload) {
        _proactiveReloadQueued = true;
      }
    }
  }

  // ---------- 手机操控 ----------

  Future<void> _loadA11y() async {
    try {
      await _ch.invokeMethod(
          'setPhoneBlocklist', {'list': AppPrefs.I.sensitiveApps});
      await _ch
          .invokeMethod('setPhoneControl', {'on': AppPrefs.I.phoneControl});
    } catch (_) {}
    bool? on;
    try {
      on = await _ch.invokeMethod<bool>('isAccessibilityEnabled') == true;
    } catch (_) {}
    if (mounted) setState(() => _a11yOn = on);
  }

  Future<void> _editBlocklist() async {
    final saved = await showGlassDialog<bool>(
      context: context,
      builder: (_) => _BlocklistDialog(initial: AppPrefs.I.sensitiveApps),
    );
    if (saved == true) _snack('敏感名单存好了');
  }

  // ---------- 界面 ----------

  @override
  Widget build(BuildContext context) {
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(
            title: Text('关心我的日常',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: AnimatedBuilder(
          animation: AppPrefs.I,
          builder: (context, _) {
            final p = AppPrefs.I;
            final enabled = [
              p.lifeReminders,
              p.usageStats,
              p.notifyDigest,
              p.phoneControl,
              _proactive?['on'] == true,
            ].where((v) => v).length;
            return ListView(
              padding: const EdgeInsets.fromLTRB(
                  XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
              children: [
                _header(context, enabled),
                const SizedBox(height: XiSpace.lg),
                _reminderSection(context),
                const SizedBox(height: XiSpace.lg),
                _proactiveSection(context),
                const SizedBox(height: XiSpace.lg),
                _senseSection(context),
                const SizedBox(height: XiSpace.lg),
                _phoneSection(context),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int enabled) {
    final xi = context.xi;
    return TideCard(
      tier: XiGlassTier.hero,
      radius: XiRadius.hero,
      padding: const EdgeInsets.all(XiSpace.lg),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  enabled == 0 ? '都关着，不打扰你' : '开了 $enabled 项关心',
                  style: TextStyle(
                      fontSize: XiType.emphasis,
                      fontWeight: FontWeight.w600,
                      color: xi.text),
                ),
                const SizedBox(height: XiSpace.xs),
                Text('默认全关，开哪项由你定；数据只在这台手机上',
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ],
            ),
          ),
          const SizedBox(width: XiSpace.md),
          const TideCapsuleTag('本机', filled: true),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) => TideSectionTitle(text,
      padding:
          const EdgeInsets.fromLTRB(XiSpace.sm, 0, XiSpace.sm, XiSpace.sm));

  Widget _switchRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required Future<bool> Function(bool)? onChanged,
  }) {
    final xi = context.xi;
    // 整行可点：只戳小开关容易点空、像没反应
    return InkWell(
      onTap: onChanged == null
          ? null
          : () => prefToggle(context, onChanged, what: title)(!value),
      child: Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: XiSpace.lg, vertical: XiSpace.md),
      child: Row(
        children: [
          TideIconCircle(
            child: Icon(icon, size: XiIconSize.sm, color: xi.primary),
          ),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: XiType.body,
                        fontWeight: FontWeight.w500,
                        color: xi.text)),
                const SizedBox(height: XiSpace.xs),
                Text(subtitle,
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ],
            ),
          ),
          const SizedBox(width: XiSpace.sm),
          // 保存失败明说+可重试，不让开关自己弹回去装没事。
          XiSwitch(
              value: value,
              onChanged: onChanged == null
                  ? null
                  : prefToggle(context, onChanged, what: title)),
        ],
      ),
      ),
    );
  }

  Widget _divider() => const Divider(
      height: 1, indent: XiSpace.lg + 34 + XiSpace.md, endIndent: XiSpace.lg);

  // 生活提醒：开关 + 清单 + 加一个，一张卡说清
  Widget _reminderSection(BuildContext context) {
    final xi = context.xi;
    final on = AppPrefs.I.lifeReminders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('生活提醒'),
        TideCard(
          padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
          child: Column(
            children: [
              _switchRow(
                icon: Icons.notifications_none_rounded,
                title: '到点提醒我',
                subtitle: on
                    ? (!AppPrefs.I.notifyRemind
                        ? '通知页「生活提醒」关着，到点不会响；去通知页打开才响'
                        : _items.isEmpty
                            ? '还没有提醒'
                            : '共 ${_items.length} 个提醒${AppPrefs.I.dndOn ? ' · 免打扰时段不响' : ''}')
                    : (_items.isEmpty
                        ? '喝水、吃药、早睡，到点响铃（还要通知页「生活提醒」开着）'
                        : '关着，不会响，提醒还留着'),
                value: on,
                onChanged: (v) async {
                  final ok = await AppPrefs.I.setLifeReminders(v);
                  if (ok) await _loadReminders();
                  return ok;
                },
              ),
              if (on) ...[
                _divider(),
                if (!_remindersChecked)
                  Padding(
                    padding: const EdgeInsets.all(XiSpace.lg),
                    child: Text('正在看本机提醒…',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                  )
                else if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(XiSpace.lg),
                    child: Text('还没有提醒，加一个吧',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                  )
                else
                  for (var i = 0; i < _items.length; i++) ...[
                    if (i > 0) _divider(),
                    _reminderRow(_items[i]),
                  ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.md),
                  child: TidePillButton(label: '加一个提醒', onTap: _addReminder),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _reminderRow(Map<String, dynamic> m) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: XiSpace.lg, vertical: XiSpace.md),
      child: Row(
        children: [
          TideCapsuleTag(_timeText(m), small: true),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child: Text((m['title'] ?? '').toString(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: XiType.body,
                    fontWeight: FontWeight.w500,
                    color: xi.text)),
          ),
          const SizedBox(width: XiSpace.sm),
          Text(m['repeat'] == true ? '每天' : '一次',
              style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          IconButton(
            tooltip: '删掉',
            visualDensity: VisualDensity.compact,
            onPressed:
                _deleting.contains(m['id']) ? null : () => _removeReminder(m),
            icon: Icon(Icons.delete_outline,
                size: XiIconSize.md, color: xi.muted),
          ),
        ],
      ),
    );
  }

  // 主动关心：开关在设置页，这里只调程度；不知道真假时不假装
  Widget _proactiveSection(BuildContext context) {
    final xi = context.xi;
    final cfg = _proactive;
    final known = _proactiveChecked && cfg != null;
    final on = cfg?['on'] == true;
    final level = (cfg?['careLevel'] ?? 'normal').toString();
    final dailyMax = (cfg?['dailyMax'] as num?)?.toInt() ?? 2;
    final editable = known && on; // 同步中也能连点，队列逐个同步不吞
    // 条数/时段以引擎实际存在的任务为准，不拿设置冒充
    final tasksKnown = cfg?['tasksKnown'] != false && cfg?['tasks'] is num;
    final taskCount = (cfg?['tasks'] as num?)?.toInt() ?? 0;
    final taskLabels = (cfg?['taskLabels'] as List? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join('、');
    final quiet = cfg?['quietToday'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('主动关心'),
        TideCard(
          padding: const EdgeInsets.all(XiSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      known && _proactiveStale
                          ? '下面是本机上次的设置，正在和引擎对齐'
                          : !known
                              ? (_proactiveLoadFailed
                                  ? '主动状态没拉到，还不知道开没开，点重试'
                                  : '正在确认主动状态…')
                              : !on
                                  ? '现在关着，去聊天设置打开「主动找你」'
                                  : quiet
                                      ? '今天不发，明天打开应用后自动恢复'
                                      : !tasksKnown
                                          ? '正在确认提醒条数，稍等一下'
                                          : taskCount == 0
                                              ? '任务还没建好，下次打开会自动重试'
                                              : '每天 $taskCount 条（$taskLabels）· 23:30–7:30 不主动发',
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted),
                    ),
                  ),
                  const SizedBox(width: XiSpace.md),
                  if (!known || _proactiveStale)
                    TidePillButton(
                        label: _proactiveStale && known ? '对齐中…' : '重试',
                        small: true,
                        primary: false,
                        onTap: _proactiveBusy ? null : _loadProactive)
                  else
                    TideCapsuleTag(on ? '已开' : '已关', filled: on),
                ],
              ),
              const SizedBox(height: XiSpace.md),
              _choiceRow(
                label: '关心程度',
                options: const [
                  ('low', '少一点'),
                  ('normal', '正常'),
                  ('high', '多一点')
                ],
                selected: known ? level : '',
                enabled: editable,
                // 改程度只改程度，不悄悄改「每天最多」
                onPick: (v) => _saveProactive({'careLevel': v}),
              ),
              const SizedBox(height: XiSpace.md),
              _choiceRow(
                label: '每天最多',
                options: const [('1', '1 条'), ('2', '2 条'), ('3', '3 条')],
                selected: known ? '$dailyMax' : '',
                enabled: editable,
                onPick: (v) => _saveProactive({'dailyMax': int.parse(v)}),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 2, top: 2),
                child: Text(
                  '程度决定时段（少一点只晚上、正常中午晚上、多一点早中晚），「每天最多」再封顶；实际条数以上面写明的为准',
                  style: TextStyle(fontSize: XiType.caption, color: xi.muted),
                ),
              ),
              const SizedBox(height: XiSpace.sm),
              _miniSwitch(
                title: '今天别管我',
                subtitle: '今天不发，明天打开应用后自动恢复',
                value: cfg?['quietToday'] == true,
                onChanged:
                    known ? (v) => _saveProactive({'quietToday': v}) : null,
              ),
              _miniSwitch(
                title: '角色有自己的生活',
                subtitle: '主动找你时提一句它在做的事',
                value: cfg?['selfLife'] == true,
                onChanged:
                    editable ? (v) => _saveProactive({'selfLife': v}) : null,
              ),
              const SizedBox(height: XiSpace.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('长期主动',
                    style: TextStyle(
                        fontSize: XiType.label,
                        fontWeight: FontWeight.w600,
                        color: xi.muted)),
              ),
              _miniSwitch(
                title: '长期陪跑',
                subtitle: '记着你的目标，早上定一小步、晚上陪你回顾',
                value: cfg?['longTerm'] == true,
                onChanged:
                    editable ? (v) => _saveProactive({'longTerm': v}) : null,
              ),
              _miniSwitch(
                title: '自主学习',
                subtitle: '自己上网学你感兴趣的，查到有用的分享给你',
                value: cfg?['learn'] == true,
                onChanged:
                    editable ? (v) => _saveProactive({'learn': v}) : null,
              ),
              if (cfg?['learn'] == true)
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 6),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        (cfg?['learnTopics'] ?? '').toString().isEmpty
                            ? '学习主题：还没定，点右边写'
                            : '学习主题：${cfg?['learnTopics']}',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted),
                      ),
                    ),
                    TextButton(
                      onPressed: editable ? () => _editLearnTopics(cfg) : null,
                      child: const Text('改主题'),
                    ),
                  ]),
                ),
              _miniSwitch(
                title: '陪看提建议',
                subtitle: (!AppPrefs.I.usageStats && !AppPrefs.I.notifyDigest)
                    ? '还没开下面的日常感知：现在拿不到你在看什么，开了感知才有摘要可参考'
                    : '只参考你允许的日常感知摘要（用得久的应用/通知），摘要每几分钟自动刷新；拿不到正在看的视频或页面，没摘要就明说不知道，不会猜',
                value: cfg?['companionWatch'] == true,
                onChanged: editable
                    ? (v) => _saveProactive({'companionWatch': v})
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editLearnTopics(Map<String, dynamic>? cfg) async {
    final controller =
        TextEditingController(text: (cfg?['learnTopics'] ?? '').toString());
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => XiDialog(
        title: const Text('想让它学什么'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 120,
          decoration: const InputDecoration(hintText: '比如：英语、物理、飞行模拟、AI 工具'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('保存')),
        ],
      ),
    );
    if (value != null) _saveProactive({'learnTopics': value});
  }

  Widget _choiceRow({
    required String label,
    required List<(String, String)> options,
    required String selected,
    required bool enabled,
    required ValueChanged<String> onPick,
  }) {
    final xi = context.xi;
    // 等宽分段：大字/窄屏也不溢出（真机关心页右侧黄黑条根源）
    return Row(
      children: [
        SizedBox(
          width: 58,
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: XiType.label, color: xi.muted)),
        ),
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: XiSpace.sm),
          Expanded(
              child: _capsuleChoice(options[i].$2, options[i].$1 == selected,
                  enabled, () => onPick(options[i].$1))),
        ],
      ],
    );
  }

  Widget _capsuleChoice(
      String label, bool selected, bool enabled, VoidCallback onTap) {
    final xi = context.xi;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: InkWell(
        onTap: enabled && !selected ? onTap : null,
        borderRadius: BorderRadius.circular(XiRadius.capsule),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: XiSpace.sm, vertical: XiSpace.sm),
          decoration: BoxDecoration(
            gradient: selected
                ? const LinearGradient(
                    colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
                : null,
            color: selected ? null : xi.soft,
            borderRadius: BorderRadius.circular(XiRadius.capsule),
            border: selected ? null : Border.all(color: xi.line, width: 0.7),
          ),
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: XiType.label,
                  fontWeight: FontWeight.w600,
                  color: selected ? xi.onMine : xi.text)),
        ),
      ),
    );
  }

  Widget _miniSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final xi = context.xi;
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged(!value),
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style:
                        TextStyle(fontSize: XiType.bodySmall, color: xi.text)),
                Text(subtitle,
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ],
            ),
          ),
          XiSwitch(value: value, onChanged: onChanged),
        ],
      ),
      ),
    );
  }

  // 日常感知：使用时长 + 通知摘要，一张分组卡
  Widget _senseSection(BuildContext context) {
    final p = AppPrefs.I;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('日常感知'),
        TideCard(
          padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
          child: Column(
            children: [
              _switchRow(
                icon: Icons.bar_chart_rounded,
                title: '应用使用时长',
                subtitle: '看哪个 App 用了多久，会告诉角色',
                value: p.usageStats,
                onChanged: (v) async {
                  if (!await p.setUsageStats(v)) return false;
                  // 开/关都立刻刷新摘要推给引擎：关掉不留旧摘要在人设里
                  SenseContext.invalidate();
                  CharacterStore.I.applyToEngine(force: true);
                  if (v) _loadUsage();
                  return true;
                },
              ),
              if (p.usageStats) _usageDetail(context),
              _divider(),
              _switchRow(
                icon: Icons.markunread_mailbox_outlined,
                title: '通知摘要',
                subtitle: '验证码、银行、支付跳过，其余会告诉角色',
                value: p.notifyDigest,
                onChanged: (v) async {
                  if (!await p.setNotifyDigest(v)) return false;
                  SenseContext.invalidate();
                  CharacterStore.I.applyToEngine(force: true);
                  // 开/关都同步原生：关了立刻停采集并清掉已记的
                  _loadNotif();
                  return true;
                },
              ),
              if (p.notifyDigest) _notifDetail(context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _permissionRow(
      String text, VoidCallback onOpen, VoidCallback onRefresh) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(text,
              style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          const SizedBox(height: XiSpace.sm),
          Row(
            children: [
              Expanded(
                  child:
                      TidePillButton(label: '去开启', small: true, onTap: onOpen)),
              const SizedBox(width: XiSpace.sm),
              Expanded(
                child: TidePillButton(
                    label: '已开启，刷新',
                    small: true,
                    primary: false,
                    onTap: onRefresh),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _usageDetail(BuildContext context) {
    final xi = context.xi;
    if (_usageGranted == null) {
      return Padding(
        padding:
            const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
        child: Text('正在确认权限…',
            style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
      );
    }
    if (_usageGranted != true) {
      return _permissionRow('需要系统「使用情况访问权限」，在系统设置里允许 XiCore。',
          () => _openNative('openUsageSettings'), _loadUsage);
    }
    if (_usage.isEmpty) {
      return Padding(
        padding:
            const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
        child: Text('今天还没记到时长',
            style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
      child: Column(
        children: [
          for (final u in _usage.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text((u['app'] ?? '').toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: XiType.bodySmall, color: xi.text)),
                  ),
                  TideCapsuleTag('${u['minutes'] ?? 0} 分钟', small: true),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _notifDetail(BuildContext context) {
    final xi = context.xi;
    if (_notifGranted == null) {
      return Padding(
        padding:
            const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
        child: Text('正在确认权限…',
            style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
      );
    }
    if (_notifGranted != true) {
      return _permissionRow('需要系统「通知使用权」，在系统设置里打开 XiCore。',
          () => _openNative('openNotifAccess'), _loadNotif);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_notifItems.isEmpty)
            Text('最近没有记录到通知',
                style: TextStyle(fontSize: XiType.caption, color: xi.muted))
          else
            for (final n in _notifItems.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${n['app'] ?? ''} · ${n['title'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: XiType.label,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                    if ((n['text'] ?? '').toString().isNotEmpty)
                      Text((n['text'] ?? '').toString(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                  ],
                ),
              ),
          const SizedBox(height: XiSpace.sm),
          Row(
            children: [
              Expanded(
                child: TidePillButton(
                    label: '刷新',
                    small: true,
                    primary: false,
                    onTap: _loadNotif),
              ),
              const SizedBox(width: XiSpace.sm),
              Expanded(
                child: TidePillButton(
                    label: '清空记录',
                    small: true,
                    primary: false,
                    danger: true,
                    onTap: _notifItems.isEmpty ? null : _clearNotif),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // 手机操控：状态 + 开关 + 敏感名单，一张卡
  Widget _phoneSection(BuildContext context) {
    final xi = context.xi;
    final p = AppPrefs.I;
    final count = kLockedSensitiveApps.length +
        customSensitiveApps(p.sensitiveApps).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle('手机操控'),
        TideCard(
          padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    XiSpace.lg, XiSpace.md, XiSpace.lg, XiSpace.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _a11yOn == null
                            ? '正在确认无障碍服务…'
                            : _a11yOn!
                                ? '无障碍服务已开，动手前会弹审批'
                                : '还没开无障碍服务，开了才能看屏幕点按',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted),
                      ),
                    ),
                    const SizedBox(width: XiSpace.md),
                    TidePillButton(
                      label: _a11yOn == true ? '查看' : '去开启',
                      small: true,
                      primary: _a11yOn != true,
                      onTap: () => _openNative('openAccessibilitySettings'),
                    ),
                  ],
                ),
              ),
              _divider(),
              _switchRow(
                icon: Icons.touch_app_outlined,
                title: '允许看屏幕和操作',
                subtitle: '读屏幕文字、截图、点按输入；密码框不读不填',
                value: p.phoneControl,
                onChanged: (v) async {
                  // 没存上就不许同步原生：以前开关弹回去、原生却
                  // 已按新值开/关，两边对不上还不告诉用户。
                  if (!await p.setPhoneControl(v)) return false;
                  try {
                    await _ch.invokeMethod('setPhoneControl', {'on': v});
                  } catch (_) {
                    // 原生没跟上：偏好也退回去，明说没改成可重试。
                    await p.setPhoneControl(!v);
                    return false;
                  }
                  return true;
                },
              ),
              _divider(),
              InkWell(
                onTap: () async {
                  if (await XiAudio.overlayAllowed()) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('悬浮窗已开，操控时会显示进度和停止按钮')));
                    }
                  } else {
                    await XiAudio.requestOverlay();
                  }
                },
                borderRadius: BorderRadius.circular(XiRadius.small),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: XiSpace.lg, vertical: XiSpace.md),
                  child: Row(children: [
                    TideIconCircle(
                        child: Icon(Icons.picture_in_picture_alt_outlined,
                            size: XiIconSize.sm, color: xi.primary)),
                    const SizedBox(width: XiSpace.md),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('操控悬浮窗',
                              style: TextStyle(
                                  fontSize: XiType.body,
                                  fontWeight: FontWeight.w500,
                                  color: xi.text)),
                          const SizedBox(height: XiSpace.xs),
                          Text('操控时悬浮显示进度，可拖动、点红色停止',
                              style: TextStyle(
                                  fontSize: XiType.caption, color: xi.muted)),
                        ])),
                    Icon(Icons.chevron_right,
                        size: XiIconSize.md, color: xi.muted),
                  ]),
                ),
              ),
              _divider(),
              InkWell(
                onTap: _editBlocklist,
                borderRadius: BorderRadius.circular(XiRadius.small),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: XiSpace.lg, vertical: XiSpace.md),
                  child: Row(
                    children: [
                      TideIconCircle(
                        child: Icon(Icons.shield_outlined,
                            size: XiIconSize.sm, color: xi.primary),
                      ),
                      const SizedBox(width: XiSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('敏感 App 名单',
                                style: TextStyle(
                                    fontSize: XiType.body,
                                    fontWeight: FontWeight.w500,
                                    color: xi.text)),
                            const SizedBox(height: XiSpace.xs),
                            Text('名单里的 App 不读、不截图、不点、不打开',
                                style: TextStyle(
                                    fontSize: XiType.caption, color: xi.muted)),
                          ],
                        ),
                      ),
                      TideCapsuleTag('$count 个', small: true),
                      Icon(Icons.chevron_right,
                          size: XiIconSize.md, color: xi.muted),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ReminderDraft {
  final String title;
  final TimeOfDay time;
  final bool repeat;
  const _ReminderDraft(this.title, this.time, this.repeat);
}

/// 加提醒子页：标签在上，先校验，时间胶囊点开选。
class _AddReminderDialog extends StatefulWidget {
  const _AddReminderDialog();

  @override
  State<_AddReminderDialog> createState() => _AddReminderDialogState();
}

class _AddReminderDialogState extends State<_AddReminderDialog> {
  final _title = TextEditingController();
  TimeOfDay _time = const TimeOfDay(hour: 8, minute: 0);
  bool _repeat = true;
  String _error = '';

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = '先写提醒什么');
      return;
    }
    Navigator.pop(context, _ReminderDraft(title, _time, _repeat));
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final hh = _time.hour.toString().padLeft(2, '0');
    final mm = _time.minute.toString().padLeft(2, '0');
    return XiDialog(
      icon: Icons.notifications_none_rounded,
      title: const Text('加一个生活提醒'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('提醒什么',
              style: TextStyle(
                  fontSize: XiType.label,
                  fontWeight: FontWeight.w600,
                  color: xi.muted)),
          const SizedBox(height: XiSpace.sm),
          TextField(
            controller: _title,
            autofocus: true,
            decoration: const InputDecoration(hintText: '比如：喝水 / 吃药 / 早点睡'),
          ),
          const SizedBox(height: XiSpace.md),
          Row(
            children: [
              Expanded(
                child: Text('时间',
                    style: TextStyle(
                        fontSize: XiType.label,
                        fontWeight: FontWeight.w600,
                        color: xi.muted)),
              ),
              TidePillButton(
                label: '$hh:$mm',
                small: true,
                primary: false,
                onTap: () async {
                  final t = await showTimePicker(
                      context: context, initialTime: _time);
                  if (t != null && mounted) setState(() => _time = t);
                },
              ),
            ],
          ),
          const SizedBox(height: XiSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text('每天重复',
                    style:
                        TextStyle(fontSize: XiType.bodySmall, color: xi.text)),
              ),
              XiSwitch(
                  value: _repeat,
                  onChanged: (v) => setState(() => _repeat = v)),
            ],
          ),
          if (_error.isNotEmpty)
            Text(_error,
                style: TextStyle(fontSize: XiType.caption, color: xi.danger)),
        ],
      ),
      actions: [
        TidePillButton(
            label: '算了', primary: false, onTap: () => Navigator.pop(context)),
        TidePillButton(label: '加上', onTap: _submit),
      ],
    );
  }
}

/// 敏感名单子页：已装应用列表点选（图标+应用名+勾选），不用再
/// 自己查包名手打。默认名单只读展示应用名，包名藏在「高级」里；
/// 高级里也能手动补没装/没查到的包名。
class _BlocklistDialog extends StatefulWidget {
  final String initial;
  const _BlocklistDialog({required this.initial});

  @override
  State<_BlocklistDialog> createState() => _BlocklistDialogState();
}

class _BlocklistDialogState extends State<_BlocklistDialog> {
  static const _ch = MethodChannel('xi/audio');

  /// 已勾选的自定义名单（小写包名）。查不到应用列表时也原样保留，
  /// 保存不会把以前选的清掉。
  late final Set<String> _selected;
  final _search = TextEditingController();
  final _manual = TextEditingController();
  List<InstalledAppInfo> _apps = const [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _advanced = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selected = customSensitiveApps(widget.initial).toSet();
    _loadApps();
  }

  @override
  void dispose() {
    _search.dispose();
    _manual.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final raw = await _ch.invokeMethod<List>('installedApps');
      if (!mounted) return;
      setState(() {
        _apps = parseInstalledApps(raw);
        _loading = false;
        _loadFailed = _apps.isEmpty;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final manual = _manual.text
        .split(RegExp(r'[\n,，]+'))
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();
    final bad = manual.where((e) => !isPackageName(e)).toList();
    if (bad.isNotEmpty) {
      setState(() => _error = '「${bad.first}」不像包名，包名长这样：com.example.app');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final list =
        customSensitiveApps([..._selected, ...manual].join(',')).join(',');
    // 没存上就明说并留在弹窗里重试，不许关掉假报保存好了；
    // 原生名单没同步上也一样，再点一次保存会重存+重同步。
    if (!await AppPrefs.I.setSensitiveApps(list)) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '没存上，名单还是原来的，再点一次保存重试';
        });
      }
      return;
    }
    try {
      await _ch.invokeMethod('setPhoneBlocklist', {'list': list});
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '存好了，但没同步到手机操控，再点一次保存重试';
        });
      }
      return;
    }
    if (mounted) Navigator.pop(context, true);
  }

  InstalledAppInfo? _appFor(String packageName) {
    final key = packageName.toLowerCase();
    for (final a in _apps) {
      if (a.key == key) return a;
    }
    return null;
  }

  Widget _appIcon(InstalledAppInfo? app, {bool locked = false}) {
    final xi = context.xi;
    final png = app?.iconPng;
    if (png != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Image.memory(png,
            width: 36,
            height: 36,
            fit: BoxFit.cover,
            // 图标字节坏了就占位，不能让一行图标把整个名单拖死
            errorBuilder: (_, __, ___) => Container(
                  width: 36,
                  height: 36,
                  color: xi.soft,
                  child: Icon(Icons.apps_rounded,
                      size: XiIconSize.md, color: xi.muted),
                )),
      );
    }
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: xi.soft,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(locked ? Icons.lock_outline_rounded : Icons.apps_rounded,
          size: XiIconSize.md, color: xi.muted),
    );
  }

  Widget _lockedRow(String pkg) {
    final xi = context.xi;
    final app = _appFor(pkg);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
      child: Row(children: [
        _appIcon(app, locked: true),
        const SizedBox(width: XiSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(sensitiveAppDisplayName(pkg, _apps),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: XiType.bodySmall, color: xi.text)),
              Text(_advanced ? pkg : '默认拦截，删不掉',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
            ],
          ),
        ),
        Icon(Icons.lock_outline_rounded, size: XiIconSize.sm, color: xi.muted),
      ]),
    );
  }

  Widget _pickRow(InstalledAppInfo app) {
    final xi = context.xi;
    final checked = _selected.contains(app.key);
    return InkWell(
      onTap: _busy
          ? null
          : () => setState(() {
                if (checked) {
                  _selected.remove(app.key);
                } else {
                  _selected.add(app.key);
                }
              }),
      borderRadius: BorderRadius.circular(XiRadius.small),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
        child: Row(children: [
          _appIcon(app),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(app.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: XiType.bodySmall, color: xi.text)),
                if (_advanced)
                  Text(app.packageName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ],
            ),
          ),
          Checkbox(
            value: checked,
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      if (v == true) {
                        _selected.add(app.key);
                      } else {
                        _selected.remove(app.key);
                      }
                    }),
          ),
        ]),
      ),
    );
  }

  /// 已选但列表里没有的（卸载了/手动加的/没查到）：明说并能取消，
  /// 保存时不会悄悄丢掉。
  Widget _missingRow(String pkg) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
      child: Row(children: [
        _appIcon(null),
        const SizedBox(width: XiSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(pkg,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: XiType.bodySmall, color: xi.text)),
              Text('手机上没找到这个应用，还在名单里',
                  style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
            ],
          ),
        ),
        Checkbox(
          value: true,
          onChanged:
              _busy ? null : (_) => setState(() => _selected.remove(pkg)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final lockedKeys = kLockedSensitiveApps.map((e) => e.toLowerCase()).toSet();
    // 默认名单不重复出现在点选列表里（它本来就拦、也勾不掉）
    final pickable = _apps.where((a) => !lockedKeys.contains(a.key)).toList();
    final visible = filterInstalledApps(pickable, _search.text)
      ..sort((a, b) {
        final sa = _selected.contains(a.key) ? 0 : 1;
        final sb = _selected.contains(b.key) ? 0 : 1;
        if (sa != sb) return sa - sb;
        return a.name.compareTo(b.name);
      });
    final q = _search.text.trim().toLowerCase();
    final missing = _selected
        .where((pkg) => _appFor(pkg) == null && (q.isEmpty || pkg.contains(q)))
        .toList()
      ..sort();
    final listHeight =
        (MediaQuery.sizeOf(context).height * 0.42).clamp(220.0, 430.0);
    return XiDialog(
      icon: Icons.shield_outlined,
      title: const Text('敏感 App 名单'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('名单里的 App 角色不会读屏、截图、点按或打开。勾上就拦，取消就不拦。',
              style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          const SizedBox(height: XiSpace.md),
          Text('默认就拦（系统和支付类，删不掉）',
              style: TextStyle(
                  fontSize: XiType.label,
                  fontWeight: FontWeight.w600,
                  color: xi.text)),
          for (final pkg in kLockedSensitiveApps) _lockedRow(pkg),
          const SizedBox(height: XiSpace.md),
          Row(children: [
            Expanded(
              child: Text('你自己加的（已选 ${_selected.length} 个）',
                  style: TextStyle(
                      fontSize: XiType.label,
                      fontWeight: FontWeight.w600,
                      color: xi.text)),
            ),
            TextButton(
              onPressed: () => setState(() => _advanced = !_advanced),
              child: Text(_advanced ? '收起高级' : '高级'),
            ),
          ]),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: '搜应用名',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
          const SizedBox(height: XiSpace.sm),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: XiSpace.lg),
              child: Row(children: [
                const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: XiSpace.md),
                Text('正在看手机上装了哪些应用…',
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
              ]),
            )
          else if (_loadFailed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: XiSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('没查到应用列表，以前选的还在；可以重试，或在高级里手动加包名。',
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                  const SizedBox(height: XiSpace.sm),
                  TidePillButton(label: '重新查一次', small: true, onTap: _loadApps),
                ],
              ),
            )
          else
            SizedBox(
              height: listHeight,
              child: visible.isEmpty && missing.isEmpty
                  ? Center(
                      child: Text('没找到这个应用',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                    )
                  : ListView.builder(
                      itemCount: visible.length + missing.length,
                      itemBuilder: (_, i) => i < missing.length
                          ? _missingRow(missing[i])
                          : _pickRow(visible[i - missing.length]),
                    ),
            ),
          if (_advanced) ...[
            const SizedBox(height: XiSpace.md),
            Text('手动加包名（每行一个，列表里没有的也能加）',
                style: TextStyle(
                    fontSize: XiType.label,
                    fontWeight: FontWeight.w600,
                    color: xi.text)),
            const SizedBox(height: XiSpace.xs),
            TextField(
              controller: _manual,
              maxLines: 3,
              decoration: const InputDecoration(hintText: 'com.example.bank'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: XiSpace.sm),
            Text(_error!,
                style: TextStyle(fontSize: XiType.label, color: xi.danger)),
          ],
        ],
      ),
      actions: [
        TidePillButton(
            label: '算了',
            primary: false,
            onTap: _busy ? null : () => Navigator.pop(context, false)),
        TidePillButton(
            label: _busy ? '存着…' : '保存', onTap: _busy ? null : _save),
      ],
    );
  }
}
