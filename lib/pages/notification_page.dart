import '../widgets/tr_text.dart';
import '../audio/xi_audio.dart';
import '../audio/xi_notify.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 通知设置：权限状态、三类提醒（开关+试听合一行）、免打扰。
class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage>
    with WidgetsBindingObserver {
  bool? _perm; // null=确认中，不假报已允许

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPerm();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置回来立刻刷新，不停在「没允许」的旧状态
    if (state == AppLifecycleState.resumed) _checkPerm();
  }

  Future<void> _checkPerm() async {
    final ok = await XiNotify.check();
    if (mounted) setState(() => _perm = ok);
  }

  Future<void> _requestPerm() async {
    final ok = await XiNotify.request();
    if (!mounted) return;
    setState(() => _perm = ok);
    if (ok) return;
    // 被拒后系统可能不再弹窗：给去系统设置手动开的路，不反复点「去开启」
    final go = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.notifications_off_outlined,
        title: const Text('通知没允许'),
        content: const Text(
            '系统没给通知权限，收不到通知栏提醒。去系统设置里给 XiCore 打开「通知」就行，回来这里会自动刷新。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('先不')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('去系统设置')),
        ],
      ),
    );
    if (go == true) await XiNotify.openAppSettings();
  }

  Future<void> _try(String name, String label) async {
    final ok = await XiAudio.playEffect(name);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '试听：$label' : '这台手机没放出声音')));
    }
  }

  String _hh(int h) => '${h.toString().padLeft(2, '0')}:00';

  Future<void> _pickHour(
      String title, int current, Future<bool> Function(int) onPick) {
    return showGlassDialog<void>(
      context: context,
      builder: (ctx) {
        final xi = ctx.xi;
        return XiDialog(
          icon: Icons.schedule_rounded,
          title: Text(title),
          content: Wrap(
            spacing: XiSpace.sm,
            runSpacing: XiSpace.sm,
            children: [
              for (var h = 0; h < 24; h++)
                GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    savePrefOrTell(context, () => onPick(h), what: title);
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      gradient: h == current
                          ? LinearGradient(colors: [xi.primary, xi.accent])
                          : null,
                      color: h == current ? null : xi.soft,
                      borderRadius: BorderRadius.circular(XiRadius.capsule),
                      border: h == current
                          ? null
                          : Border.all(color: xi.line, width: 0.7),
                    ),
                    child: Text(_hh(h),
                        style: TextStyle(
                            fontSize: XiType.label,
                            fontWeight: FontWeight.w600,
                            color: h == current ? xi.onMine : xi.text)),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          ],
        );
      },
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String subtitle,
    required String effect,
    required bool value,
    required Future<bool> Function(bool) onChanged,
  }) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      child: Row(
        children: [
          TideIconCircle(child: Icon(icon, size: XiIconSize.sm)),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: XiType.body,
                        fontWeight: FontWeight.w500,
                        color: xi.text)),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(subtitle,
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                ),
              ],
            ),
          ),
          TidePillButton(
              label: '试听',
              small: true,
              primary: false,
              onTap: () => _try(effect, title)),
          XiSwitch(
              value: value,
              onChanged: prefToggle(context, onChanged, what: title)),
        ],
      ),
    );
  }

  Widget _divider() {
    final xi = context.xi;
    return Divider(height: 1, color: xi.line, indent: 58, endIndent: 14);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('通知')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final p = AppPrefs.I;
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
            children: [
              TideCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    TideIconCircle(
                        child: Icon(Icons.notifications_active_outlined,
                            size: XiIconSize.sm)),
                    const SizedBox(width: XiSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('系统通知',
                              style: TextStyle(
                                  fontSize: XiType.body,
                                  fontWeight: FontWeight.w500,
                                  color: xi.text)),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                                _perm == null
                                    ? '正在确认权限'
                                    : _perm!
                                        ? '通知栏提醒已开启'
                                        : '没允许，收不到通知栏提醒',
                                style: TextStyle(
                                    fontSize: XiType.caption, color: xi.muted)),
                          ),
                        ],
                      ),
                    ),
                    if (_perm == false)
                      TidePillButton(
                          label: '去开启', small: true, onTap: _requestPerm)
                    else
                      TideCapsuleTag(_perm == null ? '确认中' : '已允许',
                          filled: _perm == true),
                  ],
                ),
              ),
              const SizedBox(height: XiSpace.md),
              // 后台真实边界明说，不承诺做不到的：新消息/审批通知靠
              // 应用进程里的连接触发，进程被系统杀掉就收不到；
              // 生活提醒走系统闹钟，不依赖进程。
              TideCard(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TideIconCircle(
                        child: Icon(Icons.info_outline,
                            size: XiIconSize.sm)),
                    const SizedBox(width: XiSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('后台能收到吗',
                              style: TextStyle(
                                  fontSize: XiType.body,
                                  fontWeight: FontWeight.w500)),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                                '切到后台或锁屏、应用没被系统关掉时，新消息和审批会弹通知（通知栏里 XiCore 运行环境还在，就说明还在跑）。'
                                '如果应用被划掉、被系统杀掉或手机重启后，新消息通知收不到，打开应用后消息都在、未读会补上。'
                                '把 XiCore 设为不省电、允许自启动，能减少被系统关掉的机会，但不能保证一直不被杀。'
                                '生活提醒走系统闹钟，就算应用被关掉到点也会响（强制停止应用或关掉通知权限时除外）。',
                                style: TextStyle(
                                    fontSize: XiType.caption,
                                    color: context.xi.muted,
                                    height: 1.5)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const TideSectionTitle('提醒',
                  padding: EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    _row(
                      icon: Icons.chat_bubble_outline,
                      title: '新消息',
                      subtitle: '回复和主动找你 · 轻铃',
                      effect: 'msg',
                      value: p.notifyNew,
                      onChanged: p.setNotifyNew,
                    ),
                    _divider(),
                    _row(
                      icon: Icons.front_hand_outlined,
                      title: '需要你点头',
                      subtitle: '审批、受阻 · 轻敲两下',
                      effect: 'approval',
                      value: p.notifyAlert,
                      onChanged: p.setNotifyAlert,
                    ),
                    _divider(),
                    _row(
                      icon: Icons.alarm_rounded,
                      title: '生活提醒',
                      subtitle: !p.lifeReminders
                          ? '「关心我的日常」里「到点提醒我」关着，这里开了也不会响'
                          : p.notifyRemind
                              ? '约定、纪念日 · 潮汐铃 · 两个开关都开着，到点会响'
                              : '关着，生活提醒到点不会响',
                      effect: 'remind',
                      value: p.notifyRemind,
                      onChanged: p.setNotifyRemind,
                    ),
                  ],
                ),
              ),
              const TideSectionTitle('免打扰',
                  padding: EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                      child: Row(
                        children: [
                          TideIconCircle(
                              child: Icon(Icons.do_not_disturb_on_outlined,
                                  size: XiIconSize.sm)),
                          const SizedBox(width: XiSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('免打扰时段',
                                    style: TextStyle(
                                        fontSize: XiType.body,
                                        fontWeight: FontWeight.w500,
                                        color: xi.text)),
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text('这段时间不弹新消息和生活提醒',
                                      style: TextStyle(
                                          fontSize: XiType.caption,
                                          color: xi.muted)),
                                ),
                              ],
                            ),
                          ),
                          XiSwitch(
                              value: p.dndOn,
                              onChanged: prefToggle(context, p.setDndOn,
                                  what: '免打扰时段')),
                        ],
                      ),
                    ),
                    if (p.dndOn) ...[
                      _divider(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        child: Row(
                          children: [
                            TidePillButton(
                                label: '从 ${_hh(p.dndStart)}',
                                small: true,
                                primary: false,
                                onTap: () => _pickHour(
                                    '免打扰从几点开始', p.dndStart, p.setDndStart)),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: XiSpace.sm),
                              child: Icon(Icons.arrow_forward_rounded,
                                  size: XiIconSize.sm, color: xi.muted),
                            ),
                            TidePillButton(
                                label: '到 ${_hh(p.dndEnd)}',
                                small: true,
                                primary: false,
                                onTap: () => _pickHour(
                                    '免打扰到几点结束', p.dndEnd, p.setDndEnd)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
