import 'package:flutter/services.dart';
import '../widgets/tr_text.dart';
import 'chat_page.dart';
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
import 'role_model_ui.dart';

/// Breeze 官方 API 地址（官方文档 docs.breezeblue.ai 与官方 SDK
/// breeze-blue 的默认 base_url 都是它）。选 Breeze 就自动填好，
/// 用户不用懂地址，只填钥匙和音色编号；地址藏在高级设置里可改
/// （改成自己的服务地址则按自备服务走，引擎自动区分）。
const breezeOfficialBaseUrl = 'https://api.breeze.blue';

bool isBreezeOfficialUrl(String url) =>
    Uri.tryParse(url.trim())?.host == 'api.breeze.blue';

/// 自定义声音/识别的服务预置（唯一来源）：选哪个服务，地址和模型
/// 就自动填好并藏进「高级设置」，用户只填钥匙（朗读再加音色）；
/// 只有选「其他服务」才把地址和模型展开让他自己填。
/// 地址/模型/默认音色核于 2027-01-02 各家官方文档，不编造：
/// - OpenAI：api.openai.com/v1，朗读 tts-1 + 内置音色 alloy、
///   识别 whisper-1。注意官方已公告 tts-1 等 Speech API 模型
///   2027-01-06 停用且无同接口替代（新路是 Realtime，协议不同），
///   停用后可在高级设置改模型，或换别的服务——预置先如实保留。
/// - 硅基流动：api.siliconflow.cn/v1，朗读 FunAudioLLM/CosyVoice2-0.5B，
///   音色是「模型:名字」格式（官方枚举 alex/anna/bella/benjamin/
///   charles/claire/david/diana），默认填第一个 alex；识别
///   FunAudioLLM/SenseVoiceSmall。
/// - Breeze：官方地址如上，模型留空用官方默认（官方模型名未核实，
///   不写死），音色必须用户填自己声音的 voc_ 编号，没有默认。
class VoiceServicePreset {
  final String name;
  final String provider; // 引擎侧类型：openai（兼容接口）/ breeze
  final String baseUrl;
  final String model;
  final String voice; // 默认音色，空=必须用户填（Breeze）或无音色（识别）
  const VoiceServicePreset(
      this.name, this.provider, this.baseUrl, this.model, this.voice);
}

const voiceOtherService = '其他服务';

const kVoiceTtsPresets = <VoiceServicePreset>[
  VoiceServicePreset(
      'OpenAI', 'openai', 'https://api.openai.com/v1', 'tts-1', 'alloy'),
  VoiceServicePreset('硅基流动', 'openai', 'https://api.siliconflow.cn/v1',
      'FunAudioLLM/CosyVoice2-0.5B', 'FunAudioLLM/CosyVoice2-0.5B:alex'),
  VoiceServicePreset('Breeze', 'breeze', breezeOfficialBaseUrl, '', ''),
];

const kVoiceAsrPresets = <VoiceServicePreset>[
  VoiceServicePreset(
      'OpenAI', 'openai', 'https://api.openai.com/v1', 'whisper-1', ''),
  VoiceServicePreset('硅基流动', 'openai', 'https://api.siliconflow.cn/v1',
      'FunAudioLLM/SenseVoiceSmall', ''),
];

List<VoiceServicePreset> voicePresetsFor(String kind) =>
    kind == 'tts' ? kVoiceTtsPresets : kVoiceAsrPresets;

VoiceServicePreset? voicePresetNamed(String kind, String name) {
  for (final p in voicePresetsFor(kind)) {
    if (p.name == name) return p;
  }
  return null;
}

/// 已存配置对应哪个服务：地址对上预置就是那个预置，Breeze 类型
/// 就是 Breeze，地址非空又对不上任何预置就是「其他服务」，
/// 没配过返回空（调用方默认选第一个预置，只剩填钥匙）。
String voiceServiceNameFor(String kind, String provider, String baseUrl) {
  if (kind == 'tts' && provider == 'breeze') return 'Breeze';
  final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  for (final p in voicePresetsFor(kind)) {
    if (p.baseUrl == base) return p.name;
  }
  return base.isEmpty ? '' : voiceOtherService;
}

class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  Map<String, dynamic>? _vc;
  bool _playing = false;
  // 语速拖动中的临时值：拖动每格都落盘会连环写文件、界面跟着卡；
  // 拖动只改本地显示，松手才保存一次（失败明说、退回已存值）。
  double? _speedDrag;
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
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('DeepSeek 声音现在用不了，先没切：${_human(e)}'),
          action: SnackBarAction(
              label: '先用手机自带', onPressed: () => _selectVoice('system')),
        ));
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
          const SnackBar(content: Text('Breeze 连不上，检查一下钥匙和音色编号')));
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
          voice: p.ttsMode == 'breeze'
              ? CharacterStore.I.profile.savedBreezeVoice
              : customVoiceName(CharacterStore.I.profile.voiceId));
      final att = j['attachment'];
      final id = att is Map ? (att['id'] ?? '').toString() : '';
      if (id.isEmpty) throw Exception('没有返回语音');
      if (gen != _previewGen || !mounted) return; // 已点停止/已离开
      final ok = await XiAudio.play('${XiApi.base}/api/att?id=$id',
          cookie: XiApi.I.cookie);
      if (!ok) throw Exception('语音没播出来');
    } catch (e) {
      // DeepSeek 试听没成先用手机自带读一句听个响，并明说不是
      // DeepSeek 的声音，不让试听点了没动静。
      if (mounted && gen == _previewGen && p.ttsMode == 'deepseek') {
        final ok = await XiAudio.speakSystem(
            '你好呀，我是${CharacterStore.I.profile.name}～');
        if (mounted && gen == _previewGen) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  ok ? 'DeepSeek 声音用不了，刚才听的是手机自带声音' : '试听没成：${_human(e)}')));
        }
      } else if (mounted && gen == _previewGen) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('试听没成：${_human(e)}')));
      }
    } finally {
      if (mounted && gen == _previewGen) setState(() => _playing = false);
    }
  }

  Future<void> _configure(String kind) async {
    final cur = _svc(kind);
    final savedVoice = CharacterStore.I.profile.savedCustomVoice;
    final savedBreezeVoice = CharacterStore.I.profile.savedBreezeVoice;
    // 小白添加，朗读/识别统一：选预置服务自动填地址+模型并藏进高级
    // 设置，只填钥匙（朗读再加音色）；选「其他服务」才展开地址模型。
    // 选中哪个服务单独记：只靠 svcType+地址判断会让「其他服务」和
    // OpenAI 同时亮（都是 openai 类型），小白看不懂到底选了哪个。
    String svcName = voiceServiceNameFor(kind,
        (cur['provider'] ?? '').toString(), (cur['baseURL'] ?? '').toString());
    if (svcName.isEmpty) svcName = voicePresetsFor(kind).first.name;
    final preset0 = voicePresetNamed(kind, svcName);
    String svcType = preset0?.provider ?? 'openai';
    // 音色只认本服务的格式：OpenAI 的 alloy 串到硅基流动、硅基的
    // 「模型:名字」串到 OpenAI 都会被上游拒，串台的当没填、用默认。
    bool voiceFits(String name, String v) {
      if (v.isEmpty) return false;
      return switch (name) {
        '硅基流动' => v.startsWith('FunAudioLLM/CosyVoice2-0.5B:'),
        'OpenAI' => !v.contains('/') && !v.contains(':'),
        _ => true,
      };
    }

    (String, String, String) svcDefaults(String name) {
      final p = voicePresetNamed(kind, name);
      if (p == null) return ('', '', '');
      final saved = name == 'Breeze' ? savedBreezeVoice : savedVoice;
      return (
        p.baseUrl,
        p.model,
        voiceFits(name, saved) ? saved : p.voice,
      );
    }

    final baseCtl =
        TextEditingController(text: (cur['baseURL'] ?? '').toString());
    final modelCtl =
        TextEditingController(text: (cur['model'] ?? '').toString());
    final curVoice = (cur['voice'] ?? '').toString();
    final voiceCtl = TextEditingController(
        text: kind != 'tts'
            ? ''
            : voiceFits(svcName, curVoice)
                ? curVoice
                : svcDefaults(svcName).$3);
    if (preset0 != null) {
      // 预置服务：地址没存/模型没存或串台（旧配置硅基模型存成
      // tts-1 之类）就补预置值，用户不用看懂也不用填。
      if (baseCtl.text.trim().isEmpty) baseCtl.text = preset0.baseUrl;
      final m = modelCtl.text.trim();
      final foreign = voicePresetsFor(kind)
          .any((p) => p.name != svcName && p.model.isNotEmpty && p.model == m);
      if (m.isEmpty || foreign) modelCtl.text = preset0.model;
    }
    final keyCtl = TextEditingController();
    bool busy = false;
    String status = '';
    bool statusOk = false;
    bool showAdvanced = false; // 预置的地址/模型藏这里，一般不用改
    // 每个服务的地址/模型/音色 ID 各记一份：切到别的服务再切回来，
    // 刚才填的还在，不被预置值冲掉（钥匙不记，只在本机凭据里）。
    final svcStash = <String, (String, String, String)>{
      svcName: (baseCtl.text, modelCtl.text, voiceCtl.text),
    };
    // 预置服务的地址/模型被清空（高级设置里删了）就自动补回预置值，
    // 不让小白对着「先填服务器地址」发懵；改成非空的自备值则尊重。
    void restorePresetDefaults() {
      final p = voicePresetNamed(kind, svcName);
      if (p == null) return;
      if (baseCtl.text.trim().isEmpty) baseCtl.text = p.baseUrl;
      if (modelCtl.text.trim().isEmpty && p.model.isNotEmpty) {
        modelCtl.text = p.model;
      }
      if (kind == 'tts' &&
          p.voice.isNotEmpty &&
          !voiceFits(svcName, voiceCtl.text.trim())) {
        voiceCtl.text = p.voice;
      }
    }

    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        void fail(String m) => setS(() {
              busy = false;
              status = m;
              statusOk = false;
            });
        Future<void> save() async {
          restorePresetDefaults();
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
          if (svcType == 'breeze' && isBreezeOfficialUrl(base)) {
            if (voiceCtl.text.trim().isEmpty) {
              fail('还差音色编号：在 Breeze 网站声音列表里复制 voc_ 开头的编号填上');
              return;
            }
            if (keyCtl.text.trim().isEmpty && cur['keyConfigured'] != true) {
              fail('还差钥匙，填了保存才能用');
              return;
            }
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
              final oldSavedBreeze = ch.savedBreezeVoice;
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
              if (svcType == 'breeze') {
                // Breeze 音色 ID 记角色身上：切走/切别的服务再回来还在
                ch.savedBreezeVoice = voiceCtl.text.trim();
              }
              if (!prefsOk || !await CharacterStore.I.persistOnly()) {
                // 本机两处回滚；引擎那份配置已存，如实说明不混报
                await AppPrefs.I.setTtsMode(oldMode);
                ch.voiceId = oldVoiceId;
                ch.savedCustomVoice = oldSaved;
                ch.savedBreezeVoice = oldSavedBreeze;
                await CharacterStore.I.persistOnly();
                fail('引擎那份存上了，但本机没切过去，声音还是原来的，再试一次');
                return;
              }
            } else {
              if (!await AppPrefs.I.setAsrMode(svcType)) {
                fail('引擎那份存上了，但本机没切过去，再试一次');
                return;
              }
            }
            await _load(force: true);
            // 回读验落盘：地址/服务/钥匙状态对上了才报存好
            final back = _svc(kind);
            String capped(String v) => v.length > 200 ? v.substring(0, 200) : v;
            final landed = (back['baseURL'] ?? '').toString() == base &&
                (back['provider'] ?? '').toString() == svcType &&
                (back['model'] ?? '').toString() ==
                    capped(modelCtl.text.trim()) &&
                (kind != 'tts' ||
                    (back['voice'] ?? '').toString() ==
                        capped(voiceCtl.text.trim())) &&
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
          restorePresetDefaults();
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
            if (svcType == 'breeze' &&
                isBreezeOfficialUrl(base) &&
                voiceCtl.text.trim().isEmpty) {
              fail('还差音色编号：在 Breeze 网站声音列表里复制 voc_ 开头的编号填上');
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
            // 试听真播放：引擎回了合成好的音频附件就播出来确认音色
            final att = j['attachment'];
            final attId = att is Map ? (att['id'] ?? '').toString() : '';
            if (attId.isNotEmpty) {
              XiAudio.play('${XiApi.base}/api/att?id=$attId',
                      cookie: XiApi.I.cookie)
                  .then((ok) {
                if (!ok && ctx.mounted) {
                  setS(() {
                    status = '合成好了，但没播出来，再点一次试听';
                    statusOk = false;
                  });
                }
              });
            }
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
                  decoration: xi3Input(ctx, hint: hint)),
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
              Text(
                  svcName == voiceOtherService
                      ? '其他服务要自己填地址和模型，再填钥匙${kind == 'tts' ? '和音色 ID' : ''}。钥匙只存在本机。'
                      : kind != 'tts'
                          ? '选一个服务，地址和模型已经自动填好，你只填钥匙。钥匙只存在本机。'
                          : svcType == 'breeze'
                              ? 'Breeze 官方地址已经自动填好了，你只填钥匙和音色编号。钥匙只存在本机。'
                              : '选一个服务，地址和模型已经自动填好，你只填钥匙；音色也填好了默认的，想换再改。钥匙只存在本机。',
                  style:
                      TextStyle(fontSize: XiType.label, color: ctx.xi.muted)),
              const SizedBox(height: XiSpace.md),
              // 朗读/识别统一：预置服务一排选，末尾「其他服务」
              Wrap(spacing: XiSpace.sm, runSpacing: XiSpace.sm, children: [
                for (final name in [
                  ...voicePresetsFor(kind).map((e) => e.name),
                  voiceOtherService,
                ])
                  ChoiceChip(
                    label: Text(name,
                        style: const TextStyle(fontSize: XiType.label)),
                    showCheckmark: false,
                    selected: svcName == name,
                    onSelected: (_) => setS(() {
                      // 先把当前服务填的记下，再换成目标服务记的那份
                      // （没填过就用它的默认），来回切不丢、也不串。
                      svcStash[svcName] =
                          (baseCtl.text, modelCtl.text, voiceCtl.text);
                      svcName = name;
                      svcType =
                          voicePresetNamed(kind, name)?.provider ?? 'openai';
                      final v = svcStash[name] ?? svcDefaults(name);
                      baseCtl.text = v.$1;
                      modelCtl.text = v.$2;
                      voiceCtl.text = v.$3;
                      showAdvanced = false;
                    }),
                  ),
              ]),
              const SizedBox(height: XiSpace.md),
              // 只有「其他服务」展开地址+模型；预置的藏在下面高级设置
              if (svcName == voiceOtherService) ...[
                field('服务地址', baseCtl, 'https://…/v1'),
                const SizedBox(height: XiSpace.md),
                field('模型', modelCtl, '服务商给的模型名'),
                const SizedBox(height: XiSpace.md),
              ],
              if (kind == 'tts') ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                        child: field(
                            svcType == 'breeze'
                                ? '音色编号'
                                : svcName == voiceOtherService
                                    ? '音色 ID（可不填）'
                                    : '音色（已填好默认，可换）',
                            voiceCtl,
                            svcType == 'breeze'
                                ? '粘贴 voc_ 开头的编号'
                                : '粘贴服务商声音列表里的 ID')),
                    const SizedBox(width: XiSpace.sm),
                    Xi3Pill('粘贴', kind: Xi3PillKind.outline, onTap: () async {
                      final data =
                          await Clipboard.getData(Clipboard.kTextPlain);
                      final t = (data?.text ?? '').trim();
                      if (t.isEmpty) {
                        setS(() {
                          status = svcType == 'breeze'
                              ? '剪贴板是空的，先去 Breeze 网站复制音色编号'
                              : '剪贴板是空的，先去服务商那复制音色 ID';
                          statusOk = false;
                        });
                        return;
                      }
                      setS(() {
                        voiceCtl.text = t;
                        status = '填好了，点试听听听这个声音';
                        statusOk = true;
                      });
                    }),
                  ],
                ),
                const SizedBox(height: XiSpace.xs),
                Text(
                    svcType == 'breeze'
                        ? '音色编号去哪拿：打开 Breeze 网站，登录后进声音列表，挑一个喜欢的声音，把它 voc_ 开头的那串编号复制粘贴到这里。钥匙也在 Breeze 网站里拿，登录和拿钥匙要你自己来，钥匙别发到聊天里。'
                        : svcName == '硅基流动'
                            ? '音色已经填好一个默认的，填上钥匙就能试听。想换声音：去硅基流动的声音列表挑一个，把它那串 ID（模型名:名字 这种）复制粘贴到这里。登录和拿钥匙要你自己来，钥匙别发到聊天里。'
                            : svcName == 'OpenAI'
                                ? '音色已经填好默认的 alloy，填上钥匙就能试听。想换声音，把服务商声音列表里的音色 ID 复制粘贴到这里。登录和拿钥匙要你自己来，钥匙别发到聊天里。'
                                : '音色 ID 去哪拿：打开你用的那个声音服务商网站，登录后进「声音 / 音色列表」，挑一个喜欢的声音，把它那一串 ID 复制粘贴到这里就行。不填就用服务商默认声音。登录和拿钥匙要你自己来，钥匙别发到聊天里。',
                    style: TextStyle(
                        fontSize: XiType.caption,
                        height: 1.45,
                        color: ctx.xi.muted)),
                const SizedBox(height: XiSpace.md),
              ],
              field('钥匙', keyCtl, '留空保留原来的', obscure: true),
              if (svcName != voiceOtherService) ...[
                const SizedBox(height: XiSpace.sm),
                InkWell(
                  onTap: () => setS(() => showAdvanced = !showAdvanced),
                  child: Row(children: [
                    Icon(showAdvanced ? Icons.expand_less : Icons.expand_more,
                        size: 18, color: ctx.xi.muted),
                    const SizedBox(width: XiSpace.xs),
                    Text('高级设置（地址和模型已自动填好，一般不用改）',
                        style: TextStyle(
                            fontSize: XiType.label, color: ctx.xi.muted)),
                  ]),
                ),
                if (showAdvanced) ...[
                  const SizedBox(height: XiSpace.md),
                  field('服务地址', baseCtl, '自动填好'),
                  const SizedBox(height: XiSpace.xs),
                  Text(
                      svcType == 'breeze'
                          ? '默认是 Breeze 官方地址，不用改。只有用自己搭的服务时才改这里。'
                          : '默认是 $svcName 官方地址，不用改。',
                      style: TextStyle(
                          fontSize: XiType.caption,
                          height: 1.45,
                          color: ctx.xi.muted)),
                  const SizedBox(height: XiSpace.md),
                  field(svcType == 'breeze' ? '模型（可不填）' : '模型', modelCtl,
                      svcType == 'breeze' ? '没有就不填，用官方默认' : '自动填好'),
                ],
              ],
              const SizedBox(height: XiSpace.md),
              Xi3SecondaryButton(
                  label: busy
                      ? (kind == 'tts' ? '真合成试听中…' : '真发一小段试着…')
                      : (kind == 'tts' ? '试听一句（真合成）' : '真发一小段试试'),
                  icon: Icons.play_arrow_rounded,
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
    XiAudio.stop();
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
    bool showCheck = true,
  }) {
    final xi = context.xi;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Xi3Card(
        tier: selected ? Xi3Tier.selected : Xi3Tier.group,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(16, 11, 14, 11),
        semanticLabel: title,
        onTap: enabled ? onTap : null,
        child: Row(children: [
          TideIconCircle(
              child: Icon(icon,
                  size: XiIconSize.sm,
                  color: selected ? XiBrand.primaryGradA : xi.muted)),
          const SizedBox(width: 13),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
              const SizedBox(height: 3),
              Text(subtitle,
                  style:
                      TextStyle(fontSize: 12.5, height: 1.4, color: xi.muted)),
            ]),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing,
          ],
          if (showCheck) ...[
            const SizedBox(width: 8),
            if (selected)
              Container(
                width: 26,
                height: 26,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded,
                    size: 16, color: XiBrand.onPrimary),
              )
            else
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: xi.line, width: 1.2),
                ),
              ),
          ],
        ]),
      ),
    );
  }

  Widget _div() => xi3Divider(context, indent: 63);

  Widget _switchTile(IconData icon, String title, String subtitle, bool value,
      Future<bool> Function(bool) onChanged) {
    // 保存失败明说+可重试，不让开关自己弹回去装没事。
    // 开关走主题压深档（XiSwitch），整行可点。
    final toggle = prefToggle(context, onChanged, what: title);
    final xi = context.xi;
    return InkWell(
      onTap: () => toggle(!value),
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
        child: Row(children: [
          TideIconCircle(
              child: Icon(icon, size: XiIconSize.sm, color: xi.muted)),
          const SizedBox(width: 13),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
              const SizedBox(height: 3),
              Text(subtitle,
                  style:
                      TextStyle(fontSize: 12.5, height: 1.4, color: xi.muted)),
            ]),
          ),
          const SizedBox(width: 8),
          XiSwitch(value: value, onChanged: toggle, label: title),
        ]),
      ),
    );
  }

  Widget _statusBanner() {
    return Xi3Card(
      tier: Xi3Tier.row,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Row(children: [
        Xi3Pill(
            EngineStatus.I.isChecking
                ? '连接中…'
                : (_offline ? '离线 · 本机设置' : '已连接 · 本机设置'),
            kind: _offline ? Xi3PillKind.neutral : Xi3PillKind.outline,
            icon: EngineStatus.I.isChecking
                ? Icons.hourglass_empty_rounded
                : Icons.cloud_off_outlined),
        const Spacer(),
        if ((_offline || _stale) && !_loading)
          Xi3Pill('重试',
              kind: Xi3PillKind.outline, onTap: () => _load(force: true)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      appBar: const Xi3Header(title: '声音', subtitle: '声音只在这里改（当前角色）'),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final p = AppPrefs.I;
          final asr = _svc('asr');
          final ds = _svc('deepseek');
          final dsSubtitle = _offline || _stale
              ? '引擎里的 DeepSeek 朗读，能发语音条；点选先确认能用'
              : ds['ttsAvailable'] == true
                  ? '引擎里的 DeepSeek 朗读，能发语音条；点选先确认能用'
                  : (ds['keyConfigured'] == true ||
                          ds['accountSignedIn'] == true)
                      ? '账号/钥匙已认到，但引擎朗读插件还没启用，现在还用不了'
                      : '还没查到 DeepSeek 钥匙或登录，引擎朗读插件也还没启用';
          // 真探活：只看配置会在无服务时假报可用
          final customVoiceOn = p.ttsMode == 'openai';
          final customHearOn = p.asrMode == 'openai';
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              if (_loading || _offline || _stale) ...[
                _statusBanner(),
                const SizedBox(height: XiSpace.md),
              ],
              // 日常一步操作：点一下选声音，试听、调语速都在这一张卡里。
              // 自定义地址/钥匙等术语只在底部「高级设置」里出现。
              const Xi3Section('角色的声音',
                  padding: EdgeInsets.fromLTRB(2, 2, 2, 10)),
              _tile(
                icon: Icons.smartphone_outlined,
                title: '手机自带声音',
                subtitle: '不用联网，马上能用；只能朗读，不能发语音条',
                selected: p.ttsMode == 'system',
                onTap: () => _selectVoice('system'),
              ),
              _tile(
                icon: Icons.auto_awesome_outlined,
                title: 'DeepSeek 声音',
                subtitle: dsSubtitle,
                selected: p.ttsMode == 'deepseek',
                onTap: () => _selectVoice('deepseek'),
              ),
              _tile(
                icon: Icons.settings_voice_outlined,
                title: '自定义声音',
                subtitle: (customVoiceOn || p.ttsMode == 'breeze')
                    ? ((_svc('tts')['voice'] ?? '').toString().isNotEmpty
                        ? '正在用你添加的声音（音色 ID：${_svc('tts')['voice']}），点这里修改'
                        : '正在用你自己添加的声音，点这里修改或填音色 ID')
                    : '用你自己的声音服务，填好钥匙就能发语音条，还能填音色 ID 换声音',
                selected: customVoiceOn || p.ttsMode == 'breeze',
                onTap: () => _configure('tts'),
              ),
              _tile(
                icon: Icons.support_agent_outlined,
                title: '让角色帮我调',
                showCheck: false,
                trailing: Icon(Icons.chevron_right_rounded,
                    size: 20, color: xi.muted),
                subtitle: '去聊天里让角色带你挑音色，确认后帮你填好试听；登录和钥匙你自己来',
                selected: false,
                onTap: () {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const ChatPage(
                          initialDraft:
                              '我想换个声音，你帮我调一下：先一步步告诉我去哪挑音色、怎么复制音色 ID，我把 ID 发你后，你先念回去让我确认，确认了再帮我填好保存、发试听让我听。登录账号和拿钥匙我自己来，你别让我把钥匙发聊天里。')));
                },
              ),
              Xi3Card(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        Semantics(
                          button: true,
                          label: _playing ? '停止试听' : '试听',
                          child: GestureDetector(
                            onTap: _preview,
                            child: Container(
                              width: 52,
                              height: 52,
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(colors: [
                                  XiBrand.primaryGradA,
                                  XiBrand.primaryGradB
                                ]),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                  _playing
                                      ? Icons.stop_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 26,
                                  color: XiBrand.onPrimary),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('听听效果',
                                    style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                        color: xi.text)),
                                const SizedBox(height: 3),
                                Text('点播放，真合成一句听听',
                                    style: TextStyle(
                                        fontSize: 12.5, color: xi.muted)),
                              ]),
                        ),
                        Icon(Icons.graphic_eq_rounded,
                            size: 24, color: XiBrand.primaryGradA),
                        const SizedBox(width: 10),
                        Xi3Pill(_playing ? '停止' : '试听',
                            kind: Xi3PillKind.outline, onTap: _preview),
                      ]),
                      const SizedBox(height: 10),
                      Row(children: [
                        Text('语速',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: xi.text)),
                        Text(' 慢',
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
                        Expanded(
                          child: Slider(
                            value: _speedDrag ?? p.ttsSpeed,
                            min: 0.5,
                            max: 2.0,
                            divisions: 15,
                            label:
                                '${(_speedDrag ?? p.ttsSpeed).toStringAsFixed(1)}x',
                            onChanged: (v) => setState(() => _speedDrag = v),
                            onChangeEnd: (v) async {
                              await savePrefOrTell(
                                  context, () => p.setTtsSpeed(v),
                                  what: '语速');
                              if (mounted) setState(() => _speedDrag = null);
                            },
                          ),
                        ),
                        Text('快 ',
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
                        Text(
                            '${(_speedDrag ?? p.ttsSpeed).toStringAsFixed(1)}x',
                            style: TextStyle(
                                fontSize: XiType.label, color: xi.text)),
                      ]),
                      Text('语速对手机自带朗读和自定义声音的语音条生效；DeepSeek 和自备服务不吃这个设置',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                    ]),
              ),
              const Xi3Section('语音聊天', trailing: '按住说话，不是打电话'),
              Xi3Card(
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
              const Xi3Section('听你说话'),
              _tile(
                icon: Icons.auto_mode_outlined,
                title: '自动识别',
                subtitle: '流式识别，边说边出字；优先用手机离线包',
                selected: !customHearOn,
                onTap: () => savePrefOrTell(context, () => p.setAsrMode('auto'),
                    what: '听你说话'),
              ),
              _tile(
                icon: Icons.download_outlined,
                title: '下载离线识别包',
                showCheck: false,
                trailing: Icon(Icons.chevron_right_rounded,
                    size: 20, color: xi.muted),
                subtitle: '下好后不用联网、不用钥匙，识别更稳',
                selected: false,
                onTap: () async {
                  final ok = await XiAudio.downloadSpeechModel();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(ok
                            ? '已让系统下载离线识别包，下好自动用'
                            : '这台手机系统不支持直接下载，先用在线流式识别')));
                  }
                },
              ),
              _tile(
                icon: Icons.cloud_outlined,
                title: '自定义识别',
                subtitle: (asr['baseURL'] ?? '').toString().isEmpty
                    ? (_offline ? '连上引擎后可配自己的识别服务' : '还没配，打开开关选个服务、填钥匙就行')
                    : (customHearOn ? '开着，正在用你配的识别' : '已配好，关着；打开就用它'),
                selected: customHearOn,
                showCheck: false,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if ((asr['baseURL'] ?? '').toString().isNotEmpty) ...[
                    Xi3Pill('修改',
                        kind: Xi3PillKind.outline,
                        onTap: () => _configure('asr')),
                    const SizedBox(width: 8),
                  ],
                  XiSwitch(
                    value: customHearOn,
                    onChanged: (v) {
                      if (!v) {
                        savePrefOrTell(context, () => p.setAsrMode('auto'),
                            what: '自定义识别');
                      } else if ((asr['baseURL'] ?? '').toString().isNotEmpty &&
                          asr['keyConfigured'] == true) {
                        savePrefOrTell(context, () => p.setAsrMode('openai'),
                            what: '自定义识别');
                      } else if (!_offline) {
                        _configure('asr');
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('引擎还没连上，配不了，先重试连接')));
                      }
                    },
                  ),
                ]),
                onTap: () {
                  if ((asr['baseURL'] ?? '').toString().isEmpty) {
                    if (!_offline) {
                      _configure('asr');
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('引擎还没连上，配不了，先重试连接')));
                    }
                  } else {
                    savePrefOrTell(context,
                        () => p.setAsrMode(customHearOn ? 'auto' : 'openai'),
                        what: '自定义识别');
                  }
                },
              ),
              Xi3Card(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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
                                  style:
                                      const TextStyle(fontSize: XiType.label)),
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
                    ]),
              ),
            ],
          );
        },
      ),
    ));
  }
}
