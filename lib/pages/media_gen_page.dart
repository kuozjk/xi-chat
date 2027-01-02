import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import '../audio/xi_audio.dart';

/// 生图 / 生视频一家预置：点一下自动填好协议、地址和模型名，只填钥匙。
/// 地址和模型藏在「高级设置」里（和模型配置页一样），一般不用改；
/// 模型名以各家最新文档为准；应用不内置、不共用任何人的钥匙。
class MediaGenPreset {
  final String id;
  final String name;
  final String protocol;
  final String baseUrl;
  final String model;
  final String keyUrl; // 官方拿钥匙页，空=无
  final String note; // 选这家前要知道的一句话，空=无
  const MediaGenPreset(
      this.id, this.name, this.protocol, this.baseUrl, this.model,
      {this.keyUrl = '', this.note = ''});
}

const List<MediaGenPreset> kImageGenPresets = [
  MediaGenPreset('kling', '可灵 Kling', 'kling-image',
      'https://api-beijing.klingai.com', 'kling-4.0',
      keyUrl: 'https://klingai.com/dev',
      note: '在可灵开放平台建 API Key；账号要有旗舰资源包或现金余额才能生成。'),
  MediaGenPreset('ark', '豆包 Seedream', 'openai-images',
      'https://ark.cn-beijing.volces.com/api/v3', 'doubao-seedream-4-0-250828',
      keyUrl: 'https://console.volcengine.com/ark'),
  MediaGenPreset('dashscope', '通义万相', 'dashscope-image',
      'https://dashscope.aliyuncs.com', 'wanx2.1-t2i-turbo',
      keyUrl: 'https://bailian.console.aliyun.com'),
  MediaGenPreset('siliconflow', '硅基流动', 'openai-images',
      'https://api.siliconflow.cn/v1', 'black-forest-labs/FLUX.1-schnell',
      keyUrl: 'https://cloud.siliconflow.cn/account/ak'),
  MediaGenPreset('minimax', '海螺 MiniMax', 'minimax-image',
      'https://api.minimaxi.com/v1', 'image-01',
      keyUrl: 'https://platform.minimaxi.com'),
  MediaGenPreset('vidu', 'Vidu', 'vidu-image', 'https://api.vidu.com',
      'viduq2',
      keyUrl: 'https://platform.vidu.com'),
  MediaGenPreset('zhipu', '智谱 CogView', 'openai-images',
      'https://open.bigmodel.cn/api/paas/v4', 'cogview-4',
      keyUrl: 'https://open.bigmodel.cn/usercenter/apikeys'),
  MediaGenPreset('hunyuan', '腾讯混元', 'hunyuan-image',
      'https://tokenhub.tencentmaas.com', 'hy-image-v3',
      keyUrl: 'https://console.cloud.tencent.com/tokenhub',
      note: '钥匙在腾讯云 TokenHub 里建，先开通混元生图服务。'),
  MediaGenPreset('sensenova', '商汤 SenseNova', 'sensenova-image',
      'https://token.sensenova.cn/v1', 'sensenova-u1-fast',
      keyUrl: 'https://platform.sensenova.cn'),
  MediaGenPreset('stepfun', '阶跃 StepFun', 'stepfun-image',
      'https://api.stepfun.com/v1', 'step-image-edit-2',
      keyUrl: 'https://platform.stepfun.com'),
  MediaGenPreset('openai', 'OpenAI', 'openai-images',
      'https://api.openai.com/v1', 'gpt-image-1',
      keyUrl: 'https://platform.openai.com/api-keys'),
  MediaGenPreset('gemini', 'Google Gemini', 'gemini-image',
      'https://generativelanguage.googleapis.com', 'gemini-2.5-flash-image',
      keyUrl: 'https://aistudio.google.com/apikey'),
  MediaGenPreset('xai', 'xAI Grok', 'openai-images', 'https://api.x.ai/v1',
      'grok-2-image',
      keyUrl: 'https://console.x.ai'),
  MediaGenPreset('custom', '其他服务', 'openai-images', '', ''),
];

const List<MediaGenPreset> kVideoGenPresets = [
  MediaGenPreset('kling', '可灵 Kling', 'kling-video',
      'https://api-beijing.klingai.com', 'kling-4.0',
      keyUrl: 'https://klingai.com/dev',
      note: '在可灵开放平台建 API Key；账号要有旗舰资源包或现金余额才能生成。'),
  MediaGenPreset(
      'ark',
      '豆包 Seedance',
      'ark-video',
      'https://ark.cn-beijing.volces.com/api/v3',
      'doubao-seedance-1-0-pro-250528',
      keyUrl: 'https://console.volcengine.com/ark'),
  MediaGenPreset('dashscope', '通义万相', 'dashscope-video',
      'https://dashscope.aliyuncs.com', 'wan2.2-t2v-plus',
      keyUrl: 'https://bailian.console.aliyun.com'),
  MediaGenPreset('siliconflow', '硅基流动', 'siliconflow-video',
      'https://api.siliconflow.cn/v1', 'Wan-AI/Wan2.2-T2V-A14B',
      keyUrl: 'https://cloud.siliconflow.cn/account/ak'),
  MediaGenPreset('minimax', '海螺 Hailuo', 'minimax-video',
      'https://api.minimaxi.com/v1', 'MiniMax-Hailuo-2.3',
      keyUrl: 'https://platform.minimaxi.com',
      note: '海螺只出 6 秒或 10 秒：选 5 秒会按 6 秒生成。'),
  MediaGenPreset('vidu', 'Vidu', 'vidu-video', 'https://api.vidu.com',
      'viduq2',
      keyUrl: 'https://platform.vidu.com'),
  MediaGenPreset('pixverse', 'PixVerse', 'pixverse-video',
      'https://app-api.pixverse.ai', 'v6',
      keyUrl: 'https://platform.pixverse.ai',
      note: '钥匙在 PixVerse 开放平台建，API 额度和网页会员不通用。'),
  MediaGenPreset('zhipu', '智谱 CogVideoX', 'zhipu-video',
      'https://open.bigmodel.cn/api/paas/v4', 'cogvideox-3',
      keyUrl: 'https://open.bigmodel.cn/usercenter/apikeys'),
  MediaGenPreset('hunyuan', '腾讯混元', 'hunyuan-video',
      'https://tokenhub.tencentmaas.com', 'hy-video-v1.5',
      keyUrl: 'https://console.cloud.tencent.com/tokenhub',
      note: '钥匙在腾讯云 TokenHub 里建；混元视频固定 5 秒。'),
  MediaGenPreset('openai', 'OpenAI Sora', 'openai-videos',
      'https://api.openai.com/v1', 'sora-2',
      keyUrl: 'https://platform.openai.com/api-keys'),
  MediaGenPreset('gemini', 'Google Veo', 'gemini-video',
      'https://generativelanguage.googleapis.com', 'veo-3.0-generate-001',
      keyUrl: 'https://aistudio.google.com/apikey'),
  MediaGenPreset('custom', '其他服务', 'openai-videos', '', ''),
];

typedef MediaGenLoader = Future<Map<String, dynamic>> Function();
typedef MediaGenSaver = Future<void> Function(Map<String, dynamic> body);
typedef MediaGenDeleter = Future<void> Function(String kind);

/// 生图生视频配置页：引擎负责适配各家协议，生成靠用户自己填的模型服务，
/// 费用走用户自己的账号。图片、视频各一份配置，互不影响。
class MediaGenPage extends StatefulWidget {
  final MediaGenLoader? loader;
  final MediaGenSaver? saver;
  final MediaGenDeleter? deleter;
  const MediaGenPage({super.key, this.loader, this.saver, this.deleter});

  @override
  State<MediaGenPage> createState() => _MediaGenPageState();
}

class _KindForm {
  String provider = '';
  String protocol = '';
  final base = TextEditingController();
  final model = TextEditingController();
  final key = TextEditingController();
  bool hasConfig = false; // 地址/模型/协议存了
  bool keyConfigured = false; // 引擎凭据里真有钥匙
  String keyMasked = '';
  bool saving = false;
  bool clearing = false;
  bool advanced = false; // 地址/模型藏高级里，只有其他服务/改过才展开
  // 没钥匙不算已配置，生成时必然报错，不能提前假报
  bool get configured => hasConfig && keyConfigured;
  bool get missingKey => hasConfig && !keyConfigured;
  void dispose() {
    base.dispose();
    model.dispose();
    key.dispose();
  }
}

class _MediaGenPageState extends State<MediaGenPage> {
  final _image = _KindForm();
  final _video = _KindForm();
  bool _loading = true;
  bool _stale = true;
  final _gate = LoadGate();
  final _staleRetry = StaleRetry();

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngine);
    _load();
  }

  void _onEngine() {
    if (!mounted) return;
    setState(() {});
    if (EngineStatus.I.isConnected && _stale) _load();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngine);
    _image.dispose();
    _video.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _load({bool force = false}) async {
    final j = await _gate.run((gen, f) => _loadInner(gen, f), force: force);
    if (mounted && _stale && !_gate.busy && _staleRetry.claim()) {
      _load(force: true);
    }
    return j;
  }

  Future<Map<String, dynamic>?> _loadInner(int gen, bool force) async {
    if (widget.loader == null && !EngineStatus.I.isConnected) {
      try {
        await XiAutoLogin.ensure().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    try {
      final j = await (widget.loader?.call() ?? XiApi.I.mediaGen(force: force));
      if (!mounted || !_gate.isCurrent(gen)) return j;
      _fill(_image, j['image'], kImageGenPresets);
      _fill(_video, j['video'], kVideoGenPresets);
      setState(() {
        _loading = false;
        _stale = false;
      });
      return j;
    } catch (_) {
      if (mounted && _gate.isCurrent(gen)) {
        setState(() {
          _loading = false;
          _stale = true;
        });
      }
      return null;
    }
  }

  void _fill(_KindForm f, dynamic raw, List<MediaGenPreset> presets) {
    final m = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    f.provider = (m['provider'] ?? '').toString();
    f.protocol = (m['protocol'] ?? '').toString();
    f.base.text = (m['baseURL'] ?? '').toString();
    f.model.text = (m['model'] ?? '').toString();
    // 存的地址/模型和预置一模一样就藏进高级；改过或是其他服务才展开，
    // 不然用户改过的值会被藏起来看不见
    final preset = presets.where((p) => p.id == f.provider).firstOrNull;
    f.advanced = f.provider == 'custom' ||
        (f.base.text.isNotEmpty &&
            (preset == null ||
                preset.baseUrl != f.base.text ||
                preset.model != f.model.text));
    f.hasConfig = f.protocol.isNotEmpty &&
        f.base.text.trim().isNotEmpty &&
        f.model.text.trim().isNotEmpty;
    f.keyConfigured = m['keyConfigured'] == true;
    f.keyMasked = (m['keyMasked'] ?? '').toString();
  }

  String _human(Object e) =>
      e.toString().replaceFirst('Exception: ', '').trim();

  Future<void> _save(String kind, _KindForm f) async {
    if (f.protocol.isEmpty) {
      _snack('先选一家服务');
      return;
    }
    if (f.base.text.trim().isEmpty || f.model.text.trim().isEmpty) {
      setState(() => f.advanced = true);
      _snack('地址和模型名都要填，在高级设置里');
      return;
    }
    final enteredKey = f.key.text.trim();
    final expectKey = enteredKey.isNotEmpty || f.keyConfigured;
    setState(() => f.saving = true);
    try {
      final body = <String, dynamic>{
        'kind': kind,
        'provider': f.provider,
        'protocol': f.protocol,
        'baseURL': f.base.text.trim(),
        'model': f.model.text.trim(),
        if (enteredKey.isNotEmpty) 'apiKey': enteredKey,
      };
      if (widget.saver != null) {
        await widget.saver!(body);
      } else {
        await XiApi.I.mediaGenSave(body);
      }
      f.key.clear();
      // 回读验落盘：读回来的地址/模型/钥匙状态对上了才报保存好
      final j = await _load(force: true);
      if (!mounted) return;
      if (j == null) {
        _snack('保存请求发出了，但没读回确认，刷新看看存上没有');
        return;
      }
      final back = j[kind] is Map
          ? Map<String, dynamic>.from(j[kind] as Map)
          : <String, dynamic>{};
      final landed = (back['baseURL'] ?? '').toString() == body['baseURL'] &&
          (back['model'] ?? '').toString() == body['model'] &&
          (!expectKey || back['keyConfigured'] == true);
      if (!landed) {
        _snack('没存上，读回来的还是旧配置，再试一次');
        return;
      }
      _snack(expectKey
          ? (kind == 'video' ? '生视频保存好了' : '生图保存好了')
          : '地址存好了，还差钥匙，填了保存才能生成');
    } catch (e) {
      if (mounted) _snack('没保存上：${_human(e)}');
    } finally {
      if (mounted) setState(() => f.saving = false);
    }
  }

  Future<void> _clear(String kind, _KindForm f) async {
    if (f.clearing) return;
    final name = kind == 'video' ? '生视频' : '生图';
    final yes = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.key_off_outlined,
        danger: true,
        title: Text('清除$name配置？'),
        content: Text(
            '这家的地址、模型和钥匙都会删掉，删完聊天里就不能生成${kind == 'video' ? '视频' : '图片'}了，要重新填。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清除')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => f.clearing = true);
    try {
      if (widget.deleter != null) {
        await widget.deleter!(kind);
      } else {
        await XiApi.I.mediaGenDelete(kind);
      }
      final j = await _load(force: true);
      if (!mounted) return;
      if (j == null) {
        _snack('清除请求发出了，但没读回确认，刷新看看清掉没有');
        return;
      }
      final back = j[kind] is Map
          ? Map<String, dynamic>.from(j[kind] as Map)
          : <String, dynamic>{};
      final gone = back['keyConfigured'] != true &&
          (back['baseURL'] ?? '').toString().isEmpty &&
          (back['model'] ?? '').toString().isEmpty;
      if (!gone) {
        _snack('没清掉，配置还在，再试一次');
        return;
      }
      f.key.clear();
      _snack('$name配置清除了，钥匙也删掉了');
    } catch (e) {
      if (mounted) _snack('没清掉：${_human(e)}');
    } finally {
      if (mounted) setState(() => f.clearing = false);
    }
  }

  void _snack(String s) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Widget _field(String label, TextEditingController c,
      {String hint = '', bool obscure = false}) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.only(top: XiSpace.sm),
      child: TextField(
        controller: c,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(fontSize: XiType.body, color: xi.text),
        decoration: InputDecoration(
          labelText: tr(label),
          hintText: hint.isEmpty ? null : tr(hint),
          labelStyle: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
          hintStyle: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
          filled: true,
          fillColor: xi.soft,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(XiRadius.capsule),
            borderSide: BorderSide.none,
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
    );
  }

  MediaGenPreset? _presetOf(_KindForm f, List<MediaGenPreset> presets) =>
      presets.where((p) => p.id == f.provider).firstOrNull;

  Widget _kindCard({
    required String kind,
    required String title,
    required String subtitle,
    required IconData icon,
    required _KindForm f,
    required List<MediaGenPreset> presets,
  }) {
    final xi = context.xi;
    return TideCard(
      tier: XiGlassTier.hero,
      radius: XiRadius.hero,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          TideIconCircle(
              size: 36,
              child: Icon(icon, size: XiIconSize.md, color: xi.primary)),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: TextStyle(
                      fontSize: XiType.body,
                      fontWeight: FontWeight.w600,
                      color: xi.text)),
              Text(subtitle,
                  style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
            ]),
          ),
          TideCapsuleTag(
              f.configured
                  ? '已配置'
                  : (_stale || _loading)
                      ? '没确认到'
                      : (f.missingKey ? '还差钥匙' : '还没配置'),
              small: true,
              filled: f.configured),
        ]),
        const SizedBox(height: XiSpace.md),
        Text('选一家，点一下自动填好',
            style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
        const SizedBox(height: XiSpace.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in presets)
              Semantics(
                button: true,
                selected: f.provider == p.id,
                label: p.name,
                child: GestureDetector(
                  onTap: () => setState(() {
                    if (f.provider != p.id) {
                      // 切服务清旧钥匙，绝不把上一家的钥匙发给下一家
                      f.key.clear();
                      f.keyMasked = '';
                      f.keyConfigured = false;
                      f.hasConfig = false;
                    }
                    f.provider = p.id;
                    f.protocol = p.protocol;
                    // 切服务就换成这家的地址模型；其他服务清空，不留上一家的误存
                    f.base.text = p.baseUrl;
                    f.model.text = p.model;
                    // 预置的地址模型已自动填好，藏进高级；其他服务必须手填，展开
                    f.advanced = p.id == 'custom';
                  }),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: f.provider == p.id
                          ? const LinearGradient(colors: [
                              XiBrand.primaryGradA,
                              XiBrand.primaryGradB
                            ])
                          : null,
                      color: f.provider == p.id ? null : xi.soft,
                      borderRadius: BorderRadius.circular(XiRadius.capsule),
                      border: Border.all(
                          color: f.provider == p.id
                              ? Colors.transparent
                              : xi.line),
                    ),
                    child: Text(p.name,
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            fontWeight: FontWeight.w600,
                            color: f.provider == p.id ? xi.onMine : xi.text)),
                  ),
                ),
              ),
          ],
        ),
        // 只突出钥匙：地址和模型点预置就自动填好，藏在高级设置里
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: _field('你的钥匙', f.key,
                hint: f.keyMasked.isEmpty
                    ? '填你自己的钥匙'
                    : '已保存 ${f.keyMasked}，不填就不改',
                obscure: true),
          ),
          if (_presetOf(f, presets)?.keyUrl.isNotEmpty ?? false) ...[
            const SizedBox(width: XiSpace.sm),
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Semantics(
                button: true,
                label: '去拿钥匙',
                child: GestureDetector(
                  onTap: () =>
                      XiAudio.openUrl(_presetOf(f, presets)!.keyUrl),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: xi.soft,
                      borderRadius: BorderRadius.circular(XiRadius.capsule),
                      border: Border.all(color: xi.line),
                    ),
                    child: Text('去拿钥匙 ↗',
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                  ),
                ),
              ),
            ),
          ],
        ]),
        if ((_presetOf(f, presets)?.note ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: XiSpace.sm),
            child: Text(_presetOf(f, presets)!.note,
                style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => setState(() => f.advanced = !f.advanced),
            child: Text(f.advanced ? '收起高级设置' : '高级设置'),
          ),
        ),
        if (f.advanced) ...[
          _field('服务地址', f.base, hint: 'https://…'),
          _field('模型名', f.model, hint: '以服务商文档为准，可以改'),
        ],
        const SizedBox(height: XiSpace.md),
        Row(children: [
          Expanded(
            child: Text(
              f.configured
                  ? '聊天里点附件菜单就能生成'
                  : (_stale || _loading)
                      ? '配置还没确认到，引擎连上后这里会显示真的状态'
                      : f.missingKey
                          ? '还差钥匙，填了保存才能生成'
                          : '填好保存后聊天里就能生成',
              style: TextStyle(fontSize: XiType.caption, color: xi.muted),
            ),
          ),
          if (f.hasConfig || f.keyConfigured) ...[
            TextButton(
              onPressed:
                  (f.saving || f.clearing) ? null : () => _clear(kind, f),
              child: Text(f.clearing ? '清除中…' : '清除配置',
                  style: TextStyle(color: xi.danger)),
            ),
            const SizedBox(width: XiSpace.sm),
          ],
          TidePillButton(
            label: f.saving ? '保存中…' : '保存',
            onTap: (f.saving || _loading) ? null : () => _save(kind, f),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(
          title: Text('生图生视频',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
              XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
          children: [
            Text(
              '引擎已经把各家的生成方式都适配好了，你选一家、填自己的钥匙就能用。生成费用走你自己的账号，咱们不提供额度。',
              style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
            ),
            if (_loading || _stale) ...[
              const SizedBox(height: XiSpace.md),
              Text(
                _loading ? '正在读取配置…' : '引擎还没连上，配置暂时读不到，连上会自动刷新',
                style: TextStyle(fontSize: XiType.caption, color: xi.muted),
              ),
            ],
            TideSectionTitle('图片生成',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            _kindCard(
              kind: 'image',
              title: '生成图片',
              subtitle: '可灵、Seedream、万相、海螺、智谱等',
              icon: Icons.image_outlined,
              f: _image,
              presets: kImageGenPresets,
            ),
            TideSectionTitle('视频生成',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            _kindCard(
              kind: 'video',
              title: '生成视频',
              subtitle: '可灵、Seedance、万相、海螺、Vidu 等',
              icon: Icons.movie_outlined,
              f: _video,
              presets: kVideoGenPresets,
            ),
          ],
        ),
      ),
    );
  }
}

/// 哪些协议不吃尺寸/时长（引擎适配器里根本没传这个参数）：
/// 选了也不生效，界面必须明说并禁用，不能让用户以为选了有用。
bool mediaSizeIgnored(String protocol) => protocol == 'gemini-image';
// 硅基流动不传时长；腾讯混元固定 5 秒，选了也不生效
bool mediaDurationIgnored(String protocol) =>
    protocol == 'siliconflow-video' || protocol == 'hunyuan-video';

/// 聊天里生成图片/视频：写描述 → 真生成（轮询真实阶段）→ 附件回填输入框。
/// 没配置时如实提示并可跳去配置页，不假装能生成。
Future<Map<String, dynamic>?> showMediaGenerateDialog(
    BuildContext context, String kind) {
  return showGlassDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _MediaGenerateDialog(kind: kind),
  );
}

class _MediaGenerateDialog extends StatefulWidget {
  final String kind; // image / video
  const _MediaGenerateDialog({required this.kind});

  @override
  State<_MediaGenerateDialog> createState() => _MediaGenerateDialogState();
}

class _MediaGenerateDialogState extends State<_MediaGenerateDialog> {
  final _prompt = TextEditingController();
  String _size = '';
  int _duration = 5;
  bool _running = false;
  String _stage = '';
  String _error = '';
  bool _notConfigured = false;
  ForegroundPoller? _timer;
  String _protocol = ''; // 当前配置的协议；没拉到是空，提示按未知说
  bool _protocolKnown = false;

  bool get _isVideo => widget.kind == 'video';
  bool get _sizeIgnored => mediaSizeIgnored(_protocol);
  bool get _durationIgnored => mediaDurationIgnored(_protocol);

  @override
  void initState() {
    super.initState();
    _loadProtocol();
  }

  Future<void> _loadProtocol() async {
    try {
      final j = await XiApi.I.mediaGen();
      final cfg = j[widget.kind];
      if (!mounted) return;
      setState(() {
        _protocol = cfg is Map ? (cfg['protocol'] ?? '').toString() : '';
        _protocolKnown = true;
        if (_sizeIgnored) _size = '';
      });
    } catch (_) {
      if (mounted) setState(() => _protocolKnown = false);
    }
  }

  @override
  void dispose() {
    _timer?.dispose();
    _prompt.dispose();
    super.dispose();
  }

  String _human(Object e) =>
      e.toString().replaceFirst('Exception: ', '').trim();

  Future<void> _start() async {
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty) {
      setState(() => _error = '先写想生成什么');
      return;
    }
    setState(() {
      _running = true;
      _stage = '生成中';
      _error = '';
      _notConfigured = false;
    });
    try {
      final j = await XiApi.I.mediaGenGenerate({
        'kind': widget.kind,
        'prompt': prompt,
        if (_size.isNotEmpty) 'size': _size,
        if (_isVideo) 'duration': _duration,
      });
      final jobId = (j['jobId'] ?? '').toString();
      if (jobId.isEmpty) throw Exception('引擎没返回任务编号');
      // 生成在引擎那边跑；切后台暂停查进度，回前台立刻查一次。
      _timer?.dispose();
      _timer = ForegroundPoller(
          interval: const Duration(seconds: 2),
          onTick: () async {
        try {
          final r = await XiApi.I.mediaGenJob(jobId);
          final job = r['job'] is Map
              ? Map<String, dynamic>.from(r['job'] as Map)
              : <String, dynamic>{};
          if (!mounted) return;
          final status = (job['status'] ?? '').toString();
          if (status == 'done') {
            _timer?.dispose();
            final att = job['attachment'];
            Navigator.pop(
                context,
                att is Map
                    ? Map<String, dynamic>.from(att)
                    : <String, dynamic>{});
          } else if (status == 'failed') {
            _timer?.dispose();
            setState(() {
              _running = false;
              _error = (job['error'] ?? '生成失败').toString();
            });
          } else {
            setState(() => _stage = (job['stage'] ?? '生成中').toString());
          }
        } catch (e) {
          if (!mounted) return;
          _timer?.dispose();
          setState(() {
            _running = false;
            _error = _human(e);
          });
        }
          })
        ..start();
    } catch (e) {
      if (!mounted) return;
      final msg = _human(e);
      setState(() {
        _running = false;
        _error = msg;
        _notConfigured = msg.contains('还没配置');
      });
    }
  }

  Widget _chip(String label, bool selected, VoidCallback? onTap) {
    final xi = context.xi;
    final enabled = !_running && onTap != null;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            gradient: selected
                ? const LinearGradient(
                    colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
                : null,
            color: selected ? null : xi.soft,
            borderRadius: BorderRadius.circular(XiRadius.capsule),
            border: Border.all(
                color: selected ? Colors.transparent : xi.line),
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: XiType.bodySmall,
                  fontWeight: FontWeight.w600,
                  color:
                      !enabled ? xi.muted : (selected ? xi.onMine : xi.text))),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    // 统一 XiDialog：内容区可滚动，大字号/矮屏不溢出（原裸 AlertDialog 没滚动）
    return XiDialog(
      title: Text(_isVideo ? '生成视频' : '生成图片'),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        Row(children: [
          Text('画面描述',
              style: TextStyle(
                  fontSize: XiType.caption,
                  fontWeight: FontWeight.w600,
                  color: xi.muted)),
          const Spacer(),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _prompt,
            builder: (_, v, __) => Text('${v.text.trim().length} 字',
                style:
                    TextStyle(fontSize: XiType.caption, color: xi.muted)),
          ),
        ]),
        const SizedBox(height: XiSpace.sm),
        TextField(
          controller: _prompt,
          enabled: !_running,
          maxLines: 3,
          style: TextStyle(fontSize: XiType.body, color: xi.text),
          decoration: InputDecoration(
            hintText: _isVideo ? '比如：海浪拍着礁石，夕阳' : '比如：一只蓝色的鲸鱼在云里游',
            hintStyle: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
            filled: true,
            fillColor: xi.soft,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(XiRadius.bubble),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: XiSpace.md),
        if (_isVideo)
          Wrap(spacing: 8, children: [
            for (final d in [5, 10])
              _chip(
                  '$d 秒',
                  _duration == d,
                  _durationIgnored
                      ? null
                      : () => setState(() => _duration = d)),
          ])
        else
          Wrap(spacing: 8, children: [
            _chip(
                '方图',
                _size == '1024x1024',
                _sizeIgnored
                    ? null
                    : () => setState(() => _size = '1024x1024')),
            _chip(
                '横图',
                _size == '1536x1024',
                _sizeIgnored
                    ? null
                    : () => setState(() => _size = '1536x1024')),
            _chip(
                '竖图',
                _size == '1024x1536',
                _sizeIgnored
                    ? null
                    : () => setState(() => _size = '1024x1536')),
          ]),
        const SizedBox(height: XiSpace.sm),
        Text(
            _isVideo
                ? (_durationIgnored
                    ? '你现在用的这个视频服务不吃时长设置，选了也不生效，会按它自己的默认时长生成。'
                    : (_protocolKnown
                        ? '时长会传给服务；服务支不支持以它为准，生成的秒数可能略有出入。'
                        : '还没确认你用的服务支不支持时长，选了也可能按它默认来。'))
                : (_sizeIgnored
                    ? '你现在用的这个生图服务不吃尺寸设置，选了也不生效，会按它自己的默认尺寸生成。'
                    : (_protocolKnown
                        ? '尺寸会传给服务；服务支不支持以它为准，实际大小可能略有出入。'
                        : '还没确认你用的服务支不支持尺寸，选了也可能按它默认来。')),
            style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
        if (_running) ...[
          const SizedBox(height: XiSpace.md),
          Text('生成已经交出去了，关掉这个框不会取消：引擎会继续生成，可能继续扣你服务商的额度，生成好的也不会回到这里。',
              style: TextStyle(fontSize: XiType.caption, color: xi.muted)),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
                minHeight: 6,
                color: XiBrand.primaryGradA,
                backgroundColor: xi.soft),
          ),
          const SizedBox(height: XiSpace.sm),
          Row(children: [
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: XiSpace.sm),
            Expanded(
              child: Text(
                _isVideo ? '$_stage，视频要等一会儿…' : '$_stage…',
                style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
              ),
            ),
          ]),
        ],
        if (_error.isNotEmpty) ...[
          const SizedBox(height: XiSpace.md),
          Text(_error,
              style: TextStyle(fontSize: XiType.bodySmall, color: xi.danger)),
        ],
      ]),
      actions: [
        TextButton(
          onPressed: () async {
            final navigator = Navigator.of(context);
            if (_running) {
              // 明说取消不了：确认了才关，不让用户以为点算了就停了
              final ok = await showGlassDialog<bool>(
                context: context,
                builder: (ctx) => XiDialog(
                  title: const Text('关掉不会取消生成'),
                  content: const Text(
                      '生成已经交出去了，关掉这个框只是不再等它：引擎会继续生成，可能继续扣你服务商的额度，生成好的也不会回到这里。要继续等，还是关掉不管了？'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('继续等')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('关掉不管了')),
                  ],
                ),
              );
              if (ok != true || !mounted) return;
            }
            _timer?.dispose();
            navigator.pop();
          },
          child: Text(_running ? '关掉（不会取消）' : '算了'),
        ),
        if (_notConfigured)
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const MediaGenPage()));
            },
            child: const Text('去配置'),
          ),
        TidePillButton(
          label: _running ? '生成中…' : '开始生成',
          onTap: _running ? null : _start,
        ),
      ],
    );
  }
}
