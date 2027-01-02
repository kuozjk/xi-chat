import 'dart:convert';
import 'package:flutter/semantics.dart';
import '../widgets/tr_text.dart';
import '../api/key_status.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_notify.dart';
import '../character/character.dart';
import '../character/template_model_choice.dart';
import '../character/template_avatar.dart';
import '../character/character_switch.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/tide_x_badge.dart';
import '../xi_paths.dart';
import 'account_page.dart';
import 'home_page.dart';
import 'model_page.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 首次进入：小白三步（选角色 → 填钥匙 → 开始聊），每步可跳过。
/// 用法模式收进第一步次级选择，偏好收进第三步可选区，不挡开始聊。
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
  String _mode = 'standard';
  bool _bindRecommended = false;
  bool _showAllTemplates = false;

  static const _perms = [
    ('read-only', '只看看', '只能看、查、说'),
    ('workspace-write', '先问我再动', '要改东西先问你'),
    ('danger-full-access', '放手干', '不用老问，自己兜着'),
  ];

  @override
  void initState() {
    super.initState();
    KeyStatus.I.addListener(_onKeyStatus);
    KeyStatus.I.refresh();
    _restoreDraft();
    _nameCtl.addListener(_saveDraft);
    _callCtl.addListener(_saveDraft);
  }

  bool _draftFailTold = false;

  /// 半路退出/被杀也不丢：每步选择落盘，下次打开接着选。
  /// 写盘失败（writeVerifiedSync 回 false 不抛错，以前没人看）
  /// 明说一次并给重试；打字时连着触发，只提示第一次，
  /// 存成功后清掉标记，下次再失败还会再说。
  bool _saveDraft() {
    final ok = XiPaths.writeVerifiedSync(
        'xi_welcome_draft.json',
        jsonEncode({
          'step': _step,
          'tpl': _tpl,
          'name': _nameCtl.text,
          'call': _callCtl.text,
          'nameEdited': _nameEdited,
          'perm': _perm,
          'notifyOn': _notifyOn,
          'voiceId': _voiceId,
          'mode': _mode,
          'draftVersion': 3,
        }));
    if (ok) {
      _draftFailTold = false;
    } else if (!_draftFailTold && mounted) {
      _draftFailTold = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('刚才的选择没存上，退出去可能要重选'),
        action: SnackBarAction(
            label: '重试',
            onPressed: () {
              _draftFailTold = false;
              _saveDraft();
            }),
      ));
    }
    return ok;
  }

  Future<void> _restoreDraft() async {
    try {
      final f = XiPaths.file('xi_welcome_draft.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !mounted) return;
      setState(() {
        final savedMode = (j['mode'] ?? '').toString();
        _mode =
            ['standard', 'simple', 'professional', 'blind'].contains(savedMode)
                ? savedMode
                : 'standard';
        final savedStep = (j['step'] as num?)?.toInt() ?? 0;
        final draftVersion = (j['draftVersion'] as num?)?.toInt() ?? 0;
        // 旧四屏草稿映射到三步：模式/角色->选角色，模型->填钥匙，偏好->开始聊。
        _step = draftVersion >= 3
            ? savedStep.clamp(0, 2)
            : (savedStep <= 1 ? 0 : savedStep - 1).clamp(0, 2);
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
    } catch (_) {
      // 草稿读坏了就从头选，但要明说，别让人以为自己记错了。
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('上次选的没读出来，从头选一下吧')));
      }
    }
  }

  void _onKeyStatus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    KeyStatus.I.removeListener(_onKeyStatus);
    _nameCtl.dispose();
    _callCtl.dispose();
    super.dispose();
  }

  /// 模式三件套一次落盘；没存上回 false，调用方明说+可重试，
  /// 不许界面显示选好了、重启又变回去。
  Future<bool> _applyMode(String mode) async {
    final ok = await AppPrefs.I.setUsageModes(
      simple: mode == 'simple' || mode == 'blind',
      professional: mode == 'professional',
      blind: mode == 'blind',
    );
    if (ok) {
      _mode = mode;
      _saveDraft();
    }
    return ok;
  }

  Future<void> _pickMode(String mode) async {
    final prev = _mode;
    setState(() => _mode = mode);
    final ok = await savePrefOrTell(context, () => _applyMode(mode),
        what: '用法模式');
    if (!mounted) return;
    if (!ok) {
      // 没存上：选中态退回原来的，也不播报「已选好」。
      setState(() => _mode = prev);
      return;
    }
    final label = switch (mode) {
      'professional' => '专业模式已选好',
      'blind' => '盲人模式已选好，界面会放大并保留朗读入口',
      'simple' => '简单大字模式已选好',
      _ => '标准模式已选好',
    };
    SemanticsService.sendAnnouncement(
        View.of(context), label, TextDirection.ltr);
  }

  Future<void> _pickTemplate(int i) async {
    final t = kCharacterTemplates[i];
    // AI娘模板二选一：绑定推荐模型 / 继续使用当前模型
    final bind = await askTemplateModelChoice(context, t);
    if (bind == null || !mounted) return;
    setState(() {
      _tpl = i;
      _bindRecommended = bind;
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
      _saveDraft();
    } else if (_step == 1) {
      setState(() => _step = 2);
      _saveDraft();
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
    // 落盘/权限任何一步失败都必须复位 _busy：以前保存失败直接 return、
    // 抛异常更没人接，按钮全锁死在欢迎页出不去。成功跳走才不复位。
    var navigated = false;
    try {
      navigated = await _finishInner();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('没存上，还在欢迎页'),
          action: SnackBarAction(label: '重试', onPressed: _finish),
        ));
      }
    } finally {
      if (!navigated && mounted) setState(() => _busy = false);
    }
  }

  /// 返回 true = 已跳去首页；false = 没存上留在欢迎页重试。
  Future<bool> _finishInner() async {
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
    // 欢迎页关了新消息提醒就真关：模式+通知+声音一次落盘，
    // 没存上就明说留在这里重试，不进首页假报设置好了。
    // （以前三个 setter 的返回值都没看，失败照样往下走。）
    final prefsOk = await AppPrefs.I.setWelcomePrefs(
      notifyNew: _notifyOn,
      simple: _mode == 'simple' || _mode == 'blind',
      professional: _mode == 'professional',
      blind: _mode == 'blind',
      ttsMode: _voiceId,
    );
    if (!prefsOk) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('欢迎页的选择没存上，还在欢迎页'),
          action: SnackBarAction(label: '重试', onPressed: _finish),
        ));
      }
      return false;
    }
    if (!await CharacterStore.I.save()) {
      // 没落盘就不假装设置好了、也不标记看过欢迎页，留在这里重试
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('角色没存上，还在欢迎页'),
          action: SnackBarAction(label: '重试', onPressed: _finish),
        ));
      }
      return false;
    }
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
      // 离线选的权限不丢：存待办，引擎连上自动补上（见 XiAutoLogin）。
      // 待办没存上（writeVerified 回 false 不抛错，以前被吞）
      // 就明说留在这里重试，不让权限选择悄悄丢掉。
      final pendingOk = await XiPaths.writeVerified(
          'xi_pending_permission', _perms[_perm].$1);
      if (!pendingOk) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: const Text('权限选择没存上，还在欢迎页'),
            action: SnackBarAction(label: '重试', onPressed: _finish),
          ));
        }
        return false;
      }
    }
    // 「看过欢迎页」没存上就不能进首页假报完成：下次打开还会
    // 弹欢迎页。留在这里重试；草稿删不掉无妨（seen 已落盘
    // 就不会再读草稿），不挡完成。
    if (!await XiPaths.writeVerified('xi_welcome_seen', '1')) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('没存上，还在欢迎页'),
          action: SnackBarAction(label: '重试', onPressed: _finish),
        ));
      }
      return false;
    }
    try {
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
    } catch (_) {}
    if (!mounted) return true;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(
            builder: (_) => const HomePage(openChatOnStart: true)));
    return true;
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
                if (t.avatarAsset.isNotEmpty)
                  // 官方模板「汐」定版头像
                  ClipOval(
                    child: TemplateAvatar(
                        asset: t.avatarAsset,
                        size: 36,
                        semanticLabel: '${t.name}头像'),
                  )
                else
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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

  Widget _modePicker() {
    final xi = context.xi;
    final detail = switch (_mode) {
      'simple' => '简单大字：字放大，复杂入口先收起来。',
      'professional' => '专业模式：工作区、插件、任务和诊断入口打开。',
      'blind' => '盲人模式：大字、大按钮、重点朗读，配合读屏软件。',
      _ => '标准模式：正常界面，适合大多数人。',
    };
    return TideCard(
      padding: const EdgeInsets.all(XiSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('用法模式（可跳过，之后在设置里改）',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: xi.text)),
          const SizedBox(height: 10),
          _chips<String>(
            const [
              ('standard', '标准模式'),
              ('simple', '简单大字'),
              ('professional', '专业模式'),
              ('blind', '盲人模式'),
            ],
            _mode,
            _pickMode,
          ),
          const SizedBox(height: 8),
          Text(detail, style: TextStyle(fontSize: 12, color: xi.muted)),
        ],
      ),
    );
  }

  String get _keyStatusText => switch (KeyStatus.I.state) {
        KeyState.ok => '钥匙已配好，可以开始聊了。',
        KeyState.pendingSync => KeyStatus.I.reminderText.isEmpty
            ? '钥匙填好了，还没同步到引擎；连上会自动同步。'
            : KeyStatus.I.reminderText,
        KeyState.missing => KeyStatus.I.reminderText.isEmpty
            ? '还没填钥匙：点下面填一把，或先跳过，之后在设置 → 模型里补。'
            : KeyStatus.I.reminderText,
        KeyState.unknown => '还没确认有没有钥匙：可以点下面填，或先跳过开始聊。',
      };

  Future<void> _openKeyPage(Widget page) async {
    FocusScope.of(context).unfocus();
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    await KeyStatus.I.refresh();
    if (mounted) setState(() {});
  }

  Widget _stepBody() {
    final xi = context.xi;
    if (_step == 0) {
      final shownTemplates = _showAllTemplates
          ? kCharacterTemplates.length
          : (kCharacterTemplates.length < 8
              ? kCharacterTemplates.length
              : 8);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('第 1 步 · 选角色',
              style: TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w700, color: xi.text)),
          const SizedBox(height: 6),
          Text('三步就能聊：选角色 → 填钥匙 → 开始聊。每步都能跳过。',
              style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 16),
          _modePicker(),
          const SizedBox(height: 18),
          Text('创建角色',
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w700, color: xi.text)),
          const SizedBox(height: 6),
          Text('选择一个模板，开始定制你的专属伙伴',
              style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 14),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: 118 *
                    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6)),
            itemCount: shownTemplates,
            itemBuilder: (context, i) => _tplCard(context, i),
          ),
          if (kCharacterTemplates.length > shownTemplates ||
              _showAllTemplates)
            Align(
              alignment: Alignment.center,
              child: TextButton(
                onPressed: () =>
                    setState(() => _showAllTemplates = !_showAllTemplates),
                child: Text(_showAllTemplates
                    ? '收起模板'
                    : '更多模板（还有 ${kCharacterTemplates.length - shownTemplates} 个）'),
              ),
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
          const Text('第 2 步 · 填钥匙',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
              _bindRecommended &&
                      kCharacterTemplates[_tpl].recommendedLabel.isNotEmpty
                  ? '你选了绑定推荐模型：${kCharacterTemplates[_tpl].recommendedLabel}，在下面填那家的钥匙；没有可以先跳过，以后再填。'
                  : '模型费用由你自己的账号/钥匙承担，XiCore 不提供额度。选一个方式接上，之后也能在「设置 → 模型」里改。',
              style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
          const SizedBox(height: 14),
          TideCard(
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                    KeyStatus.I.state == KeyState.ok
                        ? Icons.check_circle_rounded
                        : Icons.key_rounded,
                    size: 20,
                    color: KeyStatus.I.state == KeyState.ok
                        ? xi.primary
                        : xi.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(_keyStatusText,
                      style: TextStyle(
                          fontSize: 13, height: 1.45, color: xi.text)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TideCard(
            onTap: () => _openKeyPage(const AccountPage()),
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
            onTap: () => _openKeyPage(const ModelPage()),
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
                      Text('选服务后点「去拿钥匙 ↗」拿钥匙，回来粘贴保存',
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: xi.muted, size: 18),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('没有钥匙也能先跳过看界面；要让角色回话，再去设置 → 模型补。保存失败会在模型页点名是钥匙、引擎还是网络。',
              style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        ],
      );
    }
    final t = kCharacterTemplates[_tpl];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('第 3 步 · 开始聊',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('点下面「开始聊」就直接进和${_nameCtl.text.trim().isEmpty ? t.name : _nameCtl.text.trim()}的聊天。下面的偏好可改可跳过。',
            style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        const SizedBox(height: 16),
        TideCard(
          padding: const EdgeInsets.all(XiSpace.lg),
          child: Row(
            children: [
              if (t.avatarAsset.isNotEmpty)
                ClipOval(
                  child: TemplateAvatar(
                      asset: t.avatarAsset,
                      size: 52,
                      semanticLabel: '${t.name}头像'),
                )
              else
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: xi.primary.withValues(alpha: 0.18),
                  ),
                  child: Text(t.relation.substring(0, 1),
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: xi.primary)),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        _nameCtl.text.trim().isEmpty
                            ? t.name
                            : _nameCtl.text.trim(),
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 3),
                    Text(_keyStatusText,
                        style: TextStyle(
                            fontSize: 12, height: 1.4, color: xi.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Text('偏好一次选完（可选）',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: xi.text)),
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
        Text('角色声音（手机自带只能朗读，另外两种能发语音条）', style: TextStyle(fontSize: 12, height: 1.4, color: xi.muted)),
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
                onTap: () {
                  setState(() => _perm = i);
                  _saveDraft();
                },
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
        TideCard(
          padding: const EdgeInsets.symmetric(
              horizontal: XiSpace.lg, vertical: XiSpace.md),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() => _notifyOn = !_notifyOn);
              _saveDraft();
            },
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
                  onChanged: (v) {
                    setState(() => _notifyOn = v);
                    _saveDraft();
                  },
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
                  const TideXBadge(size: 36),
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
                  label: _step == 2 ? '开始聊' : (_step == 0 ? '下一步：填钥匙' : '下一步：开始聊'),
                  onTap: _busy ? null : _next,
                ),
              ),
            ),
            if (_step == 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GestureDetector(
                  onTap: _busy ? null : _useDefault,
                  child: Text('先用汐也行',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                ),
              ),
          ],
        ),
      ),
    ));
  }
}
