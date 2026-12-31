import 'dart:convert';
import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_notify.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../xi_paths.dart';
import 'account_page.dart';
import 'home_page.dart';
import 'model_page.dart';
import '../widgets/glass.dart';

/// 首次进入：3 屏引导（关系/称呼 → 模型 → 偏好），每屏可跳过用默认。
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  int _step = 0;
  int _tpl = 0;
  final _nameCtl = TextEditingController(text: kCharacterTemplates.first.name);
  final _callCtl = TextEditingController(text: '你');
  bool _nameEdited = false;
  int _perm = 1;
  bool _notifyOn = true;
  bool _busy = false;
  String _voiceId = 'system';

  static const _perms = [
    ('read-only', '只看看', '只能看、查、说'),
    ('workspace-write', '先问我再动', '要改东西先问你'),
    ('danger-full-access', '放手干', '不用老问，自己兜着'),
  ];

  @override
  void initState() {
    super.initState();
    _restoreDraft();
    _nameCtl.addListener(_saveDraft);
    _callCtl.addListener(_saveDraft);
  }

  /// 半路退出/被杀也不丢：每步选择落盘，下次打开接着选。
  void _saveDraft() {
    try {
      XiPaths.file('xi_welcome_draft.json').writeAsStringSync(jsonEncode({
        'step': _step,
        'tpl': _tpl,
        'name': _nameCtl.text,
        'call': _callCtl.text,
        'nameEdited': _nameEdited,
        'perm': _perm,
        'notifyOn': _notifyOn,
        'voiceId': _voiceId,
      }), flush: true);
    } catch (_) {}
  }

  Future<void> _restoreDraft() async {
    try {
      final f = XiPaths.file('xi_welcome_draft.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !mounted) return;
      setState(() {
        _step = ((j['step'] as num?)?.toInt() ?? 0).clamp(0, 2);
        _tpl = ((j['tpl'] as num?)?.toInt() ?? 0)
            .clamp(0, kCharacterTemplates.length - 1);
        if ((j['name'] ?? '').toString().isNotEmpty) {
          _nameCtl.text = j['name'].toString();
        }
        if ((j['call'] ?? '').toString().isNotEmpty) {
          _callCtl.text = j['call'].toString();
        }
        _nameEdited = j['nameEdited'] == true;
        _perm = ((j['perm'] as num?)?.toInt() ?? 1).clamp(0, 2);
        _notifyOn = j['notifyOn'] != false;
        _voiceId = (j['voiceId'] ?? 'system').toString();
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _callCtl.dispose();
    super.dispose();
  }

  void _pickTemplate(int i) async {
    final t = kCharacterTemplates[i];
    if (t.adultOnly) {
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => XiDialog(
          icon: Icons.verified_user_outlined,
          title: const Text('确认一下'),
          content: const Text('这个模板是伴侶向的内容，只适合成年人。确认你已经成年并愿意继续吗？'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('算了')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('我已成年，继续')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    setState(() {
      _tpl = i;
      if (!_nameEdited) _nameCtl.text = t.name;
    });
    _saveDraft();
  }

  void _next() {
    if (_step < 2) {
      setState(() => _step++);
      _saveDraft();
    } else {
      _finish();
    }
  }

  Future<void> _skip() async {
    if (_step == 0) {
      setState(() {
        _tpl = 0;
        _nameCtl.text = kCharacterTemplates.first.name;
        _callCtl.text = '你';
        _step = 1;
      });
    } else if (_step == 1) {
      setState(() => _step = 2);
    } else {
      setState(() {
        _perm = 1;
        _notifyOn = false;
      });
      await _finish();
    }
  }

  void _useDefault() {
    setState(() {
      _tpl = 0;
      _nameCtl.text = kCharacterTemplates.first.name;
      _callCtl.text = '你';
    });
    _next();
  }

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    final t = kCharacterTemplates[_tpl];
    final name = _nameCtl.text.trim().isEmpty ? t.name : _nameCtl.text.trim();
    final call = _callCtl.text.trim().isEmpty ? '你' : _callCtl.text.trim();
    CharacterStore.I.profile = CharacterProfile(
      templateId: t.id,
      name: name,
      callUser: call,
      selfCall: t.selfCall,
      personaText: t.body,
      voiceId: _voiceId,
    );
    await AppPrefs.I.setTtsMode(_voiceId);
    // 欢迎页关了新消息提醒就真关：落盘到通知开关，之后不弹也不再要权限
    await AppPrefs.I.setNotifyNew(_notifyOn);
    await CharacterStore.I.save();
    if (_notifyOn) await XiNotify.request();
    var permApplied = false;
    try {
      await XiAutoLogin.ensure();
      if (XiApi.I.loggedIn) {
        await XiApi.I.setPermission(_perms[_perm].$1);
        permApplied = true;
        await CharacterStore.I.applyToEngine(force: true);
      }
    } catch (_) {}
    if (!permApplied) {
      // 离线选的权限不丢：存待办，引擎连上自动补上（见 XiAutoLogin）
      try {
        await XiPaths.file('xi_pending_permission')
            .writeAsString(_perms[_perm].$1, flush: true);
      } catch (_) {}
    }
    try {
      await XiPaths.file('xi_welcome_seen').writeAsString('1', flush: true);
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const HomePage()));
  }

  Widget _dots() {
    final xi = context.xi;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 3; i++)
          Container(
            width: i == _step ? 22 : 8,
            height: 8,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: i == _step ? xi.primary : xi.line,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }

  Widget _tplCard(BuildContext context, int i) {
    final xi = context.xi;
    final t = kCharacterTemplates[i];
    final selected = i == _tpl;
    return GestureDetector(
      onTap: () => _pickTemplate(i),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? xi.soft : xi.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color: selected ? xi.primary : xi.line,
              width: selected ? 1.2 : 0.6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: xi.primary.withValues(alpha: 0.18),
                  ),
                  child: Text(
                      t.relation.isEmpty ? '?' : t.relation.substring(0, 1),
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: xi.primary)),
                ),
                const Spacer(),
                if (selected)
                  Icon(Icons.check_circle_rounded, size: 18, color: xi.primary),
              ],
            ),
            const Spacer(),
            Text(t.relation,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700, color: xi.text)),
            const SizedBox(height: 4),
            Text(t.desc,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: xi.muted)),
          ],
        ),
      ),
    );
  }

  Widget _chips<T>(
      List<(T, String)> options, T selected, ValueChanged<T> onTap) {
    final xi = context.xi;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in options)
          GestureDetector(
            onTap: () => onTap(o.$1),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: BoxDecoration(
                gradient: o.$1 == selected
                    ? LinearGradient(colors: [xi.primary, xi.accent])
                    : null,
                color: o.$1 == selected ? null : xi.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                    color: o.$1 == selected ? xi.primary : xi.line, width: 0.8),
              ),
              child: Text(o.$2,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          o.$1 == selected ? FontWeight.w600 : FontWeight.w400,
                      color: o.$1 == selected ? xi.onMine : xi.text)),
            ),
          ),
      ],
    );
  }

  Widget _stepBody() {
    final xi = context.xi;
    if (_step == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('创建角色',
              style: TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w700, color: xi.text)),
          const SizedBox(height: 6),
          Text('选择一个模板，开始定制你的专属伙伴',
              style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 18),
          GridView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: 104 *
                    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6)),
            children: [
              for (var i = 0; i < kCharacterTemplates.length; i++)
                _tplCard(context, i),
            ],
          ),
          const SizedBox(height: 16),
          Text('怎么称呼你？', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            decoration: BoxDecoration(
              color: xi.surface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: xi.line, width: 0.7),
            ),
            child: TextField(
              controller: _callCtl,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: '你（可以自己填）',
                hintStyle: TextStyle(fontSize: 14, color: xi.muted),
                suffixIcon:
                    Icon(Icons.edit_outlined, size: 18, color: xi.primary),
              ),
            ),
          ),
        ],
      );
    }
    if (_step == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('接上模型',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('选一个方式接上，之后也能在「我 → 模型」里改',
              style: TextStyle(fontSize: 12, color: xi.muted)),
          const SizedBox(height: 18),
          TideCard(
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AccountPage())),
            child: Row(
              children: [
                TideIconCircle(child: Icon(Icons.key_rounded, size: 16)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('用 DeepSeek 账号登录',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('在浏览器里登录，密码不经过 App',
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: xi.muted, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 10),
          TideCard(
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const ModelPage())),
            child: Row(
              children: [
                TideIconCircle(child: Icon(Icons.tune_rounded, size: 16)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('填钥匙 / 自定义服务',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('官方、订阅、自定义、本地都能接',
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: xi.muted, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('跳过也没关系，之后在 设置 → 模型 里配。',
              style: TextStyle(fontSize: 12, color: xi.muted)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('偏好一次选完',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('之后都能在「我」和「设置」里改',
            style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 18),
        Text('TA 叫什么名字', style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 6),
        TextField(
          controller: _nameCtl,
          onChanged: (_) => _nameEdited = true,
          decoration: const InputDecoration(hintText: '名字（可改）'),
        ),
        const SizedBox(height: 18),
        Text('朗读', style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 8),
        _chips<String>(
            kVoiceOptions, _voiceId, (v) => setState(() => _voiceId = v)),
        const SizedBox(height: 18),
        Text('默认权限', style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < _perms.length; i++)
              GestureDetector(
                onTap: () { setState(() => _perm = i); _saveDraft(); },
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    gradient: i == _perm
                        ? LinearGradient(colors: [xi.primary, xi.accent])
                        : null,
                    color: i == _perm ? null : xi.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                        color: i == _perm ? xi.primary : xi.line, width: 0.8),
                  ),
                  child: Text(_perms[i].$2,
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              i == _perm ? FontWeight.w600 : FontWeight.w400,
                          color: i == _perm ? xi.onMine : xi.text)),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(_perms[_perm].$3, style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 16),
        // 与全应用一致的开关行（整行可点），不用 SwitchListTile
        TideCard(
          padding: const EdgeInsets.symmetric(
              horizontal: XiSpace.lg, vertical: XiSpace.md),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () { setState(() => _notifyOn = !_notifyOn); _saveDraft(); },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('新消息提醒',
                          style: TextStyle(
                              fontSize: XiType.body,
                              fontWeight: FontWeight.w500,
                              color: xi.text)),
                      const SizedBox(height: XiSpace.xs),
                      Text('通知栏提醒，可以之后再改',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                    ],
                  ),
                ),
                const SizedBox(width: XiSpace.sm),
                XiSwitch(
                  value: _notifyOn,
                  onChanged: (v) { setState(() => _notifyOn = v); _saveDraft(); },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
              child: Row(
                children: [
                  TideIconCircle(
                      size: 36,
                      child: Text(
                          initialOf(_nameCtl.text.trim().isEmpty
                              ? '角'
                              : _nameCtl.text.trim()),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700))),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('XiCore',
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      Text(XiBrand.tagline,
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: _stepBody(),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _dots(),
              TextButton(
                  onPressed: _busy ? null : _skip, child: const Text('跳过'))
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: SizedBox(
                width: double.infinity,
                child: TidePillButton(
                  label: _step == 2 ? '开始用 XiCore' : '下一步',
                  onTap: _busy ? null : _next,
                ),
              ),
            ),
            if (_step == 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GestureDetector(
                  onTap: _busy ? null : _useDefault,
                  child: Text('先用温柔陪伴也行',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                ),
              ),
          ],
        ),
      ),
    ));
  }
}
