import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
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
  bool _loading = true;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try { await XiAutoLogin.ensure().timeout(const Duration(seconds: 2)); } catch (_) {}
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      setState(() {
        _loading = false;
        _offline = true;
      });
      return;
    }
    try {
      final j = await XiApi.I.voice();
      if (!mounted) return;
      setState(() {
        _vc = j;
        _loading = false;
        _offline = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _offline = true;
      });
    }
  }

  Map<String, dynamic> _svc(String kind) {
    final m = _vc?[kind];
    return m is Map ? Map<String, dynamic>.from(m) : <String, dynamic>{};
  }

  String _human(Object e) =>
      e.toString().replaceFirst('Exception: ', '').trim();

  Future<void> _preview() async {
    if (_playing) {
      await XiAudio.stop();
      if (mounted) setState(() => _playing = false);
      return;
    }
    final p = AppPrefs.I;
    if (p.ttsMode != 'system' && _offline) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('引擎还没连上，这个声音暂时试听不了')));
      return;
    }
    setState(() => _playing = true);
    try {
      if (p.ttsMode == 'system') {
        await XiAudio.speakSystem('你好呀，我是${CharacterStore.I.profile.name}～');
        if (mounted) setState(() => _playing = false);
        return;
      }
      final j = await XiApi.I.ttsText('你好呀，我是${CharacterStore.I.profile.name}～',
          mode: p.ttsMode, speed: p.ttsSpeed);
      final att = j['attachment'];
      final id = att is Map ? (att['id'] ?? '').toString() : '';
      if (id.isEmpty) throw Exception('没有返回语音');
      await XiAudio.play('${XiApi.base}/api/att?id=$id', cookie: XiApi.I.cookie);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('试听没成：${_human(e)}')));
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
    bool statusOk = false;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        void fail(String m) => setS(() {
              busy = false;
              status = m;
              statusOk = false;
            });
        Future<void> save() async {
          final base = baseCtl.text.trim();
          if (base.isEmpty) {
            fail('先填服务地址');
            return;
          }
          if (!base.startsWith('http://') && !base.startsWith('https://')) {
            fail('地址要以 http:// 或 https:// 开头');
            return;
          }
          if (modelCtl.text.trim().isEmpty) {
            fail('先填模型名');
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
              'baseURL': base,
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
            fail(_human(e));
          }
        }

        Future<void> test() async {
          final base = baseCtl.text.trim();
          if (base.isEmpty) {
            fail('先填服务地址再测');
            return;
          }
          setS(() {
            busy = true;
            status = '';
          });
          try {
            final j = await XiApi.I.voiceTest({
              'kind': kind,
              'provider': provider,
              'baseURL': base,
              'apiKey': keyCtl.text.trim(),
            });
            setS(() {
              busy = false;
              status = (j['message'] ?? '连上了').toString();
              statusOk = true;
            });
          } catch (e) {
            fail(_human(e));
          }
        }

        Widget field(String label, TextEditingController ctl, String hint,
            {bool obscure = false}) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(
                      fontSize: XiType.label,
                      fontWeight: FontWeight.w600,
                      color: ctx.xi.muted)),
              const SizedBox(height: XiSpace.xs),
              TextField(
                  controller: ctl,
                  obscureText: obscure,
                  decoration: InputDecoration(hintText: hint)),
            ],
          );
        }

        return XiDialog(
          icon: kind == 'tts'
              ? Icons.record_voice_over_outlined
              : Icons.hearing_outlined,
          title: Text(kind == 'tts' ? '自定义朗读服务' : '自定义识别服务'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Key 只存在本机，不进聊天和备份。',
                  style:
                      TextStyle(fontSize: XiType.label, color: ctx.xi.muted)),
              const SizedBox(height: XiSpace.md),
              field('服务地址', baseCtl, '如 https://api.openai.com/v1'),
              const SizedBox(height: XiSpace.md),
              if (kind == 'tts')
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: field('模型', modelCtl, '如 tts-1')),
                    const SizedBox(width: XiSpace.md),
                    Expanded(child: field('音色', voiceCtl, '如 alloy')),
                  ],
                )
              else
                field('模型', modelCtl, '如 whisper-1'),
              const SizedBox(height: XiSpace.md),
              field('API Key', keyCtl, '留空保留原来的', obscure: true),
              const SizedBox(height: XiSpace.md),
              TidePillButton(
                  label: busy ? '等等…' : '测连接',
                  primary: false,
                  small: true,
                  onTap: busy ? null : test),
              if (status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: XiSpace.sm),
                  child: Text(status,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: XiType.label,
                          color: statusOk ? XiBrand.mint : ctx.xi.danger)),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('算了')),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? '等等…' : '保存')),
          ],
        );
      }),
    );
    baseCtl.dispose();
    modelCtl.dispose();
    voiceCtl.dispose();
    keyCtl.dispose();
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
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: TideListTile(
        showChevron: false,
        leading: TideIconCircle(
            child: Icon(icon, size: XiIconSize.sm, color: xi.primary)),
        title: title,
        subtitle: subtitle,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (trailing != null) trailing,
          if (selected) ...[
            if (trailing != null) const SizedBox(width: XiSpace.sm),
            Icon(Icons.check_circle_rounded,
                color: xi.primary, size: XiIconSize.md),
          ],
        ]),
        onTap: enabled ? onTap : null,
      ),
    );
  }

  Widget _div() =>
      Divider(height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  Widget _switchTile(IconData icon, String title, String subtitle, bool value,
      Future<void> Function(bool) onChanged) {
    return TideListTile(
      showChevron: false,
      leading: TideIconCircle(
          child: Icon(icon, size: XiIconSize.sm, color: context.xi.primary)),
      title: title,
      subtitle: subtitle,
      trailing: Switch(value: value, onChanged: (v) => onChanged(v)),
      onTap: () => onChanged(!value),
    );
  }

  Widget _statusBanner() {
    return TideCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(children: [
        TideCapsuleTag(
            _loading ? '连接中…' : '离线 · 本机设置',
            icon: _loading
                ? Icons.hourglass_empty_rounded
                : Icons.cloud_off_outlined),
        const Spacer(),
        if (_offline && !_loading)
          TidePillButton(
              label: '重试', primary: false, small: true, onTap: _load),
      ]),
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
          final speedOn = p.ttsMode == 'openai';
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
            children: [
              if (_loading || _offline) ...[
                _statusBanner(),
                const SizedBox(height: XiSpace.md),
              ],
              TideSectionTitle('朗读',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.phone_android_rounded,
                    title: '手机自带声音',
                    subtitle: '系统朗读，不联网',
                    selected: p.ttsMode == 'system',
                    onTap: () => p.setTtsMode('system'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.graphic_eq_rounded,
                    title: '自然声音（Breeze）',
                    subtitle: _loading
                        ? '正在确认…'
                        : (_offline
                            ? '引擎未连接，连上后可用'
                            : (breezeOk
                                ? '更自然，本机语音服务'
                                : '这台主机还没配置语音服务')),
                    selected: p.ttsMode == 'breeze',
                    enabled: !_loading && !_offline && breezeOk,
                    onTap: () => p.setTtsMode('breeze'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'DeepSeek 声音',
                    subtitle: 'DeepSeek 账号或 Key',
                    selected: p.ttsMode == 'deepseek',
                    onTap: () => p.setTtsMode('deepseek'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.settings_voice_rounded,
                    title: '自定义服务',
                    subtitle: (tts['baseURL'] ?? '').toString().isEmpty
                        ? 'OpenAI 兼容，点设置填地址和 Key'
                        : '${tts['baseURL']} · ${tts['voice'] ?? ''}',
                    selected: p.ttsMode == 'openai',
                    onTap: () {
                      p.setTtsMode('openai');
                      if ((tts['baseURL'] ?? '').toString().isEmpty) {
                        _configure('tts', 'openai');
                      }
                    },
                    trailing: TidePillButton(
                        label: '设置',
                        primary: false,
                        small: true,
                        onTap: () => _configure('tts', 'openai')),
                  ),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                    child: Row(children: [
                      Expanded(
                        child: Text('试听当前声音',
                            style: TextStyle(
                                fontSize: XiType.bodySmall, color: xi.text)),
                      ),
                      TidePillButton(
                          label: _playing ? '停止' : '试听',
                          small: true,
                          onTap: _preview),
                    ]),
                  ),
                  if (speedOn)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                      child: Row(children: [
                        Text('语速',
                            style: TextStyle(
                                fontSize: XiType.label, color: xi.muted)),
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
                            style: TextStyle(
                                fontSize: XiType.label, color: xi.text)),
                      ]),
                    ),
                ]),
              ),
              const SizedBox(height: XiSpace.md),
              TideSectionTitle('听写',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.auto_mode_rounded,
                    title: '自动',
                    subtitle: '本机 DeepSeek 识别',
                    selected: p.asrMode != 'openai',
                    onTap: () => p.setAsrMode('auto'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.cloud_outlined,
                    title: '自定义服务',
                    subtitle: (asr['baseURL'] ?? '').toString().isEmpty
                        ? 'OpenAI 兼容，点设置填地址和 Key'
                        : '${asr['baseURL']} · ${asr['model'] ?? ''}',
                    selected: p.asrMode == 'openai',
                    onTap: () {
                      p.setAsrMode('openai');
                      if ((asr['baseURL'] ?? '').toString().isEmpty) {
                        _configure('asr', 'openai');
                      }
                    },
                    trailing: TidePillButton(
                        label: '设置',
                        primary: false,
                        small: true,
                        onTap: () => _configure('asr', 'openai')),
                  ),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('听写语言',
                            style: TextStyle(
                                fontSize: XiType.bodySmall, color: xi.text)),
                        const SizedBox(height: XiSpace.sm),
                        Wrap(
                          spacing: XiSpace.sm,
                          runSpacing: XiSpace.sm,
                          children: [
                            for (final e in const [
                              ('', '自动'),
                              ('zh', '中文'),
                              ('en', 'English'),
                              ('ja', '日本語'),
                            ])
                              ChoiceChip(
                                label: Text(e.$2),
                                selected: p.asrLang == e.$1,
                                onSelected: (_) => p.setAsrLang(e.$1),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: XiSpace.md),
              TideSectionTitle('通话',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _switchTile(Icons.record_voice_over_outlined, '自动朗读回复',
                      '角色用声音回复', p.callAutoRead, p.setCallAutoRead),
                  _div(),
                  _switchTile(Icons.front_hand_outlined, '插话打断',
                      '你一开口，角色就停下听', p.callBargeIn, p.setCallBargeIn),
                  _div(),
                  _switchTile(Icons.chat_bubble_outline_rounded, '口语回答',
                      '回得短一点，像聊天', p.callSpeakShort, p.setCallSpeakShort),
                  _div(),
                  _switchTile(Icons.volume_up_outlined, '默认免提',
                      '通话默认外放', p.callHandsFree, p.setCallHandsFree),
                  _div(),
                  _switchTile(Icons.notifications_none_rounded, '思考提示音',
                      '角色思考时轻响一下', p.callThinkTone, p.setCallThinkTone),
                ]),
              ),
            ],
          );
        },
      ),
    ));
  }
}
