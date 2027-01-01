import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import '../api/engine_status.dart';
import '../api/xi_auto_login.dart';

/// 引擎状态文案分类（与原生 EngineService 写的状态串对齐）。
bool xiEngineReady(String s) => s.contains('已就绪') || s.contains('已启动');
bool xiEngineFailed(String s) =>
    s.contains('失败') ||
    s.contains('缺少') ||
    s.contains('超时') ||
    s.contains('还没准备好');
bool xiEngineStopped(String s) => s.contains('已停止') || s.contains('退出');

/// 停止可用：就绪/启动中/失败态都行。失败态进程可能还挂死活着，
/// 以前停止禁用 = 死局，只能杀应用；现在失败态也能停。
bool xiEngineCanStop(String s) =>
    s.isNotEmpty && (!xiEngineStopped(s) || xiEngineFailed(s));

/// 重启可用：就绪/启动中/失败态都行（原生先停再拉，挂死也能救）。
/// 已停止时用「启动」即可，重启不重复给。失败文案里带「退出」
/// 时按失败算，不被「已停止」分类吞掉。
bool xiEngineCanRestart(String s) =>
    s.isNotEmpty && (!xiEngineStopped(s) || xiEngineFailed(s));

class EnginePage extends StatefulWidget {
  const EnginePage({super.key});

  @override
  State<EnginePage> createState() => _EnginePageState();
}

class _EnginePageState extends State<EnginePage> {
  static const _ch = MethodChannel('xi/audio');
  String _engineState = '';
  ForegroundPoller? _enginePoll;
  DateTime? _statusAt;
  DateTime? _checkedAt;

  bool get _engineBusy {
    final s = _engineState;
    return s.isEmpty ||
        (!s.contains('失败') &&
            !s.contains('还没准备好') &&
            !s.contains('缺少') &&
            !s.contains('超时') &&
            !(s.contains('已就绪') || s.contains('已启动')) &&
            !s.contains('已停止') &&
            !s.contains('退出'));
  }

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngineStatus);
    _refreshEngineStatus();
    // 状态实时：前台每秒拉一次；切后台暂停，回前台立刻补一拍。
    _enginePoll = ForegroundPoller(
        interval: const Duration(seconds: 1),
        onTick: _refreshEngineStatus)
      ..start();
  }

  void _onEngineStatus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _enginePoll?.dispose();
    EngineStatus.I.removeListener(_onEngineStatus);
    super.dispose();
  }

  Future<void> _refreshEngineStatus() async {
    try {
      final st = await _ch.invokeMethod<String>('getEngineStatus');
      if (!mounted) return;
      final lines = (st ?? '').split('\n');
      final s = lines.first.trim();
      // 第二行是引擎写状态的真实时间戳，不拿“刚刚”糊弄
      final ts = lines.length > 1 ? int.tryParse(lines[1].trim()) : null;
      setState(() {
        if (s.isNotEmpty) _engineState = s;
        _statusAt = ts == null ? null : DateTime.fromMillisecondsSinceEpoch(ts);
        _checkedAt = DateTime.now();
      });
      // 进程就绪但还没连上：主动登录（3 秒节流），连上后各页同步翻状态。
      final now = DateTime.now();
      if ((s.contains('已就绪') || s.contains('已启动')) &&
          !EngineStatus.I.isConnected &&
          (_lastEnsureAt == null ||
              now.difference(_lastEnsureAt!) > const Duration(seconds: 3))) {
        _lastEnsureAt = now;
        XiAutoLogin.ensure();
      }
    } catch (_) {}
  }

  DateTime? _lastEnsureAt;

  Future<void> _pickRootfs() async {
    try {
      final ok = await _ch.invokeMethod<bool>('pickRootfs');
      if (!mounted) return;
      if (ok == true) {
        setState(() => _engineState = '正在读取所选的环境包…');
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('选好了，正在装运行环境，第一次要几分钟')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没选上：$e')));
      }
    }
  }

  Future<void> _restartEngine() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.restart_alt_rounded,
        title: const Text('重启引擎？'),
        content: Text('会断开几秒，等于关掉再开；数据、设置、记忆都还在。',
            style: TextStyle(fontSize: 13, color: ctx.xi.muted)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('重启')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('restartEngine');
      EngineStatus.I.reportOffline('引擎重启中', force: true);
      if (mounted) {
        setState(() => _engineState = '正在重启…');
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('正在重启引擎，等十几秒再聊')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('重启没成：$e')));
      }
    }
  }

  Future<void> _startOwnEngine() async {
    try {
      try {
        await _ch.invokeMethod('requestNotifyPermission');
      } catch (_) {}
      await _ch.invokeMethod('startOwnEngine');
      if (mounted) setState(() => _engineState = '正在启动…');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _refreshEngineStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('正在准备本机引擎（第一次解包要几分钟），好了会自动连上')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('启动没成：$e')));
      }
    }
  }

  Future<void> _stopEngine() async {
    try {
      await _ch.invokeMethod('stopEngine');
      EngineStatus.I.reportOffline('本机引擎已停止', force: true);
      if (mounted) {
        setState(() => _engineState = '正在停止…');
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('正在停止引擎')));
      }
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _refreshEngineStatus();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('停止没成：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ready = xiEngineReady(_engineState);
    final failed = xiEngineFailed(_engineState);
    final stopped = xiEngineStopped(_engineState);
    // 进程就绪 ≠ 已连上：连接状态只认 EngineStatus，分开说真话。
    final (icon, title, subtitle) = ready
        ? switch (EngineStatus.I.connection) {
            EngineConnection.connected => (
                Icons.check_circle,
                '已就绪 · 已连接',
                '本机引擎正常，聊天可以直接用'
              ),
            EngineConnection.checking => (
                Icons.hourglass_top,
                '运行中 · 连接中',
                '引擎进程在跑，正在登录连接…'
              ),
            EngineConnection.offline => (
                Icons.cloud_off_outlined,
                '运行中 · 还没连上',
                '引擎进程在跑，但还没连上${EngineStatus.I.reason.isEmpty ? '' : '：${EngineStatus.I.reason}'}，正在自动重试'
              ),
          }
        : failed
            ? (Icons.error_outline, '启动没成功', _engineState)
            : stopped
                ? (Icons.pause_circle_outline, '已停止', '点重试就能重新启动')
                : (
                    Icons.hourglass_top,
                    '正在启动…',
                    _engineState.isEmpty ? '第一次解包会久一点，好了会自动连上' : _engineState
                  );
    String hhmm(DateTime t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
    final age =
        _statusAt == null ? null : DateTime.now().difference(_statusAt!);
    final timeText = _checkedAt == null
        ? '正在读状态…'
        : _statusAt == null
            ? '状态时间未知 · ${_checkedAt == null ? '' : hhmm(_checkedAt!)} 查的'
            : age != null && age.inMinutes >= 2 && !ready && !stopped
                ? '状态停在 ${hhmm(_statusAt!)}，${age.inMinutes} 分钟没变，可能卡住了'
                : '状态更新于 ${hhmm(_statusAt!)}';
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('本机引擎')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          // 第一块：状态 + 启动/停止在一块
          TideCard(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                TideIconCircle(child: Icon(icon, size: 20, color: xi.primary)),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(subtitle,
                          style: TextStyle(
                              fontSize: 13, color: xi.muted, height: 1.4)),
                    ])),
                const TideCapsuleTag('本机运行'),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ready
                            ? xi.accent
                            : (failed ? xi.danger : xi.primary))),
                const SizedBox(width: 8),
                Text(timeText, style: TextStyle(fontSize: 12, color: xi.muted)),
              ]),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                    child: TidePillButton(
                        label: '启动',
                        onTap:
                            (ready || _engineBusy) ? null : _startOwnEngine)),
                const SizedBox(width: 12),
                Expanded(
                    child: TidePillButton(
                        label: '停止',
                        primary: false,
                        danger: true,
                        // 失败态也给停：进程可能挂死活着，不能成死局
                        onTap: xiEngineCanStop(_engineState)
                            ? _stopEngine
                            : null)),
              ]),
              const SizedBox(height: 10),
              Text('不用设置，打开应用会自动启动。',
                  style: TextStyle(fontSize: 12, color: xi.muted)),
            ]),
          ),
          const SizedBox(height: 16),
          // 第二块：重启单独一块
          TideCard(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: [
              TideIconCircle(
                  child: Icon(Icons.restart_alt, size: 16, color: xi.primary)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('重启引擎',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                        ready
                            ? '会断开几秒，数据都还在'
                            : failed
                                ? '引擎没起来时点这里重新拉起'
                                : stopped
                                    ? '先点上面的启动'
                                    : '启动中也能重启，会重新拉起',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ])),
              _RestartPill(
                  enabled: xiEngineCanRestart(_engineState),
                  onTap: xiEngineCanRestart(_engineState)
                      ? _restartEngine
                      : null),
            ]),
          ),
          const SizedBox(height: 16),
          // 运行环境包单独入口：缺包/坏包时从这里选，不用重装
          TideCard(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Row(children: [
              TideIconCircle(
                  child: Icon(Icons.inventory_2_outlined,
                      size: 18, color: xi.primary)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('运行环境包',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(failed ? '引擎没起来多半是缺这个包，选一个就能装' : '一般不用管；引擎起不来时从这里重新选',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ])),
              TidePillButton(
                  label: '选择', small: true, primary: false, onTap: _pickRootfs),
            ]),
          ),
        ],
      ),
    ));
  }
}

/// 精致重启胶囊：青蓝薄荷渐变描边 + 玻璃底 + 辉光 + 刷新图标。
class _RestartPill extends StatelessWidget {
  final bool enabled;
  final VoidCallback? onTap;
  const _RestartPill({required this.enabled, this.onTap});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Container(
        height: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: LinearGradient(colors: [xi.primary, xi.accent]),
          boxShadow: [
            BoxShadow(
                color: xi.primary.withValues(alpha: 0.35),
                blurRadius: 8,
                offset: const Offset(0, 4))
          ],
        ),
        padding: const EdgeInsets.all(1.2),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      xi.primary.withValues(alpha: 0.28),
                      xi.accent.withValues(alpha: 0.14)
                    ]),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.restart_alt, size: 14, color: xi.primary),
                const SizedBox(width: 6),
                Text('重启',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: xi.text,
                        letterSpacing: 1)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
