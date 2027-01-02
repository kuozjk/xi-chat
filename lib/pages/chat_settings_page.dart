import '../widgets/tr_text.dart';
import '../api/engine_status.dart';
import '../api/key_status.dart';
import '../api/xi_api.dart';
import '../chat/context_status.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../life/proactive_cache.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';
import '../widgets/tide.dart';
import 'life_assistant_page.dart';
import 'model_page.dart';
import 'notification_page.dart';
import 'voice_page.dart';

/// 聊天设置：主动找你 / 怎么发 / 回复样子 / 提醒勿扰。
/// 权限归「权限」、记忆归角色，这里不重复放。
/// 每项都接真实开关或真实页面，不放假开关。
class ChatSettingsPage extends StatefulWidget {
  const ChatSettingsPage({super.key});
  @override
  State<ChatSettingsPage> createState() => _ChatSettingsPageState();
}

class _ChatSettingsPageState extends State<ChatSettingsPage> {
  bool? _proactive;
  Map<String, dynamic>? _proactiveCfg;
  bool _busy = false;
  final _gate = LoadGate();
  bool _loadFailed = false;
  String _loadError = '';
  bool _proactiveStale = true; // 显示本机缓存、后台对齐中
  final _staleRetry = StaleRetry();
  Map<String, dynamic>? _ctxStatus;
  bool _ctxBusy = false;

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngine);
    KeyStatus.I.addListener(_onEngine);
    _init();
  }

  void _onEngine() {
    if (EngineStatus.I.isConnected && (_proactive == null || _proactiveStale)) {
      _load();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngine);
    KeyStatus.I.removeListener(_onEngine);
    super.dispose();
  }

  /// 进门即时显示本机上次确认的主动状态，后台再对齐；
  /// 以前等 ensure+请求两段串行，点开长时间不知道开没开。
  Future<void> _init() async {
    final cached = await ProactiveCache.load();
    if (mounted && cached != null && _proactive == null) {
      setState(() {
        _proactive = cached['on'] == true;
        _proactiveCfg = cached;
        _proactiveStale = true;
      });
    }
    await _load();
  }

  Future<void> _loadContext() async {
    try {
      final st = await XiApi.I.compactStatus(force: true);
      if (mounted) setState(() => _ctxStatus = st);
    } catch (_) {
      // 拉不到就显示「还没拉到」，不编数字、不挡其他设置
      if (mounted) setState(() => _ctxStatus = null);
    }
  }

  Future<void> _load({bool force = false}) =>
      _gate.run((gen, f) => _loadInner(gen, f), force: force);

  Future<void> _loadInner(int gen, bool force) async {
    _loadContext();
    KeyStatus.I.refresh();
    try {
      if (!EngineStatus.I.isConnected) await XiAutoLogin.ensure();
      final j = await XiApi.I.proactive(force: force);
      final p = j['proactive'];
      if (mounted && _gate.isCurrent(gen)) {
        setState(() {
          _proactive = p is Map && p['on'] == true;
          _proactiveCfg = p is Map ? Map<String, dynamic>.from(p) : null;
          _loadFailed = false;
          _loadError = '';
          _proactiveStale = p is! Map;
        });
        if (p is Map) {
          ProactiveCache.save(Map<String, dynamic>.from(p));
        }
        // 引擎还在后台建/删提醒：过几秒再对一次，不用用户手动刷新。
        if (p is Map && p['applying'] == true) {
          Future.delayed(const Duration(seconds: 4), () {
            if (mounted) _load();
          });
        }
      }
    } catch (e) {
      if (mounted && _gate.isCurrent(gen)) {
        setState(() {
          _loadFailed = true;
          _loadError = _err(e);
          _proactiveStale = true;
        });
      }
    } finally {
      // 在途失败而引擎已连上：本代自动重试一次
      if (mounted && _proactiveStale && _staleRetry.claim()) _load(force: true);
    }
  }

  /// 实际条数/时段以引擎任务为准，不写死「早中晚各一次」。
  String get _proactiveSchedule {
    final cfg = _proactiveCfg;
    if (cfg == null) return '开着，条数在「关心我的日常」里调';
    if (cfg['tasksKnown'] == false || cfg['tasks'] is! num) {
      return '开着，正在确认每天几条';
    }
    final n = (cfg['tasks'] as num).toInt();
    final labels = (cfg['taskLabels'] as List? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join('、');
    if (n == 0) return '开着，任务还没建好，下次打开会自动重试';
    return '每天 $n 条${labels.isEmpty ? '' : '（$labels）'}；程度和条数在「关心我的日常」里调';
  }

  String _err(Object e) => e is XiApiException
      ? e.message
      : e.toString().replaceFirst('Exception: ', '');

  /// 哪儿不行写哪儿：引擎和钥匙分开说，不混成「引擎未连上」。
  String get _blockedReason {
    if (KeyStatus.I.isMissing) {
      return EngineStatus.I.isConnected
          ? '引擎已连上，但还没填钥匙——填了主动找你才能发出来'
          : '还没填钥匙——填了主动找你才能发出来';
    }
    if (EngineStatus.I.isOffline) {
      return '引擎还没连上${EngineStatus.I.reason.isEmpty ? '' : '（${EngineStatus.I.reason}）'}，连上就能改';
    }
    if (_loadFailed && _loadError.isNotEmpty) {
      return EngineStatus.I.isConnected
          ? '聊天是连着的，只是主动状态没拉到：$_loadError'
          : '主动状态没拉到：$_loadError';
    }
    return '正在确认状态，稍等一下再点';
  }

  void _snackBlocked() {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(
      content: Text(_blockedReason),
      action: KeyStatus.I.isMissing
          ? SnackBarAction(
              label: '去填钥匙',
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const ModelPage()))
                  .then((_) => _load(force: true)))
          : SnackBarAction(label: '重试', onPressed: _tapProactive),
    ));
  }

  Future<void> _tapProactive() async {
    if (_busy) return;
    // 还不知道真假：先重试一次，再按真实原因说话，不装没反应、
    // 也不把钥匙的问题说成引擎的问题。
    if (_proactive == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('正在确认引擎和钥匙状态…')));
      await _load();
      if (!mounted) return;
      if (_proactive == null) {
        _snackBlocked();
        return;
      }
    }
    final v = !_proactive!;
    // 开主动找你但没钥匙：开了也发不出来，先说清差在哪。
    if (v && KeyStatus.I.isMissing) {
      _snackBlocked();
      return;
    }
    // 点下立刻翻转给反馈，引擎确认在后台走；以前等接口回来
    // （最长二十多秒）开关才动，中间还禁用，看着像没反应。
    // 失败/引擎回的值对不上再退回并明说，不假报。
    final before = _proactive;
    setState(() {
      _busy = true;
      _proactive = v;
    });
    try {
      final tz = await XiAudio.deviceTimeZone();
      final j = await XiApi.I
          .setProactiveCfg({'on': v, if (tz.isNotEmpty) 'timeZone': tz});
      final p = j['proactive'];
      if (mounted) {
        final on = p is Map && p['on'] == true;
        setState(() {
          _proactive = on;
          if (p is Map) _proactiveCfg = Map<String, dynamic>.from(p);
          _proactiveStale = p is! Map;
        });
        if (p is Map) {
          ProactiveCache.save(Map<String, dynamic>.from(p));
        }
        if (on != v) {
          // 引擎回的开关对不上：开关退回引擎确认的值，不假报成功，给重试。
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(v ? '还没打开，引擎没确认，点重试再试一次' : '还没关掉，引擎没确认，点重试再试一次'),
            action: SnackBarAction(label: '重试', onPressed: _tapProactive),
          ));
        } else if (p is Map && p['applying'] == true) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(v ? '正在打开，提醒建好就开始主动找你' : '正在关掉，提醒删完就不再打扰')));
          Future.delayed(const Duration(seconds: 4), () {
            if (mounted) _load();
          });
        } else {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(v ? '开了，$_proactiveSchedule' : '关了，不再主动打扰')));
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _proactive = before);
        // 分清：聊天连着时是这一步接口失败，不说引擎没连上。
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(EngineStatus.I.isConnected
              ? '聊天是连着的，只是这一步没改成：${_err(e)}'
              : EngineStatus.I.isOffline
                  ? '没改成，引擎还没连上：${_err(e)}'
                  : '没改成：${_err(e)}'),
          action: SnackBarAction(label: '重试', onPressed: _tapProactive),
        ));
        // 超时也可能引擎后台已经改了：重新拉一次真实状态对齐开关。
        _load();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _ic(BuildContext c, IconData i) =>
      TideIconCircle(child: Icon(i, size: XiIconSize.sm, color: c.xi.primary));
  Widget _line(BuildContext c) =>
      Divider(height: 1, color: c.xi.line, indent: 58, endIndent: 14);

  Widget _sw(BuildContext c, IconData i, String t, String s, bool v,
      Future<bool> Function(bool) f) {
    // 保存失败明说+可重试，不让开关自己弹回去装没事。
    final toggle = prefToggle(c, f, what: t);
    return TideListTile(
      leading: _ic(c, i),
      title: t,
      subtitle: s,
      showChevron: false,
      trailing: XiSwitch(value: v, onChanged: toggle),
      onTap: () => toggle(!v),
    );
  }

  Widget _nav(BuildContext c, IconData i, String t, String s, Widget page) =>
      TideListTile(
        leading: _ic(c, i),
        title: t,
        subtitle: s,
        onTap: () => Navigator.of(c)
            .push(MaterialPageRoute(builder: (_) => page))
            .then((_) => _load()),
      );

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('聊天设置')),
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: AppPrefs.I,
          builder: (_, __) {
            final p = AppPrefs.I;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                TideSectionTitle('主动找你',
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    TideListTile(
                      leading: _ic(context, Icons.waving_hand_outlined),
                      title: '主动找你',
                      subtitle: _busy
                          ? '正在和引擎确认，马上就好'
                          : _proactive != null && _proactiveStale
                              ? '这是本机上次的状态，正在和引擎对齐'
                          : _proactive == null
                              ? _blockedReason
                              : KeyStatus.I.isMissing
                                  ? '引擎已连上，但还没填钥匙——填了才能主动找你'
                                  : _proactive!
                                      ? _proactiveSchedule
                                      : '关着，不打扰；打开后按「关心我的日常」里的程度和条数来',
                      showChevron: false,
                      trailing: XiSwitch(
                          value: _proactive == true,
                          onChanged: (_) => _tapProactive()),
                      onTap: _tapProactive,
                    ),
                    _line(context),
                    _nav(context, Icons.favorite_border_rounded, '关心我的日常',
                        '关心程度、生活提醒、感知与手机操控（默认关）', const LifeAssistantPage()),
                  ]),
                ),
                TideSectionTitle('怎么发消息',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    _sw(
                        context,
                        Icons.mic_none_rounded,
                        '我发语音条',
                        '说话时直接发录音，不转成文字',
                        p.voiceAsMessage,
                        p.setVoiceAsMessage),
                    _line(context),
                    _sw(context, Icons.touch_app_outlined, '拍一拍',
                        '双击聊天里对方的头像拍一拍', p.patEnabled, p.setPatEnabled),
                  ]),
                ),
                TideSectionTitle('回复的样子',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    _sw(
                        context,
                        Icons.view_agenda_outlined,
                        '分条显示',
                        '长回复拆成几条慢慢发；关掉就整段显示',
                        p.splitReplies,
                        p.setSplitReplies),
                    _line(context),
                    _sw(
                        context,
                        Icons.graphic_eq_rounded,
                        '回复语音条',
                        p.ttsMode == 'system'
                            ? '角色回复带一条语音；先去语音里选一个声音（手机自带声音做不了语音条）'
                            : '角色回复带一条真语音条，点一下听，不用点朗读',
                        p.replyVoice,
                        p.setReplyVoice),
                    _line(context),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      child: Row(children: [
                        _ic(context, Icons.speed_rounded),
                        const SizedBox(width: XiSpace.md),
                        Expanded(
                            child: Text('回复节奏',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: XiType.body,
                                    fontWeight: FontWeight.w500,
                                    color: xi.text))),
                        Flexible(
                          child: Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final (label, v) in [
                                ('快', 0.6),
                                ('标准', 1.0),
                                ('慢', 1.4)
                              ])
                                ChoiceChip(
                                  label: Text(label,
                                      style: const TextStyle(
                                          fontSize: XiType.label)),
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  showCheckmark: false,
                                  selected: (p.replyPace - v).abs() < 0.01,
                                  onSelected: (_) => savePrefOrTell(
                                      context, () => p.setReplyPace(v),
                                      what: '回复节奏'),
                                ),
                            ],
                          ),
                        ),
                      ]),
                    ),
                    _line(context),
                    _nav(context, Icons.record_voice_over_outlined, '声音',
                        '声音只在这里改：选声音、试听、自定义声音', const VoicePage()),
                  ]),
                ),
                TideSectionTitle('上下文与用量',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ContextStatusView(status: _ctxStatus),
                      const SizedBox(height: 8),
                      Text('自动压缩档位（发送前超阈值先压，失败照常发）：',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                      const SizedBox(height: 6),
                      TokenModeChips(
                        value: p.tokenMode,
                        onChanged: (mode) async {
                          await savePrefOrTell(
                              context,
                              () => applyTokenMode(mode,
                                  syncEngine: (m) async =>
                                      XiApi.I.setTokenMode(m)),
                              what: '自动压缩档位');
                          await _loadContext();
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(children: [
                        FilledButton(
                          onPressed: _ctxBusy ||
                                  _ctxStatus?['available'] != true
                              ? null
                              : () async {
                                  setState(() => _ctxBusy = true);
                                  final messenger =
                                      ScaffoldMessenger.of(context);
                                  try {
                                    final j = await XiApi.I.compact();
                                    if (mounted) {
                                      setState(() => _ctxStatus = j);
                                      messenger.showSnackBar(SnackBar(
                                          content: Text((j['message'] ?? '好了')
                                              .toString())));
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      messenger.showSnackBar(SnackBar(
                                          content: Text('压缩没成：${_err(e)}')));
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(() => _ctxBusy = false);
                                    }
                                  }
                                },
                          child: Text(_ctxBusy ? '压缩中…' : '立即压缩'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                            onPressed: _loadContext, child: const Text('刷新用量')),
                      ]),
                    ],
                  ),
                ),
                TideSectionTitle('提醒与勿扰',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: _nav(
                      context,
                      Icons.notifications_none_rounded,
                      '提醒与勿扰',
                      p.dndOn
                          ? '免打扰中；新消息、需要你点头、生活提醒都在里面调'
                          : p.notifyNew
                              ? '新消息提醒开着；三类提醒和免打扰时段都在里面调'
                              : '新消息提醒关着；三类提醒和免打扰时段都在里面调',
                      const NotificationPage()),
                ),
              ],
            );
          },
        ),
      ),
    ));
  }
}
