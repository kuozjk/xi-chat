import '../widgets/tr_text.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../audio/xi_audio.dart';
import '../xi_paths.dart';
import '../picker/xi_picker.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import 'account_page.dart';
import 'accessibility_page.dart';
import 'notification_page.dart';
import 'life_assistant_page.dart';
import 'password_vault_page.dart';
import 'model_page.dart';
import 'tasks_page.dart';
import 'permission_page.dart';
import 'files_page.dart';
import 'plugins_page.dart';
import 'text_motion_page.dart';
import 'engine_page.dart';
import 'voice_page.dart';
import 'appearance_page.dart';
import 'about_page.dart';
import '../widgets/glass.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _ch = MethodChannel('xi/audio');
  String _ownStatus = '';
  String _engineState = '';
  String _modelLabel = '';
  String _permLabel = '';
  Timer? _enginePoll;
  bool? _accessibilityOn;
  bool? _proactive;
  bool _proactiveBusy = false;

  @override
  void initState() {
    super.initState();
    _loadProactive();
    _checkAccessibility();
    _loadTrailing();
    _refreshEngineStatus();
    _enginePoll = Timer.periodic(const Duration(seconds: 2), (_) {
      final s = _engineState;
      if (s.contains('失败') || s.contains('退出') || (s.contains('已就绪') || s.contains('已启动'))) return;
      if (s.isEmpty || s.contains('启动') || s.contains('准备') || s.contains('解包') || s.contains('铺设')) {
        _refreshEngineStatus();
      }
    });
  }

  @override
  void dispose() {
    _enginePoll?.cancel();
    super.dispose();
  }

  bool get _engineBusy {
    final s = _engineState;
    if (s.isEmpty) return false;
    if (s.contains('失败') || s.contains('退出') || (s.contains('已就绪') || s.contains('已启动')) || s.contains('没')) {
      return false;
    }
    return s.contains('开始') || s.contains('服务') || s.contains('启动') || s.contains('准备') || s.contains('解包') || s.contains('铺设') || s.contains('读取');
  }

  Future<void> _loadTrailing() async {
    try { await XiAutoLogin.ensure(); } catch (_) {}
    try {
      final j = await XiApi.I.currentModel();
      final sel = j['selected'];
      if (mounted && sel is Map) {
        final m = (sel['model'] ?? sel['provider'] ?? '').toString();
        setState(() => _modelLabel =
            m.length > 20 ? '${m.substring(0, 20)}…' : m);
      }
    } catch (_) {}
    try {
      final j = await XiApi.I.permission();
      final p = (j['current'] ?? '').toString();
      String label = '';
      if (p.contains('read')) label = '只看看';
      else if (p.contains('workspace')) label = '先问我再动';
      else if (p.contains('danger')) label = '放手干';
      if (mounted && label.isNotEmpty) setState(() => _permLabel = label);
    } catch (_) {}
  }

  Future<void> _refreshEngineStatus() async {
    try {
      final st = await _ch.invokeMethod<String>('getEngineStatus');
      if (!mounted) return;
      final s = (st ?? '').split('\n').first.trim();
      if (s.isNotEmpty) setState(() => _engineState = s);
    } catch (_) {}
  }

  Future<void> _checkAccessibility() async {
    try {
      final on = await _ch.invokeMethod<bool>('isAccessibilityEnabled');
      if (mounted) setState(() => _accessibilityOn = on == true);
    } catch (_) {}
  }

  Future<void> _openAccessibility() async {
    try {
      await _ch.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  Future<void> _loadProactive() async {
    try {
      await XiAutoLogin.ensure();
      final j = await XiApi.I.proactive();
      final p = j['proactive'];
      if (mounted) {
        setState(() => _proactive = p is Map && p['on'] == true);
      }
    } catch (_) {}
  }

  Future<void> _setProactive(bool v) async {
    if (_proactiveBusy) return;
    setState(() => _proactiveBusy = true);
    try {
      final j = await XiApi.I.setProactive(v);
      final p = j['proactive'];
      if (mounted) {
        setState(() => _proactive = p is Map && p['on'] == true);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(v ? '开了，会在早、中、晚主动找你' : '关了，不再主动打扰')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    } finally {
      if (mounted) setState(() => _proactiveBusy = false);
    }
  }

  Future<void> _startOwnEngine() async {
    try {
      try { await _ch.invokeMethod('requestNotifyPermission'); } catch (_) {}
      await _ch.invokeMethod('startOwnEngine');
      if (mounted) setState(() => _engineState = '正在启动…');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _refreshEngineStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('正在准备自带引擎（第一次解包要几分钟）。好了之后把引擎地址切到 3083 试试')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('启动没成：$e')));
      }
    }
  }

  Future<void> _exportHtml() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先连上引擎再导出')));
      return;
    }
    try {
      final html = await XiApi.I.exportHtml();
      final now = DateTime.now();
      final mm = now.month.toString().padLeft(2, '0');
      final dd = now.day.toString().padLeft(2, '0');
      final name = 'xi-chat-${now.year}$mm$dd.html';
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': name,
        'content': html,
        'mime': 'text/html',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(ok == true ? '导出好了' : '没保存')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出没成：$e')));
      }
    }
  }

  Future<void> _backupChat() async {
    await XiAutoLogin.ensure();
    if (!XiApi.I.loggedIn) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('先连上引擎（输一次暗号）再备份')));
      }
      return;
    }
    try {
      final j = await XiApi.I.exportChat();
      final now = DateTime.now();
      final mm = now.month.toString().padLeft(2, '0');
      final dd = now.day.toString().padLeft(2, '0');
      final name = 'xi-chat-backup-${now.year}$mm$dd.json';
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': name,
        'content': jsonEncode(j),
      });
      if (!mounted) return;
      final count = j['count'] ?? 0;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok == true ? '备份好了（$count 条消息）' : '没保存')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('备份没成：$e')));
      }
    }
  }

  Future<void> _fullBackup() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先连上引擎再备份')));
      return;
    }
    try {
      final j = await XiApi.I.backupAll();
      final content = const JsonEncoder.withIndent('  ').convert(j);
      final now = DateTime.now();
      final mm = now.month.toString().padLeft(2, '0');
      final dd = now.day.toString().padLeft(2, '0');
      final name = 'xi-chat-full-backup-${now.year}$mm$dd.json';
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': name,
        'content': content,
        'mime': 'application/json',
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok == true ? '完整备份存好了' : '没保存成')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('备份没成：$e')));
      }
    }
  }

  Future<void> _restoreBackup() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先连上引擎再恢复')));
      return;
    }
    final r = await XiPicker.pick('file');
    if (r == null || !mounted) return;
    try {
      final b64 = (r['base64'] ?? '').toString();
      if (b64.isEmpty) throw Exception('读不到文件内容');
      final text = utf8.decode(base64Decode(b64));
      final j = jsonDecode(text);
      if (j is! Map<String, dynamic>) throw Exception('不是小汐的备份文件');
      final res = await XiApi.I.restoreAll(j);
      final re = res['restored'];
      final m = re is Map ? re : const {};
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '恢复好了：记忆 ${m['memories'] ?? 0} 条 · 朋友圈 ${m['moments'] ?? 0} 条 · 人设 ${m['persona'] == true ? '已恢复' : '没改'}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('恢复没成：$e')));
      }
    }
  }

  Future<void> _askNotify() async {
    final ok = await XiNotify.request();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '通知权限开好了' : '没给通知权限')));
    }
  }

  Future<void> _openAppSettings() async {
    try {
      await _ch.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  Future<void> _pickRootfs() async {
    try {
      final ok = await _ch.invokeMethod<bool>('pickRootfs');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok == true
              ? '选好了，开始准备自带引擎（第一次解包要几分钟）'
              : '没选环境包')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('选取没成：$e')));
      }
    }
  }

  Future<void> _exportDiagnostics() async {
    String log = '';
    try {
      log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {}
    String status = '';
    try {
      status = await XiPaths.file('engine-status.txt').readAsString();
    } catch (_) {}
    final lines = log.split('\n');
    if (lines.length > 300) {
      log = lines.sublist(lines.length - 300).join('\n');
    }
    final sb = StringBuffer()
      ..writeln('DSH Chat 诊断（已做基础脱敏，发之前自己再看一眼）')
      ..writeln('时间: ${DateTime.now().toIso8601String()}')
      ..writeln('App 版本: 0.5.0 (197)')
      ..writeln('引擎状态: ${status.split('\n').first}')
      ..writeln('--- 引擎日志 ---')
      ..writeln(log);
    final clean = sb.toString().replaceAll(RegExp(r'[A-Za-z0-9_\-]{24,}'), '***');
    final b64 = base64Encode(utf8.encode(clean));
    final ok = await XiAudio.saveBytes('DSH-Chat-diagnostics.txt', 'text/plain', b64);
    if (mounted && !ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没存下来')));
    }
  }

  Future<void> _copyOwnToken() async {
    try {
      final tok = await _ch.invokeMethod<String>('getOwnToken');
      if (tok == null || tok.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('引擎还没起过，令牌还没生成')));
        }
        return;
      }
      await Clipboard.setData(ClipboardData(text: tok));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('令牌复制好了')));
      }
    } catch (_) {}
  }

  Future<void> _checkOwn() async {
    setState(() => _ownStatus = '正在检查…');
    try {
      final r = await http
          .get(Uri.parse('http://127.0.0.1:3083/'))
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _ownStatus = '有响应（HTTP ${r.statusCode}）');
    } catch (_) {
      if (mounted) setState(() => _ownStatus = '没起来（首次解包可能要几分钟，看通知栏）');
    }
  }

  Future<void> _showEngineLog() async {
    String log = '';
    try {
      log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {}
    if (!mounted) return;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('引擎日志（最后 60 行）'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(log.isEmpty ? '还没有日志' : log,
                style: const TextStyle(fontSize: 11, height: 1.4)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关')),
        ],
      ),
    );
  }

  Future<void> _pickBase() async {
    final picked = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('引擎地址'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3082'),
            child: const Text('3082 · 旧版引擎'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3083'),
            child: const Text('3083 · 自带引擎'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await XiApi.setBase(picked);
    String msg = '切好了，回消息页重新打开角色连接。';
    if (picked.endsWith('3083')) {
      try {
        final pin = await _ch.invokeMethod<String>('getOwnPin');
        if (pin != null && pin.isNotEmpty) {
          final ok = await XiApi.I.login(pin);
          msg = ok
              ? '切到自带引擎了，暗号也自动登上了。'
              : '切到自带引擎了，暗号 $pin 没登上，回聊天重输一下。';
        } else {
          msg = '切到自带引擎了，但引擎还没准备好暗号——等它起来（看通知栏）再切一次。';
        }
      } catch (_) {}
    }
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  String _themeLabel() {
    switch (ThemeController.I.mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '深色';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  String _scaleLabel() {
    final s = AppPrefs.I.textScale;
    if (s > 1.25) return '特大';
    if (s > 1.05) return '大';
    return '标准';
  }

  Widget _ic(BuildContext context, IconData icon) => TideIconCircle(
      child: Icon(icon, size: 16, color: context.xi.primary));

  Widget _line(BuildContext context) => Divider(
      height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  Widget _cardNav(BuildContext context, IconData icon, String title, String? subtitle, VoidCallback onTap, {String? trailing}) =>
      TideListTile(
        leading: _ic(context, icon),
        title: title,
        subtitle: subtitle,
        trailingText: trailing,
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('')),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
              child: Text('设置',
                  style: TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w700, color: xi.text)),
            ),
            TideSectionTitle('通用', padding: const EdgeInsets.fromLTRB(8, 10, 8, 6)),
            AnimatedBuilder(
              animation: Listenable.merge([ThemeController.I, AppPrefs.I]),
              builder: (_, __) => TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    _cardNav(context, Icons.auto_awesome_outlined, '外观', null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const AppearancePage())),
                        trailing: _themeLabel()),
                    _line(context),
                    _cardNav(context, Icons.text_fields_rounded, '字号与动效', null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const TextMotionPage())),
                        trailing: _scaleLabel()),
                  ],
                ),
              ),
            ),
            TideSectionTitle('模型与语音', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(context, Icons.diamond_outlined, '模型与渠道', null,
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const ModelPage()))
                          .then((_) => _loadTrailing()),
                      trailing: _modelLabel.isEmpty ? null : _modelLabel),
                  _line(context),
                  AnimatedBuilder(
                    animation: AppPrefs.I,
                    builder: (_, __) => _cardNav(context, Icons.graphic_eq_rounded, '语音', null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const VoicePage())),
                        trailing: AppPrefs.I.ttsLabel),
                  ),
                ],
              ),
            ),
            TideSectionTitle('通知', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: _cardNav(context, Icons.notifications_none_rounded, '新消息提醒', null,
                  () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const NotificationPage())),
                  trailing: '声音 · 震动'),
            ),
            TideSectionTitle('权限与隐私', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(context, Icons.verified_user_outlined, '权限', '只看看 / 先问我再动 / 放手干',
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => const PermissionPage()))
                          .then((_) => _loadTrailing()),
                      trailing: _permLabel.isEmpty ? null : _permLabel),
                  _line(context),
                  _cardNav(context, Icons.touch_app_outlined, '手机操控', null, _openAccessibility,
                      trailing: _accessibilityOn == true ? '已开启' : '未开启'),
                  _line(context),
                  _cardNav(context, Icons.lock_outline_rounded, '密码本', '默认关；打开后可帮你记网站密码',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PasswordVaultPage()))),
                  _line(context),
                  _cardNav(context, Icons.accessibility_new_rounded, '无障碍', '盲人模式、简单模式',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccessibilityPage()))),
                  _line(context),
                  _cardNav(context, Icons.favorite_border_rounded, '关心我的日常', '生活提醒等（默认关）',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const LifeAssistantPage()))),
                ],
              ),
            ),
            TideSectionTitle('引擎', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.memory_rounded,
                      '本机引擎',
                      null,
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const EnginePage())),
                      trailing: _engineState.isEmpty
                          ? '查看'
                          : ((_engineState.contains('已就绪') || _engineState.contains('已启动')) ? '运行中' : '查看')),
                  _line(context),
                  _cardNav(context, Icons.hub_outlined, '远程主机', null, () async {
                    await Clipboard.setData(const ClipboardData(text: 'http://127.0.0.1:3083'));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('地址复制好了')));
                    }
                  }, trailing: '127.0.0.1'),
                ],
              ),
            ),
            TideSectionTitle('像真人', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: EdgeInsets.zero,
              child: AnimatedBuilder(
                animation: AppPrefs.I,
                builder: (_, __) => Column(
                  children: [
                    SwitchListTile(
                      title: const Text('主动找你'),
                      subtitle: const Text('早、中、晚各一次；关了就不打扰'),
                      value: _proactive == true,
                      onChanged: _proactiveBusy ? null : (v) => _setProactive(v),
                    ),
                    _line(context),
                    SwitchListTile(
                      title: const Text('拍一拍'),
                      subtitle: const Text('双击聊天里对方的头像拍一拍'),
                      value: AppPrefs.I.patEnabled,
                      onChanged: (v) => AppPrefs.I.setPatEnabled(v),
                    ),
                    _line(context),
                    SwitchListTile(
                      title: const Text('分条显示'),
                      subtitle: const Text('长回复拆成几条慢慢发；关掉就整段显示'),
                      value: AppPrefs.I.splitReplies,
                      onChanged: (v) => AppPrefs.I.setSplitReplies(v),
                    ),
                    _line(context),
                    SwitchListTile(
                      title: const Text('发语音条'),
                      subtitle: const Text('说话时直接发录音，不转成文字'),
                      value: AppPrefs.I.voiceAsMessage,
                      onChanged: (v) => AppPrefs.I.setVoiceAsMessage(v),
                    ),
                    _line(context),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text('回复节奏',
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: xi.text)),
                          ),
                          SegmentedButton<double>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: 0.6, label: Text('快')),
                              ButtonSegment(value: 1.0, label: Text('标准')),
                              ButtonSegment(value: 1.4, label: Text('慢')),
                            ],
                            selected: {AppPrefs.I.replyPace},
                            onSelectionChanged: (v) => AppPrefs.I.setReplyPace(v.first),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            TideSectionTitle('数据', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(context, Icons.account_circle_outlined, '账号', 'DeepSeek 登录',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccountPage()))),
                  _line(context),
                  _cardNav(context, Icons.save_alt_rounded, '备份聊天记录', '导出成 JSON 文件，存在自己选的位置', _backupChat),
                  _line(context),
                  _cardNav(context, Icons.language_rounded, '导出成网页（HTML）', '能直接用浏览器打开看', _exportHtml),
                  _line(context),
                  _cardNav(context, Icons.backup_outlined, '完整备份（不含 Key）', '聊天、记忆、朋友圈、人设打包成 JSON；不含密钥、密码本', _fullBackup),
                  _line(context),
                  _cardNav(context, Icons.restore_rounded, '从备份恢复', '合并记忆、朋友圈和人设，不删现有内容', _restoreBackup),
                ],
              ),
            ),
            TideSectionTitle('文件与任务', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(context, Icons.folder_outlined, '文件', '看看工作区里有什么',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const FilesPage()))),
                  _line(context),
                  _cardNav(context, Icons.extension_outlined, '插件与技能', null,
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PluginsPage()))),
                  _line(context),
                  _cardNav(context, Icons.schedule_rounded, '定时任务', null,
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const TasksPage()))),
                ],
              ),
            ),
            TideSectionTitle('打不断', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(context, Icons.battery_charging_full_rounded, '后台保活设置',
                      '把本应用设为不省电、允许自启动，锁屏也能收消息', _openAppSettings),
                  _line(context),
                  _cardNav(context, Icons.notifications_active_outlined, '通知权限',
                      '新回复到的时候在通知栏提醒', _askNotify),
                ],
              ),
            ),
            TideSectionTitle('关于', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: _cardNav(context, Icons.info_outline_rounded, '关于 DSH Chat', null,
                  () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AboutPage())),
                  trailing: '0.5.0'),
            ),
          ],
        ),
      ),
    ));
  }

  Widget _sizeChip(BuildContext context, String label, double scale) {
    final xi = context.xi;
    final selected = (AppPrefs.I.textScale - scale).abs() < 0.01;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => AppPrefs.I.setTextScale(scale),
    );
  }
}
