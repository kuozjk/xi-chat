import 'package:flutter/material.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  Map<String, dynamic>? _vc;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    if (!mounted || !XiApi.I.loggedIn) return;
    try {
      final j = await XiApi.I.voice();
      if (!mounted) return;
      setState(() => _vc = j);
    } catch (_) {}
  }

  Map<String, dynamic> _svc(String kind) {
    final m = _vc?[kind];
    return m is Map ? Map<String, dynamic>.from(m) : <String, dynamic>{};
  }

  String get _ttsLabel {
    final m = AppPrefs.I.ttsMode;
    if (m == 'system') return '手机自带';
    if (m == 'breeze') return '温柔版A';
    if (m == 'deepseek') return 'DeepSeek 声音';
    return '自定义语音';
  }

  Future<void> _preview() async {
    if (_playing) {
      await XiAudio.stop();
      if (mounted) setState(() => _playing = false);
      return;
    }
    final p = AppPrefs.I;
    setState(() => _playing = true);
    try {
      if (p.ttsMode == 'system') {
        await XiAudio.speakSystem('你好呀，我是小汐～');
        if (mounted) setState(() => _playing = false);
        return;
      }
      final j = await XiApi.I.ttsText('你好呀，我是小汐～',
          mode: p.ttsMode, speed: p.ttsSpeed);
      final att = j['attachment'];
      final id = att is Map ? (att['id'] ?? '').toString() : '';
      if (id.isEmpty) throw Exception('没有返回语音');
      await XiAudio.play('${XiApi.base}/api/att?id=$id', cookie: XiApi.I.cookie);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('试听没成：$e')));
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _configure(String kind, String provider) async {
    final cur = _svc(kind);
    final baseCtl = TextEditingController(text: (cur['baseURL'] ?? '').toString());
    final modelCtl = TextEditingController(
        text: (cur['model'] ?? (kind == 'tts' ? 'tts-1' : 'whisper-1')).toString());
    final voiceCtl = TextEditingController(
        text: (cur['voice'] ?? (kind == 'tts' ? 'alloy' : '')).toString());
    final keyCtl = TextEditingController();
    bool busy = false;
    String status = '';
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        Future<void> save() async {
          if (baseCtl.text.trim().isEmpty) {
            setS(() => status = '先填地址');
            return;
          }
          setS(() {
            busy = true;
            status = '';
          });
          try {
            await XiApi.I.voiceSave({
              'kind': kind,
              'provider': provider,
              'baseURL': baseCtl.text.trim(),
              'model': modelCtl.text.trim(),
              'voice': voiceCtl.text.trim(),
              'apiKey': keyCtl.text.trim(),
              'speed': AppPrefs.I.ttsSpeed,
            });
            if (kind == 'tts') {
              await AppPrefs.I.setTtsMode(provider);
            } else {
              await AppPrefs.I.setAsrMode(provider);
            }
            await _load();
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('语音服务存好了')));
            }
          } catch (e) {
            setS(() {
              busy = false;
              status = '$e';
            });
          }
        }

        Future<void> test() async {
          setS(() {
            busy = true;
            status = '';
          });
          try {
            final j = await XiApi.I.voiceTest({
              'kind': kind,
              'provider': provider,
              'baseURL': baseCtl.text.trim(),
              'apiKey': keyCtl.text.trim(),
            });
            setS(() {
              busy = false;
              status = (j['message'] ?? '连上了').toString();
            });
          } catch (e) {
            setS(() {
              busy = false;
              status = '$e';
            });
          }
        }

        return AlertDialog(
          title: Text(kind == 'tts' ? '自定义朗读服务' : '自定义识别服务'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('OpenAI 兼容接口，Key 只存在本机凭据里。',
                    style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
                const SizedBox(height: 8),
                TextField(
                    controller: baseCtl,
                    decoration: const InputDecoration(
                        hintText: 'Base URL，如 https://api.openai.com/v1')),
                const SizedBox(height: 8),
                TextField(
                    controller: modelCtl,
                    decoration: InputDecoration(
                        hintText: kind == 'tts' ? '模型，如 tts-1' : '模型，如 whisper-1')),
                const SizedBox(height: 8),
                if (kind == 'tts') ...[
                  TextField(
                      controller: voiceCtl,
                      decoration: const InputDecoration(hintText: '音色，如 alloy')),
                  const SizedBox(height: 8),
                ],
                TextField(
                    controller: keyCtl,
                    obscureText: true,
                    decoration: const InputDecoration(hintText: 'API Key（留空保留原来的）')),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(status,
                        style: TextStyle(fontSize: 12, color: ctx.xi.primary)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('算了')),
            TextButton(
                onPressed: busy ? null : test, child: const Text('测连接')),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? '等等…' : '保存')),
          ],
        );
      }),
    );
  }

  Widget _tile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    VoidCallback? onTap,
    Widget? trailing,
    bool enabled = true,
  }) {
    final xi = context.xi;
    return TideListTile(
      leading: TideIconCircle(
          child: Icon(icon,
              size: 16, color: enabled ? xi.primary : xi.muted)),
      title: title,
      subtitle: subtitle,
      trailing: trailing ??
          (selected
              ? Icon(Icons.check_circle_rounded, color: xi.primary, size: 18)
              : null),
      onTap: enabled ? onTap : null,
    );
  }

  Widget _div() => Divider(height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  Widget _switchTile(String title, String subtitle, bool value, Future<void> Function(bool) onChanged) {
    return TideListTile(
      leading: TideIconCircle(
          child: Icon(Icons.tune_rounded, size: 16, color: context.xi.primary)),
      title: title,
      subtitle: subtitle,
      trailing: Switch(value: value, onChanged: (v) => onChanged(v)),
      onTap: () => onChanged(!value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('语音')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final p = AppPrefs.I;
          final tts = _svc('tts');
          final asr = _svc('asr');
          final breezeOk = _vc?['breezeConfigured'] == true;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideSectionTitle('朗读的声音', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.phone_android_rounded,
                    title: '手机自带声音',
                    subtitle: '用系统朗读，不联网',
                    selected: p.ttsMode == 'system',
                    onTap: () => p.setTtsMode('system'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.graphic_eq_rounded,
                    title: '温柔版A（Breeze）',
                    subtitle: _vc == null
                        ? '读取中…'
                        : (breezeOk ? '更自然的声音（本机语音服务）' : '这台主机还没配置语音服务'),
                    selected: p.ttsMode == 'breeze',
                    enabled: _vc == null || breezeOk,
                    onTap: () => p.setTtsMode('breeze'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'DeepSeek 声音',
                    subtitle: '用 DeepSeek 账号或 API Key 朗读',
                    selected: p.ttsMode == 'deepseek',
                    onTap: () => p.setTtsMode('deepseek'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.settings_voice_rounded,
                    title: '自定义服务（OpenAI 兼容）',
                    subtitle: (tts['baseURL'] ?? '').toString().isEmpty
                        ? '点右边设置地址、音色和 Key'
                        : '${tts['baseURL']} · ${tts['voice'] ?? ''}',
                    selected: p.ttsMode == 'openai',
                    onTap: () {
                      p.setTtsMode('openai');
                      if ((tts['baseURL'] ?? '').toString().isEmpty) {
                        _configure('tts', 'openai');
                      }
                    },
                    trailing: TextButton(
                      onPressed: () => _configure('tts', 'openai'),
                      child: const Text('设置', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              TideSectionTitle('音色与语速', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('当前：$_ttsLabel',
                              style: TextStyle(fontSize: 13, color: xi.text)),
                        ),
                        TextButton(
                          onPressed: _preview,
                          child: Text(_playing ? '停止' : '试听',
                              style: TextStyle(
                                  color: xi.primary,
                                  fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    if (p.ttsMode == 'openai')
                      Text(
                          '音色：${(tts['voice'] ?? '').toString().isEmpty ? 'alloy（默认）' : tts['voice']}',
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text('语速', style: TextStyle(fontSize: 12, color: xi.muted)),
                        Expanded(
                          child: Slider(
                            value: p.ttsSpeed,
                            min: 0.5,
                            max: 2.0,
                            divisions: 15,
                            label: '${p.ttsSpeed.toStringAsFixed(1)}x',
                            onChanged: (v) => p.setTtsSpeed(v),
                          ),
                        ),
                        Text('${p.ttsSpeed.toStringAsFixed(1)}x',
                            style: TextStyle(fontSize: 12, color: xi.text)),
                      ],
                    ),
                    Text('语速对自定义朗读服务生效；手机自带和温柔版A使用各自默认语速。',
                        style: TextStyle(fontSize: 11, color: xi.muted)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TideSectionTitle('语音输入', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.auto_mode_rounded,
                    title: '自动',
                    subtitle: '默认用本机 DeepSeek 识别',
                    selected: p.asrMode == 'auto',
                    onTap: () => p.setAsrMode('auto'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'DeepSeek',
                    subtitle: '用 DeepSeek 账号或 API Key 识别',
                    selected: p.asrMode == 'deepseek',
                    onTap: () => p.setAsrMode('deepseek'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.cloud_outlined,
                    title: '自定义服务（OpenAI 兼容）',
                    subtitle: (asr['baseURL'] ?? '').toString().isEmpty
                        ? '点右边设置地址、模型和 Key'
                        : '${asr['baseURL']} · ${asr['model'] ?? ''}',
                    selected: p.asrMode == 'openai',
                    onTap: () {
                      p.setAsrMode('openai');
                      if ((asr['baseURL'] ?? '').toString().isEmpty) {
                        _configure('asr', 'openai');
                      }
                    },
                    trailing: TextButton(
                      onPressed: () => _configure('asr', 'openai'),
                      child: const Text('设置', style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: Row(
                      children: [
                        Text('听写语言',
                            style: TextStyle(fontSize: 13, color: xi.text)),
                        const Spacer(),
                        DropdownButton<String>(
                          value: const ['', 'zh', 'en', 'ja'].contains(p.asrLang)
                              ? p.asrLang
                              : '',
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(value: '', child: Text('自动', style: TextStyle(fontSize: 12))),
                            DropdownMenuItem(value: 'zh', child: Text('中文', style: TextStyle(fontSize: 12))),
                            DropdownMenuItem(value: 'en', child: Text('English', style: TextStyle(fontSize: 12))),
                            DropdownMenuItem(value: 'ja', child: Text('日本語', style: TextStyle(fontSize: 12))),
                          ],
                          onChanged: (v) => p.setAsrLang(v ?? ''),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              TideSectionTitle('语音通话', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _switchTile('自动朗读回复', '她用声音回你的话', p.callAutoRead, p.setCallAutoRead),
                  _div(),
                  _switchTile('插话打断', '她说话时你一开口她就停下来听', p.callBargeIn, p.setCallBargeIn),
                  _div(),
                  _switchTile('口语回答', '通话里回得短一点、像在聊天', p.callSpeakShort, p.setCallSpeakShort),
                  _div(),
                  _switchTile('默认免提', '打开通话默认外放', p.callHandsFree, p.setCallHandsFree),
                  _div(),
                  _switchTile('思考提示音', '她正在想的时候轻轻响一下', p.callThinkTone, p.setCallThinkTone),
                  _div(),
                  _switchTile('后台保持通话', '切到别的应用或锁屏时继续通话', p.callBg, p.setCallBg),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                    child: Row(
                      children: [
                        Text('停顿多久算说完',
                            style: TextStyle(fontSize: 13, color: xi.text)),
                        const Spacer(),
                        DropdownButton<int>(
                          value: const [800, 1200, 1800].contains(p.callPauseMs)
                              ? p.callPauseMs
                              : 1200,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(value: 800, child: Text('0.8 秒', style: TextStyle(fontSize: 12))),
                            DropdownMenuItem(value: 1200, child: Text('1.2 秒', style: TextStyle(fontSize: 12))),
                            DropdownMenuItem(value: 1800, child: Text('1.8 秒', style: TextStyle(fontSize: 12))),
                          ],
                          onChanged: (v) => p.setCallPauseMs(v ?? 1200),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                    '朗读和识别服务的 Key 都只存在本机凭据里，不进聊天、记忆和备份。说语音直接按住输入框左边的麦克风；要不要转文字在「＋」菜单里。',
                    style: TextStyle(fontSize: 11, height: 1.4, color: xi.muted)),
              ),
            ],
          );
        },
      ),
    ));
  }
}
