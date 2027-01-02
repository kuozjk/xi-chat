import 'dart:math';

import 'package:flutter/services.dart';

import '../api/engine_bootstrap.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import '../widgets/tide_x_badge.dart';
import '../widgets/tr_text.dart';
import '../xi_paths.dart';
import 'home_page.dart';
import 'welcome_page.dart';

/// 首次启动准备界面：只在引擎从没真正连上过时出现一次。
///
/// 不按固定秒数放行，也不点一下跳过：状态文案和阶段进度都来自原生
/// 引擎状态文件，250ms 轮询一次；最后一步等自动登录真连上
/// （[EngineStatus] 已连接）才落“已启动过”标记并进入。之后打开
/// 应用由 main 直接进首页，引擎只在后台启动。
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with TickerProviderStateMixin {
  static const _steps = ['准备环境', '铺设环境', '启动引擎', '连接确认'];
  static const _softTimeout = Duration(minutes: 5);

  bool _leaving = false;
  bool _finishing = false;
  bool _connecting = false;
  bool _failed = false;
  bool _showEscape = false;
  String _status = '正在准备运行环境…';
  int _stage = 0;
  int _elapsedSeconds = 0;
  DateTime _startedAt = DateTime.now();
  DateTime _statusEpoch = DateTime.now();

  /// 原生报「已就绪」但自动登录一直没连上的起始时刻。超过 30 秒
  /// 还连不上就给出重试/先进入，不让人对着「已就绪」干等五分钟。
  DateTime? _readySince;
  static const _readyStuckAfter = Duration(seconds: 30);
  ForegroundPoller? _statusTimer;
  ForegroundPoller? _connectTimer;
  ForegroundPoller? _elapsedTimer;
  AnimationController? _anim;
  AnimationController? _enter;

  @override
  void initState() {
    super.initState();
    if (!AppPrefs.I.reduceMotion) {
      _anim = AnimationController(
          vsync: this, duration: const Duration(milliseconds: 2400))
        ..repeat();
      _enter = AnimationController(
          vsync: this, duration: const Duration(milliseconds: 600))
        ..forward();
    }
    // 等待秒数从进页面就逐秒走，不等环境准备完、也不等步骤变化：
    // 以前计时器在启动引擎之后才建、且只有逃生按钮出现时才刷新，
    // 秒数会卡住不动、一步完成才一次跳十几秒。
    // 后台暂停计时刷新，回前台立刻按真实时间补上（秒数不丢）。
    _elapsedTimer = ForegroundPoller(
        interval: const Duration(seconds: 1), onTick: _tickElapsed)
      ..start();
    _begin();
  }

  void _tickElapsed() {
    if (!mounted || _leaving) return;
    final now = DateTime.now();
    final readyStuck = _readySince != null &&
        now.difference(_readySince!) >= _readyStuckAfter &&
        !EngineStatus.I.isConnected;
    setState(() {
      _elapsedSeconds = now.difference(_startedAt).inSeconds;
      _showEscape =
          _failed || readyStuck || now.difference(_startedAt) >= _softTimeout;
    });
  }

  Future<void> _begin() async {
    _startedAt = DateTime.now();
    _elapsedSeconds = 0;
    _statusEpoch = _startedAt.subtract(const Duration(seconds: 2));
    await EngineBootstrap.startOwnEngineIfLocal();
    if (!mounted || _leaving) return;
    if (!XiApi.isLocalEngine) {
      _go();
      return;
    }
    _pollStatus();
    // 250ms 状态轮询/1 秒连接重试只在前台跑；切后台暂停，
    // 回前台立刻补一拍，不在后台空转读状态文件、打登录接口。
    _statusTimer?.dispose();
    _statusTimer = ForegroundPoller(
        interval: const Duration(milliseconds: 250), onTick: _pollStatus)
      ..start();
    _connectTimer?.dispose();
    _connectTimer = ForegroundPoller(
        interval: const Duration(seconds: 1), onTick: _tryConnect)
      ..start();
    _tryConnect();
  }

  Future<void> _tryConnect() async {
    if (_leaving) return;
    // 已连上就立刻放行，哪怕上一轮 ensure 还在等登录后同步：
    // 以前先看 _connecting，引擎明明连上了也得等同步全跑完
    // （人设/钥匙串行请求）才进，启动慢得像引擎没起来。
    if (EngineStatus.I.isConnected) {
      _finishConnected();
      return;
    }
    if (_connecting) return;
    _connecting = true;
    try {
      await XiAutoLogin.ensureConnected();
    } catch (_) {
    } finally {
      _connecting = false;
    }
    if (mounted && !_leaving && EngineStatus.I.isConnected) {
      _finishConnected();
    }
  }

  Future<void> _finishConnected() async {
    if (_leaving || _finishing || !mounted) return;
    _finishing = true;
    setState(() {
      _stage = _steps.length;
      _status = '已就绪';
      _failed = false;
      _showEscape = false;
    });
    // 启动叮当：真就绪这一刻响，和启动动画预览里收尾那声一致。
    XiAudio.playEffect('start');
    await EngineBootstrap.markReadyOnce();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    _go();
  }

  Future<void> _pollStatus() async {
    if (_leaving) return;
    try {
      final t = await XiPaths.file('engine-status.txt').readAsString();
      final lines = t.split('\n');
      final first = lines.first.trim();
      final ts = lines.length > 1 ? int.tryParse(lines[1].trim()) : null;
      if (first.isEmpty ||
          ts == null ||
          ts < _statusEpoch.millisecondsSinceEpoch) {
        return;
      }
      if (!mounted || _leaving) return;
      final failed = _isFailure(first);
      final stage = _stageFor(first, _stage);
      if (stage >= 3 && !failed) {
        _readySince ??= DateTime.now();
      } else {
        _readySince = null;
      }
      if (first != _status || stage != _stage || failed != _failed) {
        setState(() {
          _status = first;
          _stage = stage;
          _failed = failed;
          if (failed) _showEscape = true;
        });
      }
    } catch (_) {}
  }

  static bool _isFailure(String s) =>
      s.contains('启动失败') ||
      s.contains('解包失败') ||
      s.contains('铺设失败') ||
      s.contains('缺少运行环境') ||
      s.contains('缺少干净') ||
      s.contains('启动超时') ||
      (s.contains('引擎退出了') && !s.contains('马上重来'));

  static int _stageFor(String s, int current) {
    int next;
    if (s.contains('已就绪') || s.contains('已启动')) {
      next = 3;
    } else if (s.contains('正在启动') ||
        s.contains('等待就绪') ||
        s.contains('准备本机引擎') ||
        s.contains('引擎退出了')) {
      next = 2;
    } else if (s.contains('解包') || s.contains('铺设')) {
      next = 1;
    } else {
      next = 0;
    }
    return max(current, next);
  }

  Future<void> _retry() async {
    if (_leaving) return;
    setState(() {
      _failed = false;
      _showEscape = false;
      _status = '正在重新启动引擎…';
      _stage = 2;
      _startedAt = DateTime.now();
      _elapsedSeconds = 0;
      _statusEpoch = _startedAt.subtract(const Duration(seconds: 1));
      _readySince = null;
    });
    try {
      await const MethodChannel('xi/audio').invokeMethod('restartEngine');
    } catch (_) {
      await EngineBootstrap.startOwnEngineIfLocal();
    }
    _pollStatus();
    _tryConnect();
  }

  void _enterOffline() {
    EngineBootstrap.markReadyWhenConnected();
    _go();
  }

  Future<void> _go() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    _statusTimer?.dispose();
    _connectTimer?.dispose();
    _elapsedTimer?.dispose();
    final seen = await EngineBootstrap.welcomeSeen();
    if (!mounted) return;
    final next = seen ? const HomePage() : const WelcomePage();
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, __, ___) => next,
      transitionsBuilder: (_, a, __, child) =>
          FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  void dispose() {
    _statusTimer?.dispose();
    _connectTimer?.dispose();
    _elapsedTimer?.dispose();
    _anim?.dispose();
    _enter?.dispose();
    super.dispose();
  }

  String get _elapsedLabel {
    final m = _elapsedSeconds ~/ 60;
    final s = _elapsedSeconds % 60;
    return '已等待 $m:${s.toString().padLeft(2, '0')}';
  }

  Widget _logo() {
    final anim = _anim;
    if (anim == null) return const TideXBadge(size: 88);
    return AnimatedBuilder(
      animation: Listenable.merge([anim, _enter]),
      builder: (_, __) {
        final v = anim.value;
        final t = Curves.easeOutCubic.transform(_enter?.value ?? 1);
        final breathe = 0.5 + 0.5 * sin(v * 2 * pi);
        return Opacity(
          opacity: t,
          child: TideXBadge(size: 88, t: t, phase: v, breathe: breathe),
        );
      },
    );
  }

  Widget _progress(BuildContext context) {
    final xi = context.xi;
    return Semantics(
      label:
          '首次启动进度，第 ${min(_stage + 1, _steps.length)} 步，共 ${_steps.length} 步，$_status',
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < _steps.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: i < _stage
                          ? XiBrand.mint
                          : i == _stage
                              ? XiBrand.cyanSoft
                              : xi.line.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < _steps.length; i++)
                Expanded(
                  child: Text(
                    _steps[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: i <= _stage ? xi.text : xi.muted,
                      fontSize: 11,
                      fontWeight:
                          i == _stage ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _logo(),
                  const SizedBox(height: 28),
                  Text(
                    _status,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _failed ? xi.danger : xi.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 20),
                  _progress(context),
                  const SizedBox(height: 18),
                  Text(
                    '只等这一次，之后打开直接进 · $_elapsedLabel',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: xi.muted, fontSize: 13),
                  ),
                  if (_showEscape) ...[
                    const SizedBox(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FilledButton(
                          onPressed: _retry,
                          child: const Text('重试'),
                        ),
                        const SizedBox(width: 12),
                        TextButton(
                          onPressed: _enterOffline,
                          child: const Text('先进入'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
