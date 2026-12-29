import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../character/character.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';

/// 简易语音通话：按住说话 → 识别发送 → 汐回复后朗读。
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
  int _seconds = 0;
  Timer? _timer;
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _seconds++);
    });
    _boot();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _sub?.cancel();
    XiAudio.stop();
    XiAudio.setSpeaker(false);
    super.dispose();
  }

  Future<void> _boot() async {
    await XiAutoLogin.ensure();
    try {
      final hist = await XiApi.I.history(limit: 30);
      for (final m in hist) {
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) _known.add(id);
      }
    } catch (_) {}
    if (!mounted) return;
    _sub = XiApi.I.events().listen(_onEvent);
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
    if (!AppPrefs.I.callAutoRead) return;
    String speakText = _lastText;
    if (AppPrefs.I.callSpeakShort) {
      // 口语回答：只读开头两句，别把长回复整段念完
      final m = RegExp(r'[。！？!?\n]').allMatches(speakText).toList();
      if (m.length > 1) speakText = speakText.substring(0, m[1].end);
    }
    if (AppPrefs.I.systemTts) {
      if (speakText.trim().isNotEmpty) await XiAudio.speakSystem(speakText);
      return;
    }
    try {
      final j = await XiApi.I.tts(id, mode: AppPrefs.I.ttsMode == 'system' ? 'breeze' : AppPrefs.I.ttsMode);
      final att = j['attachment'];
      final attId = att is Map ? (att['id'] ?? '').toString() : '';
      if (attId.isEmpty) return;
      await XiAudio.play(
        '${XiApi.base}/api/att?id=$attId',
        cookie: XiApi.I.cookie,
      );
    } catch (_) {}
  }

  Future<void> _startRec() async {
    if (_recording) return;
    if (AppPrefs.I.callBargeIn) XiAudio.stop();
    setState(() => _recording = true);
    final ok = await XiAudio.startRecord();
    if (!ok && mounted) {
      setState(() => _recording = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('需要麦克风权限')));
    }
  }

  Future<void> _stopRec() async {
    if (!_recording) return;
    setState(() => _recording = false);
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 2000) return;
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

  String _mmss(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    return GlassRoot(child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.keyboard_arrow_down, color: xi.muted, size: 30),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: _muted ? '取消静音' : '静音（不朗读回复）',
                    onPressed: () {
                      final next = !_muted;
                      setState(() => _muted = next);
                      if (next) XiAudio.stop();
                    },
                    icon: Icon(
                        _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                        color: _muted ? xi.primary : xi.muted),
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
                ),
                child: Text(ch.initial,
                    style: const TextStyle(
                        fontSize: 44, color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 18),
              Text(ch.name, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: xi.text)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: xi.soft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  _recording ? '正在听…' : (_thinking ? '对方正在回你…' : '通话中 ${_mmss(_seconds)}'),
                  style: TextStyle(fontSize: 12, color: xi.primary),
                ),
              ),
              const SizedBox(height: 20),
              if (_lastText.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                      color: xi.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: xi.line, width: 0.6)),
                  child: Text(_lastText,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: xi.text)),
                ),
              const Spacer(),
              Text('按住说话，松开发送', style: TextStyle(fontSize: 12, color: xi.muted)),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _roundBtn(
                    context,
                    icon: Icons.volume_up_rounded,
                    color: _speaker ? xi.primary : xi.muted,
                    onTap: () {
                      final next = !_speaker;
                      setState(() => _speaker = next);
                      XiAudio.setSpeaker(next);
                    },
                  ),
                  const SizedBox(width: 28),
                  GestureDetector(
                    onLongPressStart: (_) => _startRec(),
                    onLongPressEnd: (_) => _stopRec(),
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: _recording
                            ? LinearGradient(colors: [xi.accent, xi.primary])
                            : LinearGradient(colors: [xi.primary, xi.accent]),
                      ),
                      child: Icon(Icons.mic, color: Colors.white, size: 34),
                    ),
                  ),
                  const SizedBox(width: 28),
                  _roundBtn(
                    context,
                    icon: Icons.call_end_rounded,
                    color: xi.danger,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ));
  }

  Widget _roundBtn(BuildContext context, {required IconData icon, required Color color, required VoidCallback onTap}) {
    final xi = context.xi;
    final danger = color == const Color(0xFFD9534F) || color == xi.danger;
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
                      ? const Color(0x33FFFFFF)
                      : const Color(0xF2FFFFFF),
                  width: 1),
        ),
        child: Icon(icon, color: danger ? Colors.white : color, size: 26),
      ),
    );
  }
}
