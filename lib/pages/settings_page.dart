import '../widgets/tr_text.dart';
import '../design/xicore_design.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../api/model_provider.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import 'accessibility_page.dart';
import 'password_vault_page.dart';
import 'model_page.dart';
import 'account_page.dart';
import 'permission_page.dart';
import 'engine_page.dart';
import 'professional_page.dart';
import 'appearance_page.dart';
import 'about_page.dart';
import 'cloud_sync_page.dart';
import 'chat_settings_page.dart';
import 'browser_page.dart';
import 'backup_page.dart';
import 'media_gen_page.dart';
import '../sync/cloud_sync.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';
import '../widgets/foreground_poll.dart';
import '../app_version.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  static const _ch = MethodChannel('xi/audio');
  String _engineState = '';
  String _modelLabel = '确认中';
  String _permLabel = '确认中';
  bool _modelKnown = false;
  bool _permKnown = false;
  int _trailingGen = 0;
  final _staleRetry = StaleRetry();
  ForegroundPoller? _enginePoll;
  bool? _batteryFree;
  late Future<CloudSyncConfig> _cloudCfg = CloudSyncStore.load();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    EngineStatus.I.addListener(_onEngineStatus);
    _loadTrailing();
    _refreshEngineStatus();
    _refreshBattery();
    // 引擎状态实时跟：前台 3 秒查一次，变了才重绘；切后台暂停，
    // 回前台立刻补一拍（以前后台也一直查）。
    _enginePoll = ForegroundPoller(
        interval: const Duration(seconds: 3), onTick: _refreshEngineStatus)
      ..start();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    setState(() {});
    // 刚连上而模型/权限还是未知：补拉。以前判 _modelLabel.isEmpty，
    // 但它永远是「确认中/还没确认」非空，重连后永远不补拉。
    if (EngineStatus.I.isConnected && (!_modelKnown || !_permKnown)) {
      _loadTrailing();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _enginePoll?.dispose();
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<void> _loadTrailing() async {
    final gen = ++_trailingGen;
    // 已连上直拉（模型/权限并行，不再串行等 ensure+两请求）；
    // 没连上先走登录恢复。
    if (!EngineStatus.I.isConnected) {
      try {
        await XiAutoLogin.ensure();
      } catch (_) {}
    }
    await Future.wait([
      () async {
        try {
          final j = await XiApi.I.currentModel();
          final sel = j['selected'];
          if (!mounted || gen != _trailingGen) return;
          if (sel is Map) {
            final model = (sel['model'] ?? sel['modelId'] ?? '').toString();
            final provider =
                (sel['provider'] ?? sel['providerId'] ?? '').toString();
            final label = model.isEmpty
                ? '还没选'
                : modelDisplayName(model, providerId: provider);
            setState(() {
              _modelLabel =
                  label.length > 20 ? '${label.substring(0, 20)}…' : label;
              _modelKnown = true;
            });
          } else {
            setState(() {
              _modelLabel = '还没选';
              _modelKnown = true;
            });
          }
        } catch (_) {
          if (mounted && gen == _trailingGen) {
            setState(() {
              _modelLabel = '还没确认';
              _modelKnown = false;
            });
          }
        }
      }(),
      () async {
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
          if (mounted && gen == _trailingGen) {
            setState(() {
              _permLabel = label.isEmpty ? '还没确认' : label;
              _permKnown = label.isNotEmpty;
            });
          }
        } catch (_) {
          if (mounted && gen == _trailingGen) {
            setState(() {
              _permLabel = '还没确认';
              _permKnown = false;
            });
          }
        }
      }(),
    ]);
    // 在途失败而引擎已连上：本代自动重试一次
    if (mounted &&
        gen == _trailingGen &&
        (!_modelKnown || !_permKnown) &&
        _staleRetry.claim()) {
      _loadTrailing();
    }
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

  Future<void> _refreshBattery() async {
    try {
      final v = await _ch.invokeMethod<bool>('getBatteryStatus');
      if (mounted) setState(() => _batteryFree = v);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统保活设置回来立刻读真状态，不等、不猜。
    if (state == AppLifecycleState.resumed) _refreshBattery();
  }

  Future<void> _openAppSettings() async {
    String? opened;
    try {
      opened = await _ch.invokeMethod<String>('requestIgnoreBattery');
    } catch (_) {
      try {
        await _ch.invokeMethod('openAppSettings');
        opened = 'app-settings';
      } catch (_) {}
    }
    if (!mounted) return;
    final msg = switch (opened) {
      'request' => '在系统弹窗里选允许，回来这里会变成省电已放行',
      'battery-list' => '在系统名单里找到 XiCore，改成不限制/允许后台',
      'app-settings' => _batteryFree == true
          ? '省电已放行；这里还能看自启动和后台活动，厂商限制仍可能杀后台'
          : '在应用信息里找耗电/启动管理，改成允许后台',
      _ => '没打开系统设置，请到手机设置里搜 XiCore 的耗电管理',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    Future<void>.delayed(const Duration(seconds: 2), _refreshBattery);
  }

  String _themeLabel() {
    switch (ThemeController.I.mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '极光夜汐';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  Widget _line(BuildContext context) =>
      Divider(height: 1, color: context.xi.line, indent: 52, endIndent: 14);

  // 成品图 A5：细线单色平图标 + 标题 + 右值，不套圆底。
  Widget _cardNav(BuildContext context, IconData icon, String title,
          String? subtitle, VoidCallback onTap,
          {String? trailing}) =>
      XiListRow(
        icon: icon,
        title: tr(title),
        subtitle: subtitle == null ? null : tr(subtitle),
        value: trailing == null ? null : tr(trailing),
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

  // 与语音/外观/通知页一致：XiListRow + XiSwitch（XiControl 一档，
  // 47×29）。不用原生 Switch（52×32，真机上开关行明显偏大），
  // 也不用 SwitchListTile 的默认大字号/大行高。
  Widget _switch(BuildContext context, IconData icon, String title,
      String subtitle, bool value, Future<bool> Function(bool)? onChanged) {
    // 保存失败明说+可重试（savePrefOrTell），不假报已改。
    final toggle =
        onChanged == null ? null : prefToggle(context, onChanged, what: title);
    final tile = XiListRow(
      icon: icon,
      title: tr(title),
      subtitle: tr(subtitle),
      showChevron: false,
      trailing: XiSwitch(value: value, onChanged: toggle),
      onTap: toggle == null ? null : () => toggle(!value),
    );
    // 离线不知道真假时整行压暗，和以前禁用态一个意思
    return onChanged == null ? Opacity(opacity: 0.55, child: tile) : tile;
  }

  @override
  Widget build(BuildContext context) {
    return XiAuroraBackground(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('')),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
              child: XiPageTitle(title: tr('设置')),
            ),
            // 常用：一张卡装完，不再一个分组一项
            XiSectionTitle(tr('常用'),
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 6)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  AnimatedBuilder(
                    animation: ThemeController.I,
                    builder: (_, __) => _cardNav(
                        context,
                        Icons.palette_outlined,
                        '外观',
                        null,
                        () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => const AppearancePage())),
                        trailing: _themeLabel()),
                  ),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.chat_bubble_outline_rounded,
                      '聊天设置',
                      '主动找你、语音条、声音、提醒勿扰、关心日常',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const ChatSettingsPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.memory_outlined,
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
                      Icons.person_outline_rounded,
                      '账号',
                      '余额、用量和你的钥匙',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccountPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.image_outlined,
                      '生图生视频',
                      '填自己的钥匙，聊天里就能生成图片和视频',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const MediaGenPage()))),
                ],
              ),
            ),
            XiSectionTitle(tr('权限与隐私'),
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.shield_outlined,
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
                      '点进去先验证是你，密码只存本机',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const PasswordVaultPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.visibility_outlined,
                      '无障碍',
                      '盲人模式、简单模式',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const AccessibilityPage()))),
                ],
              ),
            ),
            XiSectionTitle(tr('引擎与后台'),
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.settings_outlined,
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
                      Icons.battery_charging_full_outlined,
                      '后台保活设置',
                      _batteryFree == null
                          ? '把本应用设为不省电、允许自启动，减少锁屏后被系统关掉的机会；应用没被关掉时锁屏能弹新消息通知，不能保证一直不被杀'
                          : _batteryFree!
                              ? '省电已放行；厂商自启动限制仍可能杀后台'
                              : '还没放行：系统省电时可能杀掉它，点这里放行',
                      _openAppSettings,
                      trailing: _batteryFree == null
                          ? null
                          : _batteryFree!
                              ? '省电已放行'
                              : '未放行'),
                ],
              ),
            ),
            XiSectionTitle(tr('数据与工具'),
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  _cardNav(
                      context,
                      Icons.language_rounded,
                      '浏览器',
                      '查资料、看网页，发给角色一起看',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const BrowserPage()))),
                  _line(context),
                  _cardNav(
                      context,
                      Icons.backup_outlined,
                      '备份与恢复',
                      '导出角色包、完整备份、聊天记录，或从备份恢复',
                      () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const BackupPage()))),
                  _line(context),
                  FutureBuilder<CloudSyncConfig>(
                    future: _cloudCfg,
                    builder: (_, snap) => _cardNav(
                        context,
                        Icons.cloud_outlined,
                        '云同步（可选）',
                        snap.hasError
                            ? '云同步配置读坏了：点进去重新填网盘并保存就能恢复'
                            : '用你自己的网盘手动上传下载，不会自动同步',
                        () => Navigator.of(context)
                            .push(MaterialPageRoute(
                                builder: (_) => const CloudSyncPage()))
                            .then((_) => setState(
                                () => _cloudCfg = CloudSyncStore.load())),
                        trailing: snap.hasError
                            ? '配置读坏了'
                            : !snap.hasData
                                ? '确认中'
                                : snap.data?.enabled == true
                                    ? '手动同步'
                                    : '未开启'),
                  ),
                ],
              ),
            ),
            // 专业模式：默认关。简单模式下平时不露；但专业模式还开着时
            // 必须能看见并关掉，不能藏到关不掉。
            AnimatedBuilder(
              animation: AppPrefs.I,
              builder: (_, __) {
                final p = AppPrefs.I;
                if (p.simpleMode && !p.professionalMode) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    XiSectionTitle(tr('专业模式'),
                        padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                    XiGroupCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        _switch(
                            context,
                            Icons.code_rounded,
                            '专业模式',
                            p.simpleMode
                                ? '专业模式还开着；简单模式下先在这里关掉，工作区入口关掉简单模式后才显示'
                                : '文件、插件、任务和日志诊断；平时不用开',
                            p.professionalMode,
                            p.setProfessionalMode),
                        if (p.professionalMode && !p.simpleMode) ...[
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
            XiSectionTitle(tr('关于'),
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
            XiGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: XiListRow(
                  icon: Icons.info_outline_rounded,
                  title: tr('关于 XiCore'),
                  value: kAppVersion,
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AboutPage()))),
            ),
          ],
        ),
      ),
    ));
  }
}
