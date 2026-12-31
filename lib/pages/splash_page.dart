import 'dart:async';
import 'dart:math';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../xi_paths.dart';
import 'home_page.dart';
import 'welcome_page.dart';
import '../widgets/glass.dart';
import '../widgets/tide_x_badge.dart';

/// 启动页：潮汐深海 + 潮汐波纹X动态徽章 + 进度。
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with TickerProviderStateMixin {
  late final AnimationController _intro;
  late final AnimationController _wave;
  late final Animation<double> _ease;
  bool _leaving = false;
  String _status = '正在准备…';
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    // 所有构建类型一致：本机模式一打开就拉起自带引擎并自动登录。
    () async {
      await XiAutoLogin.ensure();
      if (XiApi.isLocalEngine) {
        try {
          await const MethodChannel('xi/audio').invokeMethod('startOwnEngine');
        } catch (_) {}
      }
    }();
    _intro = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..forward();
    _wave = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2200))
      ..repeat();
    _ease = CurvedAnimation(parent: _intro, curve: Curves.easeOutCubic);
    _pollStatus();
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollStatus());
    if (AppPrefs.I.reduceMotion) {
      Future<void>.delayed(Duration.zero, _go);
    } else {
      Future<void>.delayed(const Duration(milliseconds: 1500), _go);
    }
  }

  double? _progress; // null = 还不知道到哪一步，进度条走不确定态，不假装百分比

  Future<void> _pollStatus() async {
    try {
      final t = await XiPaths.file('engine-status.txt').readAsString();
      final lines = t.split('\n');
      final first = lines.first.trim();
      final ts = lines.length > 1 ? int.tryParse(lines[1].trim()) : null;
      // 上次运行留下的旧状态不算这次的进度
      final stale = ts == null ||
          DateTime.now().millisecondsSinceEpoch - ts > 10 * 60 * 1000;
      if (!mounted) return;
      setState(() {
        if (stale) {
          _status = '正在准备…';
          _progress = null;
        } else {
          _status = first.isEmpty ? '正在准备…' : first;
          _progress = _stageProgress(first);
        }
      });
    } catch (_) {}
  }

  /// 按引擎真实状态文案估阶段；认不出的不给假百分比。
  static double? _stageProgress(String s) {
    if (s.contains('已就绪') || s.contains('已启动')) return 1;
    if (s.contains('等待就绪')) return 0.85;
    if (s.contains('正在启动')) return 0.7;
    if (s.contains('铺设') || s.contains('解包') || s.contains('取包') ||
        s.contains('读取所选')) return 0.45;
    if (s.contains('准备')) return 0.2;
    if (s.contains('失败') || s.contains('缺少') || s.contains('已停止')) {
      return 1;
    }
    return null;
  }

  Future<void> _go() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    _statusTimer?.cancel();
    bool seen = false;
    try {
      seen = await XiPaths.file('xi_welcome_seen').exists();
    } catch (_) {}
    if (!mounted) return;
    final next = seen ? const HomePage() : const WelcomePage();
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, __, ___) => next,
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _intro.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = AppPrefs.I.reduceMotion;
    final xi = context.xi;
    return GestureDetector(
      onTap: _go,
      behavior: HitTestBehavior.opaque,
      child: GlassRoot(child: Scaffold(
        backgroundColor: Colors.transparent,
        body: DecoratedBox(
          decoration: const BoxDecoration(color: Colors.transparent),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedBuilder(
                animation: Listenable.merge([_intro, _wave]),
                builder: (_, __) => CustomPaint(
                  painter: _TideSplashPainter(
                    t: reduce ? 1.0 : _ease.value,
                    wave: reduce ? 0.0 : _wave.value,
                  ),
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    const Spacer(flex: 5),
                    AnimatedBuilder(
                      animation: _intro,
                      builder: (_, child) => Opacity(
                        opacity: reduce ? 1 : _ease.value,
                        child: Transform.translate(
                          offset: Offset(0, reduce ? 0 : 12 * (1 - _ease.value)),
                          child: child,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: Listenable.merge([_intro, _wave]),
                            builder: (_, __) {
                              final breathe = reduce ? 0.5 : 0.5 + 0.5 * sin(_wave.value * pi * 2);
                              return Transform.scale(
                                scale: reduce ? 1 : 0.88 + 0.12 * _ease.value,
                                child: TideXBadge(
                                  size: 104,
                                  t: reduce ? 1 : _ease.value,
                                  phase: reduce ? 0 : _wave.value,
                                  breathe: breathe,
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 30),
                          Text(
                            'XiCore',
                            style: TextStyle(
                              color: xi.text,
                              fontSize: 38,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2.4,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(width: 36, height: 3, decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), gradient: const LinearGradient(colors: [XiBrand.cyan, XiBrand.mint]))),
                          const SizedBox(height: 14),
                          Text(
                            '陪你说说话，也帮你把事办了',
                            style: TextStyle(
                              color: xi.muted,
                              fontSize: 13,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(flex: 5),
                    Center(
                      child: SizedBox(
                        width: 132,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: _progress,
                            minHeight: 4,
                            backgroundColor: xi.line.withValues(alpha: 0.6),
                            color: XiBrand.cyanSoft,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: Colors.white.withValues(alpha: 0.06), border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.7)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(width: 6, height: 6, decoration: const BoxDecoration(shape: BoxShape.circle, color: XiBrand.mint)),
                        const SizedBox(width: 8),
                        Text(_status, style: TextStyle(color: xi.muted, fontSize: 11, letterSpacing: 0.3)),
                      ]),
                    )),
                    const Spacer(flex: 2),
                    Text(
                      '点一下跳过',
                      style: TextStyle(color: xi.muted, fontSize: 10),
                    ),
                    const SizedBox(height: 26),
                  ],
                ),
              ),
            ],
          ),
        ),
      )),
    );
  }
}

class _TideSplashPainter extends CustomPainter {
  final double t;
  final double wave;
  _TideSplashPainter({required this.t, required this.wave});
  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 390;
    final cx = size.width / 2;
    final cy = size.height * 0.36;
    final glow = Paint()
      ..shader = RadialGradient(colors: [XiBrand.cyan.withValues(alpha: 0.20 * t), Colors.transparent])
          .createShader(Rect.fromCircle(center: Offset(cx, cy), radius: 190 * u));
    canvas.drawCircle(Offset(cx, cy), 190 * u, glow);
    for (var i = 0; i < 3; i++) {
      final r = (92 + i * 34) * u;
      canvas.drawCircle(Offset(cx, cy), r, Paint()..style = PaintingStyle.stroke..strokeWidth = 0.7 * u
        ..color = XiBrand.cyan.withValues(alpha: (0.14 - i * 0.04) * t));
    }
    // fine particles
    final dot = Paint()..color = XiBrand.cyanSoft.withValues(alpha: 0.35 * t);
    for (final o in [(-118,-70),(-88,52),(104,-96),(126,30),(-140,10),(82,88)]) {
      canvas.drawCircle(Offset(cx + o.$1 * u, cy + o.$2 * u), 1.4 * u, dot);
    }
  }
  @override
  bool shouldRepaint(covariant _TideSplashPainter old) => old.t != t || old.wave != wave;
}

