import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import '../widgets/tide.dart';
import 'characters_page.dart' show CharacterAvatar;

/// 一次语音聊天的会话状态，独立于页面活着：
/// 点「收起」只是把页面最小化成悬浮小条，订阅/计时/朗读都继续，
/// 点小条回来还是同一通；只有点「结束」才真挂断释放。
/// 以前收起和结束都是 pop，收起等于挂断，回来要重连、计时清零。
class VoiceCallSession extends ChangeNotifier {
  VoiceCallSession._() {
    _speaker = AppPrefs.I.callHandsFree;
    if (_speaker) XiAudio.setSpeaker(true);
    boot();
  }

  static VoiceCallSession? _current;
  static OverlayEntry? _miniEntry;

  /// 打开语音聊天：已有进行中的会话就回到那一通，不新开一通。
  static void open(BuildContext context) {
    final session = _current ??= VoiceCallSession._();
    // 先拿 Navigator：小条一撤，它的 context 就失效了
    final nav = Navigator.of(context);
    _removeMini();
    nav.push(
      MaterialPageRoute(builder: (_) => VoiceCallPage(session: session)),
    );
  }

  /// 最小化：页面退出，悬浮小条留着（头像+计时+展开+结束）。
  static void minimize(BuildContext context) {
    final session = _current;
    if (session == null) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    Navigator.of(context).pop();
    _removeMini();
    _miniEntry = OverlayEntry(
      builder: (ctx) => _VoiceCallMiniBar(
        session: session,
        onExpand: () => open(ctx),
        onEnd: end,
      ),
    );
    overlay.insert(_miniEntry!);
  }

  /// 真挂断：释放会话并撤掉小条。
  static void end() {
    _removeMini();
    _current?.dispose();
    _current = null;
  }

  static void _removeMini() {
    _miniEntry?.remove();
    _miniEntry = null;
  }

  StreamSubscription<Map<String, dynamic>>? _sub;
  final Set<String> _known = {};
  bool recording = false;
  bool thinking = false;
  late bool _speaker;
  bool get speaker => _speaker;
  bool muted = false;
  int _speakGen = 0; // 静音/挂断后作废在途合成，回来也不许再播
  int seconds = 0;
  DateTime? _callStartedAt;
  ForegroundPoller? _timer;
  bool ready = false;
  bool bootFailed = false;
  String lastText = '';
  // 已识别但没发出去的文字：发送失败不丢，留着可重发
  String pendingHeard = '';
  bool heardSending = false;
  bool _disposed = false;

  /// 提示通道：页面在时页面弹，小条在时小条弹；都没在就丢弃，
  /// 不拿已卸载的 context 弹。
  void Function(String msg, {bool openSettings})? onNotice;

  void _notice(String msg, {bool openSettings = false}) =>
      onNotice?.call(msg, openSettings: openSettings);

  void _set(void Function() fn) {
    if (_disposed) return;
    fn();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _speakGen++;
    _timer?.dispose();
    _sub?.cancel();
    XiAudio.stop();
    XiAudio.setSpeaker(false);
    super.dispose();
  }

  Future<void> boot() async {
    _set(() {
      ready = false;
      bootFailed = false;
    });
    await XiAutoLogin.ensure();
    if (_disposed) return;
    if (!XiApi.I.loggedIn) {
      _set(() => bootFailed = true);
      return;
    }
    try {
      final hist = await XiApi.I.history(limit: 30);
      for (final m in hist) {
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) _known.add(id);
      }
    } catch (_) {
      _set(() => bootFailed = true);
      return;
    }
    if (_disposed) return;
    _sub?.cancel();
    _sub = XiApi.I.events().listen(_onEvent);
    _set(() => ready = true);
    _timer?.dispose();
    // 计时按真实时间算：最小化/切后台暂停刷新，回来立刻补上，
    // 通话秒数不因为收起而清零或少算。
    _callStartedAt = DateTime.now().subtract(Duration(seconds: seconds));
    _timer = ForegroundPoller(
        interval: const Duration(seconds: 1),
        onTick: () {
          if (!_disposed && ready && _callStartedAt != null) {
            _set(() =>
                seconds = DateTime.now().difference(_callStartedAt!).inSeconds);
          }
        })
      ..start();
  }

  void _onEvent(Map<String, dynamic> ev) {
    if (_disposed) return;
    final type = ev['type'];
    if (type == 'status') {
      final s = (ev['status'] ?? 'idle').toString();
      final was = thinking;
      _set(() => thinking = s == 'thinking');
      if (!was && thinking && AppPrefs.I.callThinkTone) {
        XiAudio.playEffect('call');
      }
      return;
    }
    if (type != 'update' && type != 'message') return;
    final m = ev['message'];
    if (m is! Map || m['live'] == true) return;
    final id = (m['id'] ?? '').toString();
    final role = (m['role'] ?? '').toString();
    final text = (m['text'] ?? '').toString();
    if (id.isEmpty || _known.contains(id)) return;
    _known.add(id);
    if (role != 'assistant' || text.trim().isEmpty) return;
    _set(() => lastText = text);
    _speak(id);
  }

  Future<void> _speak(String id) async {
    if (muted) return;
    final gen = ++_speakGen;
    if (!AppPrefs.I.callAutoRead) return;
    String speakText = lastText;
    if (AppPrefs.I.callSpeakShort) {
      // 口语回答：只读开头两句，别把长回复整段念完
      final m = RegExp(r'[。！？!?\n]').allMatches(speakText).toList();
      if (m.length > 1) speakText = speakText.substring(0, m[1].end);
    }
    if (AppPrefs.I.systemTts) {
      // 语速用保存的设置；静音/插话走 XiAudio.stop()，系统 TTS 一并停
      if (speakText.trim().isNotEmpty && !muted && gen == _speakGen) {
        await XiAudio.speakSystem(speakText);
      }
      return;
    }
    try {
      final j = await XiApi.I.tts(id,
          mode: AppPrefs.I.ttsMode == 'system' ? 'deepseek' : AppPrefs.I.ttsMode,
          voice: customVoiceName(CharacterStore.I.profile.voiceId));
      final att = j['attachment'];
      final attId = att is Map ? (att['id'] ?? '').toString() : '';
      if (attId.isEmpty) return;
      // 合成期间按了静音/已挂断：这段不许再播出来
      if (muted || gen != _speakGen || _disposed) return;
      await XiAudio.play(
        '${XiApi.base}/api/att?id=$attId',
        cookie: XiApi.I.cookie,
      );
    } catch (_) {
      // 合成没成（DeepSeek 插件不在等）落手机自带声音，
      // 以前静默吞掉，通话里就是她突然不说话了。
      if (!muted && gen == _speakGen && speakText.trim().isNotEmpty) {
        await XiAudio.speakSystem(speakText);
      }
    }
  }

  void toggleMuted() {
    _set(() => muted = !muted);
    if (muted) {
      _speakGen++; // 在途合成作废
      XiAudio.stop(); // 正在念的立刻停（音频+系统TTS）
    }
  }

  void toggleSpeaker() {
    _set(() => _speaker = !_speaker);
    XiAudio.setSpeaker(_speaker);
  }

  Future<void> startRec() async {
    if (recording || !ready) return;
    if (AppPrefs.I.callBargeIn) {
      _speakGen++; // 插话作废在途朗读，合成回来也不播
      XiAudio.stop();
    }
    _set(() => recording = true);
    XiAudio.startSpeech(
        lang: AppPrefs.I.asrLang.isEmpty ? 'zh-CN' : AppPrefs.I.asrLang);
    final ok = await XiAudio.startRecord();
    if (!ok && !_disposed) {
      _set(() => recording = false);
      _notice('麦克风没允许，说不了话', openSettings: true);
    }
  }

  Future<void> stopRec() async {
    if (!recording) return;
    _set(() => recording = false);
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) {
        _notice('没录上，按住多说一会儿');
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 2000) {
        _notice('太短了，按住多说一会儿');
        return;
      }
      String? nativeText;
      try {
        nativeText = await XiAudio.stopSpeech()
            .timeout(const Duration(seconds: 4), onTimeout: () => null);
      } catch (_) {}
      final String text;
      try {
        if (nativeText != null && nativeText.isNotEmpty) {
          text = nativeText;
        } else {
          final dataUrl = 'data:audio/wav;base64,${base64Encode(bytes)}';
          final am = AppPrefs.I.asrMode;
          text = (await XiApi.I.asr(
            dataUrl,
            mode: am == 'auto' ? null : am,
            lang: AppPrefs.I.asrLang,
          ))
              .trim();
        }
      } catch (e) {
        // 识别失败和发送失败分开说；之前没发出去的文字还留着
        _notice('没听清，识别没成${pendingHeard.isEmpty ? '' : '。之前那句还在下面，可以重发'}');
        return;
      }
      if (_disposed) return;
      if (text.isEmpty) {
        _notice('没听清，再说一次');
        return;
      }
      // 先把识别文字留住再发：发送失败不丢稿，下面可一键重发
      _set(() => pendingHeard = text);
      await sendHeard();
    } catch (e) {
      _notice('没录上，再说一次');
    }
  }

  Future<void> sendHeard() async {
    final text = pendingHeard.trim();
    if (text.isEmpty || heardSending) return;
    _set(() => heardSending = true);
    try {
      await XiApi.I.send(text);
      _set(() => pendingHeard = '');
    } catch (_) {
      _notice('听清了但没发出去，文字留着了，点重发');
    } finally {
      _set(() => heardSending = false);
    }
  }

  String get mmss =>
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';

  String get statusLabel => bootFailed
      ? '还没连上'
      : (!ready
          ? '正在连接…'
          : (recording
              ? '正在听…'
              : (thinking ? '对方正在回你…' : '语音聊天中 $mmss')));
}

/// 最小化后的悬浮小条：盖在聊天上面，点条身回通话页，
/// 右边红钮真挂断。计时/状态跟会话实时走。
class _VoiceCallMiniBar extends StatefulWidget {
  final VoiceCallSession session;
  final VoidCallback onExpand;
  final VoidCallback onEnd;
  const _VoiceCallMiniBar(
      {required this.session, required this.onExpand, required this.onEnd});

  @override
  State<_VoiceCallMiniBar> createState() => _VoiceCallMiniBarState();
}

class _VoiceCallMiniBarState extends State<_VoiceCallMiniBar> {
  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    widget.session.onNotice = _notice;
  }

  @override
  void dispose() {
    widget.session.removeListener(_refresh);
    if (widget.session.onNotice == _notice) widget.session.onNotice = null;
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _notice(String msg, {bool openSettings = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      action: openSettings
          ? SnackBarAction(label: '去设置', onPressed: XiAudio.openAppSettings)
          : null,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final s = widget.session;
    final ch = CharacterStore.I.profile;
    return Positioned(
      left: 12,
      right: 12,
      bottom: MediaQuery.of(context).padding.bottom + 12,
      child: Material(
        color: Colors.transparent,
        child: GestureDetector(
          onTap: widget.onExpand,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(
              color: xiOverlaySurface(
                  Theme.of(context).brightness == Brightness.dark),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                  color: XiBrand.cyan.withValues(alpha: 0.55), width: 1.2),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 6)),
              ],
            ),
            child: Row(children: [
              CharacterAvatar(character: ch, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ch.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: xi.text)),
                      Text(s.statusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ]),
              ),
              IconButton(
                tooltip: tr('回到语音聊天'),
                visualDensity: VisualDensity.compact,
                onPressed: widget.onExpand,
                icon: Icon(Icons.keyboard_arrow_up_rounded,
                    color: xi.primary, size: 22),
              ),
              IconButton(
                tooltip: tr('结束语音聊天'),
                visualDensity: VisualDensity.compact,
                onPressed: widget.onEnd,
                icon: Icon(Icons.call_end_rounded, color: xi.danger, size: 20),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 语音聊天（不是电话通话）：按住说话 → 识别发送 → 角色回复后朗读。
class VoiceCallPage extends StatefulWidget {
  /// 会话由 [VoiceCallSession.open] 传入并跨最小化存活；
  /// 直接构造（测试/旧入口）时自建一通，页面卸载即挂断。
  final VoiceCallSession? session;
  const VoiceCallPage({super.key, this.session});

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage> {
  late final VoiceCallSession _s;
  late final bool _ownSession;

  @override
  void initState() {
    super.initState();
    _ownSession = widget.session == null;
    _s = widget.session ?? VoiceCallSession._();
    _s.addListener(_refresh);
    _s.onNotice = _notice;
  }

  @override
  void dispose() {
    _s.removeListener(_refresh);
    if (_s.onNotice == _notice) _s.onNotice = null;
    if (_ownSession) _s.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _notice(String msg, {bool openSettings = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      action: openSettings
          ? SnackBarAction(label: '去设置', onPressed: XiAudio.openAppSettings)
          : null,
    ));
  }

  void _end() {
    if (_ownSession) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pop();
      VoiceCallSession.end();
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    final s = _s;
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: tr('收起，通话继续'),
                    onPressed: _ownSession
                        ? () => Navigator.of(context).pop()
                        : () => VoiceCallSession.minimize(context),
                    icon: Icon(Icons.keyboard_arrow_down_rounded,
                        color: xi.muted, size: 26),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: s.toggleMuted,
                    child: TideCapsuleTag(s.muted ? '已静音' : '朗读开',
                        icon: s.muted
                            ? Icons.voice_over_off_rounded
                            : Icons.record_voice_over_rounded),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: XiBrand.primaryGradA.withValues(alpha: 0.55),
                      width: 1.4),
                  boxShadow: [
                    BoxShadow(
                        color: xi.primary.withValues(alpha: 0.35),
                        blurRadius: 32,
                        offset: const Offset(0, 10)),
                  ],
                ),
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: xi.line, width: 0.8),
                  ),
                  child: CharacterAvatar(character: ch, size: 116),
                ),
              ),
              const SizedBox(height: 18),
              Text(ch.name,
                  style: TextStyle(
                      fontSize: XiType.pageTitle - 2,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
              const SizedBox(height: 8),
              TideCapsuleTag(
                s.statusLabel,
                icon: s.bootFailed
                    ? Icons.cloud_off_outlined
                    : (s.ready
                        ? Icons.check_circle_outline_rounded
                        : Icons.hourglass_empty_rounded),
              ),
              if (s.bootFailed) ...[
                const SizedBox(height: XiSpace.md),
                TidePillButton(
                    label: '重试连接', primary: false, small: true, onTap: s.boot),
              ],
              const SizedBox(height: 20),
              // 声波条只反映真实状态：录音/思考时亮起，静默时压暗，
              // 不假装在听/在说
              Semantics(
                label: s.recording
                    ? '正在听你说话'
                    : s.thinking
                        ? '正在想怎么回'
                        : '安静中',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    for (final h in const [
                      10.0, 18.0, 28.0, 38.0, 26.0, 42.0, 30.0, 18.0,
                      34.0, 22.0, 40.0, 28.0, 16.0, 24.0, 12.0
                    ])
                      Container(
                        width: 3.5,
                        height: (s.recording || s.thinking) ? h : h * 0.35,
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        decoration: BoxDecoration(
                          color: (s.recording || s.thinking)
                              ? XiBrand.primaryGradA
                              : xi.muted.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              if (s.lastText.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      color: xi.surface,
                      borderRadius: BorderRadius.circular(XiRadius.card),
                      border: Border.all(color: xi.line, width: 1)),
                  child: Text(s.lastText,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: XiType.bodySmall, color: xi.text)),
                ),
              if (s.pendingHeard.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      color: xi.surface,
                      borderRadius: BorderRadius.circular(XiRadius.card),
                      border: Border.all(color: xi.danger, width: 1)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('你刚说的：${s.pendingHeard}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: XiType.bodySmall, color: xi.text)),
                      const SizedBox(height: 6),
                      Text('还没发出去，文字留着了',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                      const SizedBox(height: 8),
                      TidePillButton(
                          label: s.heardSending ? '重发中…' : '重发这句',
                          primary: false,
                          small: true,
                          onTap: s.heardSending ? null : s.sendHeard),
                    ],
                  ),
                ),
              ],
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _labeled(
                    context,
                    s.speaker ? '免提开' : '免提',
                    _roundBtn(
                      context,
                      icon: s.speaker
                          ? Icons.volume_up_rounded
                          : Icons.volume_down_rounded,
                      color: s.speaker ? xi.primary : xi.muted,
                      onTap: s.toggleSpeaker,
                    ),
                  ),
                  const SizedBox(width: 28),
                  _labeled(
                    context,
                    s.recording ? '松开发送' : (s.ready ? '按住说话' : '连上后说话'),
                    Opacity(
                      opacity: s.ready ? 1 : 0.45,
                      child: GestureDetector(
                        onLongPressStart: (_) => s.startRec(),
                        onLongPressEnd: (_) => s.stopRec(),
                        child: AnimatedContainer(
                          duration: AppPrefs.I.reduceMotion
                              ? Duration.zero
                              : XiMotion.base,
                          width: s.recording ? 84 : 76,
                          height: s.recording ? 84 : 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(colors: [
                              XiBrand.primaryGradA,
                              XiBrand.primaryGradB
                            ]),
                            boxShadow: [
                              BoxShadow(
                                  color: xi.primary.withValues(
                                      alpha: s.recording ? 0.55 : 0.3),
                                  blurRadius: s.recording ? 36 : 24,
                                  offset: const Offset(0, 8)),
                            ],
                          ),
                          child: Icon(Icons.mic_rounded,
                              color: xi.onMine, size: 26),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 28),
                  _labeled(
                    context,
                    '结束',
                    _roundBtn(
                      context,
                      icon: Icons.call_end_rounded,
                      color: xi.danger,
                      onTap: _end,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _labeled(BuildContext context, String label, Widget child) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      child,
      const SizedBox(height: XiSpace.sm),
      Text(label,
          style: TextStyle(fontSize: XiType.caption, color: context.xi.muted)),
    ]);
  }

  Widget _roundBtn(BuildContext context,
      {required IconData icon,
      required Color color,
      required VoidCallback onTap}) {
    final xi = context.xi;
    final danger = color == XiBrand.dangerDeep || color == xi.danger;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: danger ? xi.danger : xi.surface,
          border: danger
              ? null
              : Border.all(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? XiBrand.glassBorder
                      : XiBrand.glassBorderLight,
                  width: 1),
        ),
        child: Icon(icon,
            color: danger ? Colors.white : color, size: XiIconSize.xl),
      ),
    );
  }
}
