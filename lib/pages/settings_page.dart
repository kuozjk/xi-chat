import '../widgets/tr_text.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../backup/import_export_ui.dart';
import '../backup/xi_backup.dart';
import '../character/character.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/tide_x_badge.dart';
import 'accessibility_page.dart';
import 'notification_page.dart';
import 'life_assistant_page.dart';
import 'password_vault_page.dart';
import 'model_page.dart';
import 'account_page.dart';
import 'tasks_page.dart';
import 'permission_page.dart';
import 'files_page.dart';
import 'plugins_page.dart';
import 'engine_page.dart';
import 'professional_page.dart';
import 'voice_page.dart';
import 'appearance_page.dart';
import 'about_page.dart';
import 'cloud_sync_page.dart';
import '../sync/cloud_sync.dart';
import '../widgets/glass.dart';
import '../app_version.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _ch = MethodChannel('xi/audio');
  String _engineState = '';
  String _modelLabel = '';
  String _permLabel = '';
  Timer? _enginePoll;
  bool? _proactive;
  bool? _batteryFree;
  bool _proactiveBusy = false;
  late Future<CloudSyncConfig> _cloudCfg = CloudSyncStore.load();

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _loadProactive();
    _loadTrailing();
    _refreshEngineStatus();
    _refreshBattery();
    // 引擎状态实时跟：3 秒查一次，变了才重绘（以前到终态停表，状态会过期）
    _enginePoll = Timer.periodic(
        const Duration(seconds: 3), (_) => _refreshEngineStatus());
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    // 刚连上而主动关心/模型/权限还是未知：补拉，不停在离线旧态。
    if (EngineStatus.I.isConnected && _proactive == null) {
      _loadProactive();
      _loadTrailing();
    }
  }

  @override
  void dispose() {
    _enginePoll?.cancel();
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<void> _loadTrailing() async {
    try {
      await XiAutoLogin.ensure();
    } catch (_) {}
    try {
      final j = await XiApi.I.currentModel();
      final sel = j['selected'];
      if (mounted && sel is Map) {
        final m = (sel['model'] ?? sel['provider'] ?? '').toString();
        setState(
            () => _modelLabel = m.length > 20 ? '${m.substring(0, 20)}…' : m);
      }
    } catch (_) {}
    try {
      final j = await XiApi.I.permission();
      final p = (j['current'] ?? '').toString();
      String label = '';
      if (p.contains('read')) {
        label = '只看看';
      } else if (p.contains('workspace')) {
        label = '先问我再动';
      } else if (p.contains('danger')) {
        label = '放手干';
      }
      if (mounted && label.isNotEmpty) setState(() => _permLabel = label);
    } catch (_) {}
  }

  Future<void> _refreshEngineStatus() async {
    try {
      final st = await _ch.invokeMethod<String>('getEngineStatus');
      if (!mounted) return;
      final s = (st ?? '').split('\n').first.trim();
      if (s.isNotEmpty && s != _engineState) setState(() => _engineState = s);
      // 进程已就绪但还没连上：主动登录连接，别只报「运行中」让各页离线。
      if ((s.contains('已就绪') || s.contains('已启动')) &&
          !EngineStatus.I.isConnected) {
        XiAutoLogin.ensure();
      }
    } catch (_) {}
  }

  String _err(Object e) => e is XiApiException
      ? e.message
      : e.toString().replaceFirst('Exception: ', '');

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
      final tz = await XiAudio.deviceTimeZone();
      final j = await XiApi.I
          .setProactiveCfg({'on': v, if (tz.isNotEmpty) 'timeZone': tz});
      final p = j['proactive'];
      if (mounted) {
        setState(() => _proactive = p is Map && p['on'] == true);
        final tasks = p is Map ? (p['tasks'] as num?)?.toInt() ?? 0 : 0;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(!v
                ? '关了，不再主动打扰'
                : tasks > 0
                    ? '开了，每天 $tasks 条主动找你，程度在「关心我的日常」里调'
                    : '开了，但任务还没建好，下次打开应用会自动重试')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：${_err(e)}')));
      }
    } finally {
      if (mounted) setState(() => _proactiveBusy = false);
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
            .showSnackBar(SnackBar(content: Text('导出没成：${_err(e)}')));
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
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok == true ? '备份好了（$count 条消息）' : '没保存')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('备份没成：${_err(e)}')));
      }
    }
  }

  Future<void> _fullBackup() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    try {
      // 引擎连上就带引擎部分；没连上先备本机部分，不假装完整
      Map<String, dynamic>? engine;
      if (XiApi.I.loggedIn) {
        try {
          engine = await XiApi.I.backupAll();
        } catch (_) {}
      }
      final j = XiBackup.compose(engine);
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
          content: Text(ok != true
              ? '没保存成'
              : engine != null
                  ? '备份存好了：全部角色、本机记忆、设置和引擎数据都在里面（不含钥匙）'
                  : '引擎没连上，只备份了本机部分：全部角色、本机记忆和设置（不含钥匙）')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('备份没成：${_err(e)}')));
      }
    }
  }

  /// 一步导入：选文件 → 预览 → 导入。角色包、完整/旧版备份、
  /// 旧角色/人设/记忆、纯文本人设/记忆都走这一条。
  Future<void> _restoreBackup() => ImportExportUi.importFromFile(context);

  Future<void> _refreshBattery() async {
    try {
      final v = await _ch.invokeMethod<bool>('getBatteryStatus');
      if (mounted) setState(() => _batteryFree = v);
    } catch (_) {}
  }

  Future<void> _openAppSettings() async {
    try {
      await _ch.invokeMethod('requestIgnoreBattery');
    } catch (_) {
      try {
        await _ch.invokeMethod('openAppSettings');
      } catch (_) {}
    }
    // 回来后状态可能已变，延迟再读一次真状态
    Future<void>.delayed(const Duration(seconds: 2), _refreshBattery);
  }

  String _themeLabel() {
    switch (ThemeController.I.mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '深色科技';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  Widget _ic(BuildContext context, IconData icon) => TideIconCircle(
      child: Icon(icon, size: XiIconSize.sm, color: context.xi.primary));

  Widget _line(BuildContext context) =>
      Divider(height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  Widget _cardNav(BuildContext context, IconData icon, String title,
          String? subtitle, VoidCallback onTap,
          {String? trailing}) =>
      TideListTile(
        leading: _ic(context, icon),
        title: title,
        subtitle: subtitle,
        trailingText: trailing,
        onTap: onTap,
      );

  /// 本机引擎进程状态（原生状态文件）和连接状态（EngineStatus）是两回事，
  /// 分开标：进程在跑不等于已连上，免得和动态/权限页的离线对不上。
  String get _engineTrailing {
    final s = _engineState;
    if (s.contains('已就绪') || s.contains('已启动')) {
      return switch (EngineStatus.I.connection) {
        EngineConnection.connected => '运行中 · 已连接',
        EngineConnection.checking => '运行中 · 连接中',
        EngineConnection.offline => '运行中 · 还没连上',
      };
    }
    if (s.contains('启动') ||
        s.contains('准备') ||
        s.contains('解包') ||
        s.contains('铺设')) {
      return '启动中';
    }
    if (s.contains('失败') || s.contains('退出') || s.contains('没')) return '未运行';
    return '查看';
  }

  // 与语音/外观/通知页一致：TideListTile + XiSwitch（XiControl 一档，
  // 47×29）。不用原生 Switch（52×32，真机上开关行明显偏大），
  // 也不用 SwitchListTile 的默认大字号/大行高。
  Widget _switch(BuildContext context, IconData icon, String title,
      String subtitle, bool value, ValueChanged<bool>? onChanged) {
    final tile = TideListTile(
      leading: _ic(context, icon),
      title: title,
      subtitle: subtitle,
      showChevron: false,
      trailing: XiSwitch(value: value, onChanged: onChanged),
      onTap: onChanged == null ? null : () => onChanged(!value),
    );
    // 离线不知道真假时整行压暗，和以前禁用态一个意思
    return onChanged == null ? Opacity(opacity: 0.55, child: tile) : tile;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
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
                      fontSize: XiType.pageTitle,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
            ),
            // 常用：一张卡装完，不再一个分组一项
            TideSectionTitle('常用',
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  AnimatedBuilder(
                    animation: ThemeController.I,
                    builder: (_, __) => _cardNav(
                        context,
                        Icons.auto_awesome_outlined,
                        '外观',
                        null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const AppearancePage())),
                        trailing: _themeLabel()),
                  ),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.diamond_outlined,
                      '模型',
                      null,
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => const ModelPage()))
                          .then((_) => _loadTrailing()),
                      trailing: _modelLabel.isEmpty ? null : _modelLabel),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.account_circle_outlined,
                      '账号',
                      '余额、用量和你的钥匙',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccountPage()))),
                  _line(context),
                  AnimatedBuilder(
                    animation: AppPrefs.I,
                    builder: (_, __) => _cardNav(
                        context,
                        Icons.graphic_eq_rounded,
                        '语音',
                        null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const VoicePage())),
                        trailing: AppPrefs.I.ttsLabel),
                  ),
                  _line(context),
                  AnimatedBuilder(
                    animation: AppPrefs.I,
                    builder: (_, __) {
                      final p = AppPrefs.I;
                      final on = [p.notifyNew, p.notifyAlert, p.notifyRemind]
                          .where((v) => v)
                          .length;
                      return _cardNav(
                          context,
                          Icons.notifications_none_rounded,
                          '新消息提醒',
                          null,
                          () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const NotificationPage())),
                          trailing: on == 0
                              ? '已关'
                              : p.dndOn
                                  ? '免打扰中'
                                  : '开 $on 类');
                    },
                  ),
                ],
              ),
            ),
            TideSectionTitle('陪伴习惯',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: AnimatedBuilder(
                animation: AppPrefs.I,
                builder: (_, __) => Column(
                  children: [
                    // 离线不知道开关真假时压暗禁用，不假报「关」
                    _switch(
                        context,
                        Icons.waving_hand_outlined,
                        '主动找你',
                        _proactive == null ? '连上引擎后才能改' : '早、中、晚各一次；关了就不打扰',
                        _proactive == true,
                        (_proactive == null || _proactiveBusy)
                            ? null
                            : (v) => _setProactive(v)),
                    _line(context),
                    _switch(
                        context,
                        Icons.touch_app_outlined,
                        '拍一拍',
                        '双击聊天里对方的头像拍一拍',
                        AppPrefs.I.patEnabled,
                        (v) => AppPrefs.I.setPatEnabled(v)),
                    _line(context),
                    _switch(
                        context,
                        Icons.view_agenda_outlined,
                        '分条显示',
                        '长回复拆成几条慢慢发；关掉就整段显示',
                        AppPrefs.I.splitReplies,
                        (v) => AppPrefs.I.setSplitReplies(v)),
                    _line(context),
                    _switch(
                        context,
                        Icons.mic_none_rounded,
                        '发语音条',
                        '说话时直接发录音，不转成文字',
                        AppPrefs.I.voiceAsMessage,
                        (v) => AppPrefs.I.setVoiceAsMessage(v)),
                    _line(context),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      child: Row(
                        children: [
                          _ic(context, Icons.speed_rounded),
                          const SizedBox(width: XiSpace.md),
                          Expanded(
                            child: Text('回复节奏',
                                style: TextStyle(
                                    fontSize: XiType.body,
                                    fontWeight: FontWeight.w500,
                                    color: xi.text)),
                          ),
                          for (final (label, v) in [
                            ('快', 0.6),
                            ('标准', 1.0),
                            ('慢', 1.4)
                          ])
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: ChoiceChip(
                                label: Text(label,
                                    style: const TextStyle(
                                        fontSize: XiType.label)),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                showCheckmark: false,
                                selected:
                                    (AppPrefs.I.replyPace - v).abs() < 0.01,
                                onSelected: (_) => AppPrefs.I.setReplyPace(v),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            TideSectionTitle('权限与隐私',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.verified_user_outlined,
                      '权限',
                      '只看看 / 先问我再动 / 放手干',
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => const PermissionPage()))
                          .then((_) => _loadTrailing()),
                      trailing: _permLabel.isEmpty ? null : _permLabel),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.lock_outline_rounded,
                      '密码本',
                      '默认关；打开后可帮你记网站密码',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PasswordVaultPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.accessibility_new_rounded,
                      '无障碍',
                      '盲人模式、简单模式',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccessibilityPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.favorite_border_rounded,
                      '关心我的日常',
                      '生活提醒、手机操控（默认关）',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const LifeAssistantPage()))),
                ],
              ),
            ),
            TideSectionTitle('引擎与后台',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.memory_rounded,
                      '本机引擎',
                      null,
                      () => Navigator.of(context)
                          .push(MaterialPageRoute(
                              builder: (_) => const EnginePage()))
                          .then((_) => _refreshEngineStatus()),
                      trailing: _engineTrailing),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.battery_charging_full_rounded,
                      '后台保活设置',
                      _batteryFree == null
                          ? '把本应用设为不省电、允许自启动，锁屏也能收消息'
                          : _batteryFree!
                              ? '已放行：系统不会为了省电杀掉它'
                              : '还没放行：系统省电时可能杀掉它，点这里放行',
                      _openAppSettings,
                      trailing: _batteryFree == null
                          ? null
                          : _batteryFree!
                              ? '已放行'
                              : '未放行'),
                ],
              ),
            ),
            TideSectionTitle('数据与工具',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    dense: true,
                    tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                    childrenPadding: EdgeInsets.zero,
                    leading: _ic(context, Icons.backup_outlined),
                    title: Text('导出备份',
                        style: TextStyle(
                            fontSize: XiType.body,
                            fontWeight: FontWeight.w500,
                            color: xi.text)),
                    subtitle: Text('角色包、完整备份、网页版',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                    children: [
                      _cardNav(
                          context,
                          Icons.person_outline_rounded,
                          '导出当前角色包',
                          '人设、记忆、头像和声音打包带走，不含钥匙和密码',
                          () => ImportExportUi.exportCharacterPack(
                              context, CharacterStore.I.profile)),
                      _line(context),
                      _cardNav(context, Icons.backup_outlined, '完整备份（不含钥匙）',
                          '全部角色、本机记忆、设置、引擎记忆和动态；聊天只留档', _fullBackup),
                      _line(context),
                      _cardNav(context, Icons.save_alt_rounded, '只备份聊天记录',
                          '导出成 JSON 文件，存在自己选的位置', _backupChat),
                      _line(context),
                      _cardNav(context, Icons.language_rounded, '导出成网页（HTML）',
                          '能直接用浏览器打开看', _exportHtml),
                    ],
                  ),
                  _line(context),
                  _cardNav(context, Icons.file_download_outlined, '导入 / 从备份恢复',
                      '选文件先预览：角色包、旧备份、旧人设/记忆都能导', _restoreBackup),
                  _line(context),
                  FutureBuilder<CloudSyncConfig>(
                    future: _cloudCfg,
                    builder: (_, snap) => _cardNav(
                        context,
                        Icons.cloud_outlined,
                        '云同步（可选）',
                        '用你自己的网盘；不开就只存本机',
                        () => Navigator.of(context)
                            .push(MaterialPageRoute(
                                builder: (_) => const CloudSyncPage()))
                            .then((_) => setState(() => _cloudCfg = CloudSyncStore.load())),
                        trailing: snap.data?.enabled == true ? '已开启' : '未开启'),
                  ),
                  _line(context),
                  ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    dense: true,
                    tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                    childrenPadding: EdgeInsets.zero,
                    leading: _ic(context, Icons.build_outlined),
                    title: Text('文件、插件与任务',
                        style: TextStyle(
                            fontSize: XiType.body,
                            fontWeight: FontWeight.w500,
                            color: xi.text)),
                    subtitle: Text('普通聊天用不到，需要时再展开',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                    children: [
                      _cardNav(
                          context,
                          Icons.folder_outlined,
                          '文件',
                          '看看工作区里有什么',
                          () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const FilesPage()))),
                      _line(context),
                      _cardNav(
                          context,
                          Icons.extension_outlined,
                          '插件与技能',
                          null,
                          () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const PluginsPage()))),
                      _line(context),
                      _cardNav(
                          context,
                          Icons.schedule_rounded,
                          '定时任务',
                          null,
                          () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const TasksPage()))),
                    ],
                  ),
                ],
              ),
            ),
            // 专业模式：默认关；简单模式下整段隐藏，普通使用不打扰。
            AnimatedBuilder(
              animation: AppPrefs.I,
              builder: (_, __) {
                final p = AppPrefs.I;
                if (p.simpleMode) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TideSectionTitle('专业模式',
                        padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                    TideCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        _switch(
                            context,
                            Icons.terminal_rounded,
                            '专业模式',
                            '工作区、日志与诊断；平时不用开',
                            p.professionalMode,
                            (v) => p.setProfessionalMode(v)),
                        if (p.professionalMode) ...[
                          _line(context),
                          _cardNav(
                              context,
                              Icons.folder_outlined,
                              '工作区与诊断',
                              '文件、插件、任务、引擎日志',
                              () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const ProfessionalPage()))),
                        ],
                      ]),
                    ),
                  ],
                );
              },
            ),
            TideSectionTitle('关于',
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: TideListTile(
                  leading: const TideXBadge(size: 34),
                  title: '关于 XiCore',
                  trailingText: kAppVersion,
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AboutPage()))),
            ),
          ],
        ),
      ),
    ));
  }
}
