import 'dart:async';
import 'dart:math' as math;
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

/// 启动页：潮汐深海 + 鲸尾水花 + 进度。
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

  Future<void> _pollStatus() async {
    try {
      final t = await XiPaths.file('engine-status.txt').readAsString();
      final first = t.split('\n').first.trim();
      if (first.isNotEmpty && mounted && first != _status) {
        setState(() => _status = first);
      }
    } catch (_) {}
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
                    const Spacer(flex: 6),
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
                          Text(
                            'XiCore',
                            style: TextStyle(
                              color: xi.text,
                              fontSize: 34,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 10),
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
                    AnimatedBuilder(
                      animation: _wave,
                      builder: (_, __) {
                        final v = reduce ? 0.35 : 0.28 + 0.24 * (0.5 + 0.5 * math.sin(_wave.value * math.pi * 2));
                        return Center(
                          child: Container(
                            width: 132,
                            height: 4,
                            decoration: BoxDecoration(
                              color: xi.line.withValues(alpha: 0.6),
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: v,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [Color(0xFF7FD3E0), Color(0xFF9FE3ED)],
                                  ),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _status,
                      style: TextStyle(color: xi.muted, fontSize: 11),
                    ),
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

  List<Offset> _qbez(Offset p0, Offset p1, Offset p2, int n) {
    return [
      for (var i = 0; i <= n; i++)
        () {
          final k = i / n;
          return Offset(
            (1 - k) * (1 - k) * p0.dx + 2 * (1 - k) * k * p1.dx + k * k * p2.dx,
            (1 - k) * (1 - k) * p0.dy + 2 * (1 - k) * k * p1.dy + k * k * p2.dy,
          );
        }()
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 390;
    final cx = size.width / 2;
    final cy = size.height * 0.33;
    // 光晕
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [const Color(0xFF5AC8DC).withValues(alpha: 0.35), Colors.transparent],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: 150 * u))
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 30 * u);
    canvas.drawCircle(Offset(cx, cy), 130 * u, glow);

    // 涟漪
    final rippleBase = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * u;
    for (var i = 0; i < 3; i++) {
      final phase = (wave + i / 3) % 1.0;
      final rx = (88 + 62 * phase) * u;
      rippleBase.color = const Color(0xFF5FBFD0).withValues(alpha: (1 - phase) * 0.28);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy + 100 * u), width: rx * 2, height: rx * 0.9),
        rippleBase,
      );
    }

    // 鲸尾
    final tail = Paint()..color = const Color(0xFF5FBFD0).withValues(alpha: t);
    canvas.save();
    canvas.translate(0, (1 - t) * 16 * u);
    final stemTop = Offset(cx, cy + 38 * u);
    final left = [
      ..._qbez(stemTop, Offset(cx - 46 * u, cy + 24 * u), Offset(cx - 78 * u, cy - 52 * u), 24),
      ..._qbez(Offset(cx - 78 * u, cy - 52 * u), Offset(cx - 28 * u, cy - 30 * u), Offset(cx, cy + 10 * u), 24),
    ];
    final right = [
      ..._qbez(stemTop, Offset(cx + 46 * u, cy + 24 * u), Offset(cx + 78 * u, cy - 52 * u), 24),
      ..._qbez(Offset(cx + 78 * u, cy - 52 * u), Offset(cx + 28 * u, cy - 30 * u), Offset(cx, cy + 10 * u), 24),
    ];
    final pLeft = Path()..addPolygon(left, true);
    final pRight = Path()..addPolygon(right, true);
    canvas.drawPath(pLeft, tail);
    canvas.drawPath(pRight, tail);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy + 42 * u), width: 18 * u, height: 68 * u),
        Radius.circular(9 * u),
      ),
      tail,
    );
    canvas.restore();

    // 海浪
    final wavePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 * u
      ..color = const Color(0xFF5FBFD0).withValues(alpha: 0.18);
    for (var k = 0; k < 2; k++) {
      final path = Path();
      for (var i = 0; i <= 60; i++) {
        final x = cx + (i - 30) * 2.4 * u;
        final y = cy + (96 + k * 18) * u + 7 * u * math.sin(i / 60 * math.pi * 2 + k + wave * 2);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, wavePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TideSplashPainter old) =>
      old.t != t || old.wave != wave;
}
