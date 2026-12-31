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
import '../widgets/tide.dart';

/// 语音聊天（不是电话通话）：按住说话 → 识别发送 → 角色回复后朗读。
class VoiceCallPage extends StatefulWidget {
  const VoiceCallPage({super.key});

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  final Set<String> _known = {};
  bool _recording = false;
  bool _thinking = false;
  bool _speaker = AppPrefs.I.callHandsFree;
  bool _muted = false;
  int _speakGen = 0; // 静音/挂断后作废在途合成，回来也不许再播
  int _seconds = 0;
  Timer? _timer;
  bool _ready = false;
  bool _bootFailed = false;
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    // 默认免提要真生效：进来就按设置切外放，不只是图标变样
    if (_speaker) XiAudio.setSpeaker(true);
    _boot();
  }

  @override
  void dispose() {
    _speakGen++;
    _timer?.cancel();
    _sub?.cancel();
    XiAudio.stop();
    XiAudio.setSpeaker(false);
    super.dispose();
  }

  Future<void> _boot() async {
    if (mounted) {
      setState(() {
        _ready = false;
        _bootFailed = false;
      });
    }
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      setState(() => _bootFailed = true);
      return;
    }
    try {
      final hist = await XiApi.I.history(limit: 30);
      for (final m in hist) {
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) _known.add(id);
      }
    } catch (_) {
      if (mounted) setState(() => _bootFailed = true);
      return;
    }
    if (!mounted) return;
    _sub?.cancel();
    _sub = XiApi.I.events().listen(_onEvent);
    setState(() => _ready = true);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _ready) setState(() => _seconds++);
    });
  }

  void _onEvent(Map<String, dynamic> ev) {
    if (!mounted) return;
    final type = ev['type'];
    if (type == 'status') {
      final s = (ev['status'] ?? 'idle').toString();
      final was = _thinking;
      setState(() => _thinking = s == 'thinking');
      if (!was && _thinking && AppPrefs.I.callThinkTone) {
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
    setState(() => _lastText = text);
    _speak(id);
  }

  Future<void> _speak(String id) async {
    if (_muted) return;
    final gen = ++_speakGen;
    if (!AppPrefs.I.callAutoRead) return;
    String speakText = _lastText;
    if (AppPrefs.I.callSpeakShort) {
      // 口语回答：只读开头两句，别把长回复整段念完
      final m = RegExp(r'[。！？!?\n]').allMatches(speakText).toList();
      if (m.length > 1) speakText = speakText.substring(0, m[1].end);
    }
    if (AppPrefs.I.systemTts) {
      // 语速用保存的设置；静音/插话走 XiAudio.stop()，系统 TTS 一并停
      if (speakText.trim().isNotEmpty && !_muted && gen == _speakGen) {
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
      // 合成期间按了静音/已离开：这段不许再播出来
      if (_muted || gen != _speakGen || !mounted) return;
      await XiAudio.play(
        '${XiApi.base}/api/att?id=$attId',
        cookie: XiApi.I.cookie,
      );
    } catch (_) {}
  }

  Future<void> _startRec() async {
    if (_recording || !_ready) return;
    if (AppPrefs.I.callBargeIn) {
      _speakGen++; // 插话作废在途朗读，合成回来也不播
      XiAudio.stop();
    }
    setState(() => _recording = true);
    final ok = await XiAudio.startRecord();
    if (!ok && mounted) {
      setState(() => _recording = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('麦克风没允许，说不了话'),
        action:
            SnackBarAction(label: '去设置', onPressed: XiAudio.openAppSettings),
      ));
    }
  }

  Future<void> _stopRec() async {
    if (!_recording) return;
    setState(() => _recording = false);
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('没录上，按住多说一会儿')));
        }
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 2000) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('太短了，按住多说一会儿')));
        }
        return;
      }
      final dataUrl = 'data:audio/wav;base64,${base64Encode(bytes)}';
      final am = AppPrefs.I.asrMode;
      final text = (await XiApi.I.asr(
        dataUrl,
        mode: am == 'auto' ? null : am,
        lang: AppPrefs.I.asrLang,
      ))
          .trim();
      if (!mounted) return;
      if (text.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('没听清，再说一次')));
        return;
      }
      await XiApi.I.send(text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没听清：$e')));
      }
    }
  }

  String _mmss(int s) =>
      '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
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
                    tooltip: '收起',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.keyboard_arrow_down_rounded,
                        color: xi.muted, size: 26),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () {
                      final next = !_muted;
                      setState(() => _muted = next);
                      if (next) {
                        _speakGen++; // 在途合成作废
                        XiAudio.stop(); // 正在念的立刻停（音频+系统TTS）
                      }
                    },
                    child: TideCapsuleTag(_muted ? '已静音' : '朗读开',
                        icon: _muted
                            ? Icons.voice_over_off_rounded
                            : Icons.record_voice_over_rounded),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                width: 116,
                height: 116,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [xi.primary, xi.accent]),
                  border: Border.all(color: XiBrand.glassBorder, width: 1),
                  boxShadow: [
                    BoxShadow(
                        color: xi.primary.withValues(alpha: 0.35),
                        blurRadius: 32,
                        offset: const Offset(0, 10)),
                  ],
                ),
                child: Text(ch.initial,
                    style: TextStyle(
                        fontSize: 44,
                        color: xi.onMine,
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 18),
              Text(ch.name,
                  style: TextStyle(
                      fontSize: XiType.pageTitle - 2,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
              const SizedBox(height: 8),
              TideCapsuleTag(
                _bootFailed
                    ? '还没连上'
                    : (!_ready
                        ? '正在连接…'
                        : (_recording
                            ? '正在听…'
                            : (_thinking
                                ? '对方正在回你…'
                                : '语音聊天中 ${_mmss(_seconds)}'))),
                icon: _bootFailed
                    ? Icons.cloud_off_outlined
                    : (_ready
                        ? Icons.check_circle_outline_rounded
                        : Icons.hourglass_empty_rounded),
              ),
              if (_bootFailed) ...[
                const SizedBox(height: XiSpace.md),
                TidePillButton(
                    label: '重试连接', primary: false, small: true, onTap: _boot),
              ],
              const SizedBox(height: 20),
              if (_lastText.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      color: xi.surface,
                      borderRadius: BorderRadius.circular(XiRadius.card),
                      border: Border.all(color: xi.line, width: 1)),
                  child: Text(_lastText,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: XiType.bodySmall, color: xi.text)),
                ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _labeled(
                    context,
                    _speaker ? '免提开' : '免提',
                    _roundBtn(
                      context,
                      icon: _speaker
                          ? Icons.volume_up_rounded
                          : Icons.volume_down_rounded,
                      color: _speaker ? xi.primary : xi.muted,
                      onTap: () {
                        final next = !_speaker;
                        setState(() => _speaker = next);
                        XiAudio.setSpeaker(next);
                      },
                    ),
                  ),
                  const SizedBox(width: 28),
                  _labeled(
                    context,
                    _recording ? '松开发送' : (_ready ? '按住说话' : '连上后说话'),
                    Opacity(
                      opacity: _ready ? 1 : 0.45,
                      child: GestureDetector(
                        onLongPressStart: (_) => _startRec(),
                        onLongPressEnd: (_) => _stopRec(),
                        child: AnimatedContainer(
                          duration: AppPrefs.I.reduceMotion
                              ? Duration.zero
                              : XiMotion.base,
                          width: _recording ? 84 : 76,
                          height: _recording ? 84 : 76,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: _recording
                                ? LinearGradient(
                                    colors: [xi.accent, xi.primary])
                                : LinearGradient(
                                    colors: [xi.primary, xi.accent]),
                            boxShadow: [
                              BoxShadow(
                                  color: xi.primary.withValues(
                                      alpha: _recording ? 0.55 : 0.3),
                                  blurRadius: _recording ? 36 : 24,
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
                      onTap: () => Navigator.of(context).pop(),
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
