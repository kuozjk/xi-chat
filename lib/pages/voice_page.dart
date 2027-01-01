import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  Map<String, dynamic>? _vc;
  bool _playing = false;
  int _previewGen = 0; // 合成中点停止/离开页面：在途试听回来也不许再播
  bool _loading = true;
  // 连接状态只认 EngineStatus；_stale 表示引擎声音配置没拉到、是本机设置。
  bool get _offline => EngineStatus.I.isOffline;
  bool _stale = true;
  final _gate = LoadGate();
  bool get _fetching => _gate.busy;
  final _staleRetry = StaleRetry();

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _load();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_fetching) _load();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngineStatus);
    _previewGen++;
    // 离开页面就停试听，不留后台朗读
    XiAudio.stop();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    await _gate.run((gen, f) => _loadInner(gen, f), force: force);
    if (mounted && _stale && !_gate.busy) {
      if (_staleRetry.claim()) {
        _load(force: true);
      } else if (EngineStatus.I.isOffline) {
        XiAutoLogin.ensure();
      }
    }
  }

  Future<void> _loadInner(int gen, bool force) async {
    if (mounted) setState(() => _loading = true);
    if (!EngineStatus.I.isConnected) {
      try {
        await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (!mounted) return;
    try {
      final j = await XiApi.I.voice(force: force);
      if (!mounted || !_gate.isCurrent(gen)) return;
      setState(() {
        _vc = j;
        _loading = false;
        _stale = false;
      });
    } catch (_) {
      if (!mounted || !_gate.isCurrent(gen)) return;
      setState(() {
        _loading = false;
        _stale = true;
      });
    }
  }

  /// 选声音（声音设置的唯一权威处）：全局朗读方式和当前角色的声音
  /// 一起存，重启/切角色不丢。切到手机自带/DeepSeek 不抹掉角色的
  /// 自定义音色名（单独记在 savedCustomVoice，切回自定义还能用）。
  /// DeepSeek 先探活，确认引擎朗读真能用才切，不假报。
  Future<void> _selectVoice(String mode) async {
    if (mode == 'deepseek') {
      if (_offline) {
        _snack('引擎还没连上，确认不了 DeepSeek 声音能不能用，先没切');
        return;
      }
      try {
        await XiApi.I.voiceTest({'kind': 'tts', 'provider': 'deepseek'});
      } catch (e) {
        _snack('DeepSeek 声音现在用不了，先没切：${_human(e)}');
        return;
      }
    }
    final ch = CharacterStore.I.profile;
    final oldMode = AppPrefs.I.ttsMode;
    final oldVoiceId = ch.voiceId;
    final oldSaved = ch.savedCustomVoice;
    if (isCustomVoiceId(ch.voiceId)) ch.savedCustomVoice = ch.voiceId;
    final prefsOk = await AppPrefs.I.setTtsMode(mode);
    ch.voiceId = mode;
    final charOk = await CharacterStore.I.persistOnly();
    if (!prefsOk || !charOk) {
      // AppPrefs 落盘失败自己回滚，不用手动再切一遍；
      // 只有 prefs 成了、角色没存上时才把 prefs 切回，避免两处对不上。
      if (prefsOk) await AppPrefs.I.setTtsMode(oldMode);
      ch.voiceId = oldVoiceId;
      ch.savedCustomVoice = oldSaved;
      await CharacterStore.I.persistOnly();
      _snack('没存上，声音还是原来的，再试一次');
      return;
    }
    if (mode == 'deepseek') _snack('切到 DeepSeek 声音了，确认能用');
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
      _previewGen++; // 还在合成的那段回来也不播
      await XiAudio.stop();
      if (mounted) setState(() => _playing = false);
      return;
    }
    final gen = ++_previewGen;
    final p = AppPrefs.I;
    if (p.ttsMode == 'breeze' && !_offline && _vc?['breezeAvailable'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('你添加的 Breeze 服务连不上，检查一下地址')));
      return;
    }
    if (p.ttsMode != 'system' && _offline) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('引擎还没连上，这个声音暂时试听不了')));
      return;
    }
    setState(() => _playing = true);
    try {
      // play/speakSystem 在播完（或被停止）时才完成，「停止」按钮全程有效
      if (p.ttsMode == 'system') {
        final ok = await XiAudio.speakSystem(
            '你好呀，我是${CharacterStore.I.profile.name}～');
        if (!ok) throw Exception('手机朗读没成，检查一下系统语音引擎');
        return;
      }
      final j = await XiApi.I.ttsText('你好呀，我是${CharacterStore.I.profile.name}～',
          mode: p.ttsMode,
          speed: p.ttsSpeed,
          voice: customVoiceName(CharacterStore.I.profile.voiceId));
      final att = j['attachment'];
      final id = att is Map ? (att['id'] ?? '').toString() : '';
      if (id.isEmpty) throw Exception('没有返回语音');
      if (gen != _previewGen || !mounted) return; // 已点停止/已离开
      final ok = await XiAudio.play('${XiApi.base}/api/att?id=$id',
          cookie: XiApi.I.cookie);
      if (!ok) throw Exception('语音没播出来');
    } catch (e) {
      if (mounted && gen == _previewGen) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('试听没成：${_human(e)}')));
      }
    } finally {
      if (mounted && gen == _previewGen) setState(() => _playing = false);
    }
  }

  Future<void> _configure(String kind, String provider) async {
    final cur = _svc(kind);
    final baseCtl =
        TextEditingController(text: (cur['baseURL'] ?? '').toString());
    final modelCtl = TextEditingController(
        text: (cur['model'] ?? (kind == 'tts' ? 'tts-1' : 'whisper-1'))
            .toString());
    final savedVoice = CharacterStore.I.profile.savedCustomVoice;
    final voiceCtl = TextEditingController(
        text: (cur['voice'] ??
                (kind == 'tts'
                    ? (savedVoice.isNotEmpty ? savedVoice : 'alloy')
                    : ''))
            .toString());
    final keyCtl = TextEditingController();
    bool busy = false;
    // 小白添加：选服务自动填地址/模型，只填钥匙；Breeze 是自备服务，只填地址+钥匙
    String svcType =
        (kind == 'tts' && cur['provider'] == 'breeze') ? 'breeze' : provider;
    // 选中哪个服务单独记：只靠 svcType+地址判断会让「其他服务」和
    // OpenAI 同时亮（都是 openai 类型），小白看不懂到底选了哪个。
    const presetUrls = {
      'OpenAI': 'https://api.openai.com/v1',
      '硅基流动': 'https://api.siliconflow.cn/v1',
    };
    String svcName;
    if (svcType == 'breeze') {
      svcName = 'Breeze（自备）';
    } else if (presetUrls.values.contains(baseCtl.text.trim())) {
      svcName = presetUrls.entries
          .firstWhere((e) => e.value == baseCtl.text.trim())
          .key;
    } else if (baseCtl.text.trim().isNotEmpty) {
      svcName = '其他服务';
    } else {
      // 没配过：默认选 OpenAI 并填好地址模型，只剩填钥匙
      svcName = 'OpenAI';
      baseCtl.text = presetUrls['OpenAI']!;
    }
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
            fail('先填服务器地址');
            return;
          }
          if (!base.startsWith('http://') && !base.startsWith('https://')) {
            fail('地址要以 http:// 或 https:// 开头');
            return;
          }
          if (svcType != 'breeze' && modelCtl.text.trim().isEmpty) {
            fail('先填模型名');
            return;
          }
          if (svcType != 'breeze' &&
              keyCtl.text.trim().isEmpty &&
              cur['keyConfigured'] != true) {
            fail('还差钥匙，填了保存才能用');
            return;
          }
          setS(() {
            busy = true;
            status = '';
          });
          try {
            await XiApi.I.voiceSave({
              'kind': kind,
              'provider': svcType,
              'baseURL': base,
              'model': modelCtl.text.trim(),
              'voice': voiceCtl.text.trim(),
              'apiKey': keyCtl.text.trim(),
              'speed': AppPrefs.I.ttsSpeed,
            });
            if (kind == 'tts') {
              final oldMode = AppPrefs.I.ttsMode;
              final ch = CharacterStore.I.profile;
              final oldVoiceId = ch.voiceId;
              final oldSaved = ch.savedCustomVoice;
              final prefsOk = await AppPrefs.I.setTtsMode(svcType);
              // 同步到当前角色：音色名存角色身上，切走再切回/重启都还是它
              ch.voiceId = svcType == 'breeze'
                  ? 'breeze'
                  : (voiceCtl.text.trim().isNotEmpty
                      ? voiceCtl.text.trim()
                      : svcType);
              if (isCustomVoiceId(ch.voiceId)) {
                ch.savedCustomVoice = ch.voiceId;
              }
              if (!prefsOk || !await CharacterStore.I.persistOnly()) {
                // 本机两处回滚；引擎那份配置已存，如实说明不混报
                await AppPrefs.I.setTtsMode(oldMode);
                ch.voiceId = oldVoiceId;
                ch.savedCustomVoice = oldSaved;
                await CharacterStore.I.persistOnly();
                fail('引擎那份存上了，但本机没切过去，声音还是原来的，再试一次');
                return;
              }
            } else {
              if (!await AppPrefs.I.setAsrMode(provider)) {
                fail('引擎那份存上了，但本机没切过去，再试一次');
                return;
              }
            }
            await _load(force: true);
            // 回读验落盘：地址/服务/钥匙状态对上了才报存好
            final back = _svc(kind);
            final landed = (back['baseURL'] ?? '').toString() == base &&
                (back['provider'] ?? '').toString() == svcType &&
                (svcType == 'breeze' || back['keyConfigured'] == true);
            if (!landed) {
              fail('没存上，读回来对不上，再试一次');
              return;
            }
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content:
                      Text(kind == 'tts' ? '存好了，已经切到这个声音' : '存好了，已经切到这个识别')));
            }
          } catch (e) {
            fail(_human(e));
          }
        }

        Future<void> test() async {
          final base = baseCtl.text.trim();
          if (base.isEmpty) {
            fail('先填服务器地址再测');
            return;
          }
          setS(() {
            busy = true;
            status = '';
          });
          try {
            if (svcType != 'breeze' && modelCtl.text.trim().isEmpty) {
              fail('先填模型名再测');
              return;
            }
            final j = await XiApi.I.voiceTest({
              'kind': kind,
              'provider': svcType,
              'baseURL': base,
              'model': modelCtl.text.trim(),
              'voice': voiceCtl.text.trim(),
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
          title: Text(kind == 'tts' ? '添加自定义声音' : '添加自定义识别'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('选一个服务，地址和模型会自动填好，你只填钥匙。钥匙只存在本机。',
                  style:
                      TextStyle(fontSize: XiType.label, color: ctx.xi.muted)),
              const SizedBox(height: XiSpace.md),
              if (kind == 'tts') ...[
                Wrap(spacing: XiSpace.sm, runSpacing: XiSpace.sm, children: [
                  for (final e in const [
                    ('openai', 'OpenAI', 'https://api.openai.com/v1', 'tts-1'),
                    (
                      'openai',
                      '硅基流动',
                      'https://api.siliconflow.cn/v1',
                      'FunAudioLLM/CosyVoice2-0.5B'
                    ),
                    ('breeze', 'Breeze（自备）', '', ''),
                    ('openai', '其他服务', '', ''),
                  ])
                    ChoiceChip(
                      label: Text(e.$2,
                          style: const TextStyle(fontSize: XiType.label)),
                      showCheckmark: false,
                      selected: svcName == e.$2,
                      onSelected: (_) => setS(() {
                        svcType = e.$1;
                        svcName = e.$2;
                        if (e.$3.isNotEmpty) {
                          baseCtl.text = e.$3;
                          modelCtl.text = e.$4;
                        } else if (presetUrls.values
                            .contains(baseCtl.text.trim())) {
                          // 切到自备/其他服务：别把上一个服务的地址留着，
                          // 免得把钥匙发到错的地方；自己手填的地址不清
                          baseCtl.text = '';
                        }
                      }),
                    ),
                ]),
                const SizedBox(height: XiSpace.md),
              ],
              field(svcType == 'breeze' ? '你的 Breeze 服务地址' : '服务地址', baseCtl,
                  svcType == 'breeze' ? '如 https://你的服务/tts' : '选上面会自动填'),
              const SizedBox(height: XiSpace.md),
              if (kind == 'tts' && svcType != 'breeze')
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: field('模型（不用改）', modelCtl, '自动填好')),
                    const SizedBox(width: XiSpace.md),
                    Expanded(child: field('音色（可不填）', voiceCtl, '不填用默认音色')),
                  ],
                )
              else if (kind != 'tts')
                field('模型（自动填好，不用改）', modelCtl, '自动填好'),
              const SizedBox(height: XiSpace.md),
              field('钥匙', keyCtl, '留空保留原来的', obscure: true),
              const SizedBox(height: XiSpace.md),
              TidePillButton(
                  label: busy ? '真发一小段试着…' : '真发一小段试试',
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
      Future<bool> Function(bool) onChanged) {
    // 保存失败明说+可重试，不让开关自己弹回去装没事。
    final toggle = prefToggle(context, onChanged, what: title);
    return TideListTile(
      showChevron: false,
      leading: TideIconCircle(
          child: Icon(icon, size: XiIconSize.sm, color: context.xi.primary)),
      title: title,
      subtitle: subtitle,
      trailing: XiSwitch(value: value, onChanged: toggle),
      onTap: () => toggle(!value),
    );
  }

  Widget _statusBanner() {
    return TideCard(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(children: [
        TideCapsuleTag(
            EngineStatus.I.isChecking
                ? '连接中…'
                : (_offline ? '离线 · 本机设置' : '已连接 · 本机设置'),
            icon: EngineStatus.I.isChecking
                ? Icons.hourglass_empty_rounded
                : Icons.cloud_off_outlined),
        const Spacer(),
        if ((_offline || _stale) && !_loading)
          TidePillButton(
              label: '重试',
              primary: false,
              small: true,
              onTap: () => _load(force: true)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('语音')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final p = AppPrefs.I;
          final asr = _svc('asr');
          // 真探活：只看配置会在无服务时假报可用
          final customVoiceOn = p.ttsMode == 'openai';
          final customHearOn = p.asrMode == 'openai';
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
            children: [
              if (_loading || _offline || _stale) ...[
                _statusBanner(),
                const SizedBox(height: XiSpace.md),
              ],
              // 日常一步操作：点一下选声音，试听、调语速都在这一张卡里。
              // 自定义地址/钥匙等术语只在底部「高级设置」里出现。
              TideSectionTitle('角色的声音',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text(
                    '声音只在这里改（当前角色）。手机自带不用联网、只能朗读；DeepSeek 和自定义声音还能发语音条。切走自定义声音不会丢音色名，切回来还在。',
                    style: TextStyle(
                        fontSize: XiType.caption,
                        height: 1.45,
                        color: xi.muted)),
              ),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.smartphone_outlined,
                    title: '手机自带声音',
                    subtitle: '不用联网，马上能用；只能朗读，不能发语音条',
                    selected: p.ttsMode == 'system',
                    onTap: () => _selectVoice('system'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.auto_awesome_outlined,
                    title: 'DeepSeek 声音',
                    subtitle: '引擎里的 DeepSeek 朗读，能发语音条；点选先确认能用',
                    selected: p.ttsMode == 'deepseek',
                    onTap: () => _selectVoice('deepseek'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.settings_voice_outlined,
                    title: '自定义声音',
                    subtitle: (customVoiceOn || p.ttsMode == 'breeze')
                        ? '正在用你自己添加的声音，点这里修改'
                        : '用你自己的声音服务，填好钥匙就能发语音条',
                    selected: customVoiceOn || p.ttsMode == 'breeze',
                    onTap: () => _configure('tts', 'openai'),
                  ),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                    child: Row(children: [
                      Expanded(
                        child: Text('听听效果',
                            style: TextStyle(
                                fontSize: XiType.bodySmall, color: xi.text)),
                      ),
                      TidePillButton(
                          label: _playing ? '停止' : '试听', onTap: _preview),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Row(children: [
                      Text('语速',
                          style: TextStyle(
                              fontSize: XiType.label, color: xi.muted)),
                      Text(' 慢',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                      Expanded(
                        child: Slider(
                          value: p.ttsSpeed,
                          min: 0.5,
                          max: 2.0,
                          divisions: 15,
                          label: '${p.ttsSpeed.toStringAsFixed(1)}x',
                          onChanged: (v) => p.setTtsSpeed(v),
                          onChangeEnd: (v) => savePrefOrTell(
                              context, () => p.setTtsSpeed(v),
                              what: '语速'),
                        ),
                      ),
                      Text('快 ',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                      Text('${p.ttsSpeed.toStringAsFixed(1)}x',
                          style: TextStyle(
                              fontSize: XiType.label, color: xi.text)),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Text('语速对手机自带朗读和自定义声音的语音条生效；DeepSeek 和自备服务不吃这个设置',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                  ),
                ]),
              ),
              const SizedBox(height: XiSpace.md),
              TideSectionTitle('听你说话',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _tile(
                    icon: Icons.auto_mode_outlined,
                    title: '自动识别',
                    subtitle: '按住说话，自动转成文字',
                    selected: !customHearOn,
                    onTap: () => savePrefOrTell(context, () => p.setAsrMode('auto'),
                        what: '听你说话'),
                  ),
                  _div(),
                  _tile(
                    icon: Icons.cloud_outlined,
                    title: '自定义识别',
                    subtitle: (asr['baseURL'] ?? '').toString().isEmpty
                        ? (_offline ? '连上引擎后可配自己的识别服务' : '还没配，打开开关去填地址和钥匙')
                        : (customHearOn ? '开着，正在用你配的识别' : '已配好，关着；打开就用它'),
                    selected: customHearOn,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if ((asr['baseURL'] ?? '').toString().isNotEmpty)
                        TidePillButton(
                            label: '修改',
                            small: true,
                            primary: false,
                            onTap: () => _configure('asr', 'openai')),
                      XiSwitch(
                        value: customHearOn,
                        onChanged: (v) {
                          if (!v) {
                            savePrefOrTell(
                                context, () => p.setAsrMode('auto'),
                                what: '自定义识别');
                          } else if ((asr['baseURL'] ?? '')
                                  .toString()
                                  .isNotEmpty &&
                              asr['keyConfigured'] == true) {
                            savePrefOrTell(
                                context, () => p.setAsrMode('openai'),
                                what: '自定义识别');
                          } else if (!_offline) {
                            _configure('asr', 'openai');
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text('引擎还没连上，配不了，先重试连接')));
                          }
                        },
                      ),
                    ]),
                    onTap: () {
                      if ((asr['baseURL'] ?? '').toString().isEmpty) {
                        if (!_offline) {
                          _configure('asr', 'openai');
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('引擎还没连上，配不了，先重试连接')));
                        }
                      } else {
                        savePrefOrTell(
                            context,
                            () => p.setAsrMode(
                                customHearOn ? 'auto' : 'openai'),
                            what: '自定义识别');
                      }
                    },
                  ),
                  _div(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('你说话的语言',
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
                                label: Text(e.$2,
                                    style: const TextStyle(
                                        fontSize: XiType.label)),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                showCheckmark: false,
                                selected: p.asrLang == e.$1,
                                onSelected: (_) => savePrefOrTell(
                                    context, () => p.setAsrLang(e.$1),
                                    what: '你说话的语言'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: XiSpace.md),
              TideSectionTitle('语音聊天（按住说话，不是打电话）',
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _switchTile(Icons.record_voice_over_outlined, '自动朗读回复',
                      '角色用声音回复你', p.callAutoRead, p.setCallAutoRead),
                  _div(),
                  _switchTile(Icons.front_hand_outlined, '你说话时角色停下',
                      '按住说话，角色就不念了', p.callBargeIn, p.setCallBargeIn),
                  _div(),
                  _switchTile(Icons.forum_outlined, '回得短一点', '像聊天一样，不念长篇',
                      p.callSpeakShort, p.setCallSpeakShort),
                  _div(),
                  _switchTile(Icons.volume_up_outlined, '默认免提', '进来就外放',
                      p.callHandsFree, p.setCallHandsFree),
                  _div(),
                  _switchTile(Icons.notifications_none_rounded, '思考提示音',
                      '角色想事情时轻响一下', p.callThinkTone, p.setCallThinkTone),
                ]),
              ),
            ],
          );
        },
      ),
    ));
  }
}
