import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../audio/xi_audio.dart';
import '../xi_paths.dart';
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

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _ch = MethodChannel('xi/audio');
  String _ownStatus = '';
  String _engineState = '';
  Timer? _enginePoll;
  bool? _accessibilityOn;
  bool? _proactive;
  bool _proactiveBusy = false;

  @override
  void initState() {
    super.initState();
    _loadProactive();
    _checkAccessibility();
    _refreshEngineStatus();
    _enginePoll = Timer.periodic(const Duration(seconds: 2), (_) {
      final s = _engineState;
      if (s.contains('失败') || s.contains('退出') || s.contains('已启动')) return;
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
    if (s.contains('失败') || s.contains('退出') || s.contains('已启动') || s.contains('没')) {
      return false;
    }
    return s.contains('开始') || s.contains('服务') || s.contains('启动') || s.contains('准备') || s.contains('解包') || s.contains('铺设') || s.contains('读取');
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
      ..writeln('App 版本: 0.4.0 (197)')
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
    await showDialog<void>(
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
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('引擎地址'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3082'),
            child: const Text('3082 · 旧汐 App 的引擎'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3083'),
            child: const Text('3083 · 自带引擎（测试）'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await XiApi.setBase(picked);
    String msg = '切好了，回消息页重进汐（可能要重新输暗号）。';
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

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TideSectionTitle('外观', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          AnimatedBuilder(
            animation: ThemeController.I,
            builder: (_, __) => Column(
              children: [
                _modeTile(context, '跟随系统', ThemeMode.system),
                _modeTile(context, '浅色', ThemeMode.light),
                _modeTile(context, '深色', ThemeMode.dark),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TideSectionTitle('对话字号', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          AnimatedBuilder(
            animation: AppPrefs.I,
            builder: (_, __) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    _sizeChip(context, '标准', 1.0),
                    _sizeChip(context, '大', 1.15),
                    _sizeChip(context, '特大', 1.3),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('减少动画'),
                  subtitle: const Text('启动不等、长回复不分条慢慢出'),
                  value: AppPrefs.I.reduceMotion,
                  onChanged: (v) => AppPrefs.I.setReduceMotion(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TideSectionTitle('朗读', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          AnimatedBuilder(
            animation: AppPrefs.I,
            builder: (_, __) => TideCard(
              padding: EdgeInsets.zero,
              outline: true,
              child: SwitchListTile(
                title: const Text('用手机自带朗读'),
                subtitle: const Text('省 Breeze 额度；关着就用温柔版A'),
                value: AppPrefs.I.systemTts,
                onChanged: (v) => AppPrefs.I.setSystemTts(v),
              ),
            ),
          ),
          const SizedBox(height: 24),
          TideSectionTitle('使用', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          TideCard(
            padding: EdgeInsets.zero,
            outline: true,
            child: Column(
              children: [
                ListTile(
                  title: const Text('账号'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AccountPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('模型'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ModelPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('权限'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PermissionPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('无障碍'),
                  subtitle: const Text('盲人模式、简单模式'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AccessibilityPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('密码本'),
                  subtitle: const Text('默认关；打开后可帮你记网站密码'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PasswordVaultPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('通知'),
                  subtitle: const Text('分类开关、权限、试听音效'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const NotificationPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('关心我的日常'),
                  subtitle: const Text('生活提醒（默认关）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const LifeAssistantPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('文件'),
                  subtitle: const Text('看看工作区里有什么'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const FilesPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('插件与技能'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PluginsPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('定时任务'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const TasksPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('备份聊天记录'),
                  subtitle: const Text('导出成 JSON 文件，存在自己选的位置'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _backupChat,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('导出成网页（HTML）'),
                  subtitle: const Text('能直接用浏览器打开看'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _exportHtml,
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          TideSectionTitle('引擎（测试）', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          TideCard(
            padding: EdgeInsets.zero,
            outline: true,
            child: Column(
              children: [
                ListTile(
                  title: const Text('自带引擎（3083）'),
                  subtitle: Text(
                      _engineState.isEmpty
                          ? '自带运行环境，点启动就行（首次要解包会久一点）'
                          : '状态：$_engineState',
                      style: const TextStyle(fontSize: 13)),
                  trailing: TextButton(
                    onPressed: _engineBusy ? null : _startOwnEngine,
                    child: Text(_engineBusy ? '正在启动…' : '启动'),
                  ),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('选择运行环境包（一般不用）'),
                  subtitle: const Text('包里已经带了基础环境；要换别的包时再选'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _pickRootfs,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('当前连的引擎'),
                  subtitle: Text(XiApi.base, style: TextStyle(fontSize: 12, color: xi.muted)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _pickBase,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('检查自带引擎'),
                  subtitle: Text(_ownStatus.isEmpty ? '3083 通不通' : _ownStatus,
                      style: const TextStyle(fontSize: 12)),
                  trailing: TextButton(onPressed: _checkOwn, child: const Text('检查')),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('看引擎日志'),
                  subtitle: const Text('启动失败时可以发给小汐'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showEngineLog,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('导出诊断'),
                  subtitle: const Text('已脱敏的日志文本，选位置保存'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _exportDiagnostics,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('远程主机（DSH Go 用）'),
                  subtitle: const Text('http://127.0.0.1:3083 · 令牌和 3082 一样'),
                  trailing: TextButton(onPressed: _copyOwnToken, child: const Text('复制令牌')),
                  onTap: () async {
                    await Clipboard.setData(
                        const ClipboardData(text: 'http://127.0.0.1:3083'));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('地址复制好了')));
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          TideSectionTitle('像真人', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          TideCard(
            padding: EdgeInsets.zero,
            outline: true,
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
                  Divider(height: 1, color: xi.line),
                  SwitchListTile(
                    title: const Text('拍一拍'),
                    subtitle: const Text('双击汐的头像拍她一下'),
                    value: AppPrefs.I.patEnabled,
                    onChanged: (v) => AppPrefs.I.setPatEnabled(v),
                  ),
                  Divider(height: 1, color: xi.line),
                  SwitchListTile(
                    title: const Text('分条显示'),
                    subtitle: const Text('长回复拆成几条慢慢发；关掉就整段显示'),
                    value: AppPrefs.I.splitReplies,
                    onChanged: (v) => AppPrefs.I.setSplitReplies(v),
                  ),
                  Divider(height: 1, color: xi.line),
                  SwitchListTile(
                    title: const Text('发语音条'),
                    subtitle: const Text('说话时直接发录音，不转成文字'),
                    value: AppPrefs.I.voiceAsMessage,
                    onChanged: (v) => AppPrefs.I.setVoiceAsMessage(v),
                  ),
                  Divider(height: 1, color: xi.line),
                  ListTile(
                    title: const Text('回复节奏'),
                    subtitle: Text(
                        (AppPrefs.I.replyPace - 0.6).abs() < 0.01
                            ? '快'
                            : (AppPrefs.I.replyPace - 1.4).abs() < 0.01
                                ? '慢'
                                : '标准',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    trailing: SegmentedButton<double>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 0.6, label: Text('快')),
                        ButtonSegment(value: 1.0, label: Text('标准')),
                        ButtonSegment(value: 1.4, label: Text('慢')),
                      ],
                      selected: {AppPrefs.I.replyPace},
                      onSelectionChanged: (v) => AppPrefs.I.setReplyPace(v.first),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          TideSectionTitle('打不断', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          TideCard(
            padding: EdgeInsets.zero,
            outline: true,
            child: Column(
              children: [
                ListTile(
                  title: const Text('后台保活设置'),
                  subtitle: const Text('在系统里把汐设为不省电、允许自启动，锁屏也能收消息'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openAppSettings,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('通知权限'),
                  subtitle: const Text('新回复到的时候在通知栏提醒'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _askNotify,
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('手机操控（读屏权限）'),
                  subtitle: Text(
                      _accessibilityOn == true
                          ? '已开：汐能看屏幕、点东西'
                          : '还没开：去系统里给汐开无障碍服务',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openAccessibility,
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _sizeChip(BuildContext context, String label, double scale) {
    final xi = context.xi;
    final selected = (AppPrefs.I.textScale - scale).abs() < 0.01;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: xi.accent.withValues(alpha: 0.25),
      onSelected: (_) => AppPrefs.I.setTextScale(scale),
    );
  }

  Widget _modeTile(BuildContext context, String label, ThemeMode mode) {
    final xi = context.xi;
    final selected = ThemeController.I.mode == mode;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(label),
      trailing: selected
          ? Icon(Icons.check_circle, color: xi.primary)
          : Icon(Icons.circle_outlined, color: xi.line),
      onTap: () => ThemeController.I.set(mode),
    );
  }
}
