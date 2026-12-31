import 'dart:async';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class EnginePage extends StatefulWidget {
  const EnginePage({super.key});

  @override
  State<EnginePage> createState() => _EnginePageState();
}

class _EnginePageState extends State<EnginePage> {
  static const _ch = MethodChannel('xi/audio');
  String _engineState = '';
  Timer? _enginePoll;
  DateTime? _updatedAt;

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
    _refreshEngineStatus();
    // 状态实时：页面在就每秒拉一次，不在终态停表
    _enginePoll = Timer.periodic(
        const Duration(seconds: 1), (_) => _refreshEngineStatus());
  }

  @override
  void dispose() {
    _enginePoll?.cancel();
    super.dispose();
  }

  Future<void> _refreshEngineStatus() async {
    try {
      final st = await _ch.invokeMethod<String>('getEngineStatus');
      if (!mounted) return;
      final s = (st ?? '').split('\n').first.trim();
      if (!mounted) return;
      setState(() {
        if (s.isNotEmpty) _engineState = s;
        _updatedAt = DateTime.now();
      });
    } catch (_) {}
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
    final ready = _engineState.contains('已就绪') || _engineState.contains('已启动');
    final failed = _engineState.contains('失败') ||
        _engineState.contains('缺少') ||
        _engineState.contains('超时') ||
        _engineState.contains('还没准备好');
    final stopped = _engineState.contains('已停止') || _engineState.contains('退出');
    final (icon, title, subtitle) = ready
        ? (Icons.check_circle, '已就绪', '本机引擎正常，聊天可以直接用')
        : failed
            ? (Icons.error_outline, '启动没成功', _engineState)
            : stopped
                ? (Icons.pause_circle_outline, '已停止', '点重试就能重新启动')
                : (
                    Icons.hourglass_top,
                    '正在启动…',
                    _engineState.isEmpty ? '第一次解包会久一点，好了会自动连上' : _engineState
                  );
    final timeText = _updatedAt == null ? '实时状态 · 连接中' : '实时状态 · 刚刚更新';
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
                const TideCapsuleTag('3083'),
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
                        onTap: (ready || _engineBusy) ? _stopEngine : null)),
              ]),
              const SizedBox(height: 10),
              Text('不用选端口、不用输暗号，打开应用会自动启动。',
                  style: TextStyle(fontSize: 12, color: xi.muted)),
            ]),
          ),
          const SizedBox(height: 16),
          // 第二块：重启单独一块
          TideCard(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Row(children: [
              TideIconCircle(
                  child: Icon(Icons.restart_alt, size: 18, color: xi.primary)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('重启引擎',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(ready ? '会断开几秒，数据都还在' : '引擎就绪后才能重启',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ])),
              _RestartPill(
                  enabled: ready, onTap: ready ? _restartEngine : null),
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
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: LinearGradient(colors: [xi.primary, xi.accent]),
          boxShadow: [
            BoxShadow(
                color: xi.primary.withValues(alpha: 0.35),
                blurRadius: 14,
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
              padding: const EdgeInsets.symmetric(horizontal: 18),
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
                Icon(Icons.restart_alt, size: 16, color: xi.primary),
                const SizedBox(width: 6),
                Text('重启',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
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
