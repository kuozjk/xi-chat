import 'dart:math';
import 'package:flutter/material.dart';

/// 启动页徽章三套样板：A 鲸鱼跃水 / B 潮汐波纹X / C 星鲸星座
class BadgeSamplePage extends StatelessWidget {
  final int variant; // 0,1,2
  const BadgeSamplePage({super.key, required this.variant});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF071826),
      body: Stack(fit: StackFit.expand, children: [
        const DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(center: Alignment(0, -0.35), radius: 1.1, colors: [Color(0xFF0E2E44), Color(0xFF071826)]))),
        Column(children: [
          const Spacer(flex: 5),
          Container(
            width: 132, height: 132,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(40),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x2E3EC6E0), Color(0x143ED6A5), Color(0x0DFFFFFF)]),
              border: Border.all(color: const Color(0xFF3EC6E0).withValues(alpha: 0.35), width: 0.8),
              boxShadow: [BoxShadow(color: const Color(0xFF3EC6E0).withValues(alpha: 0.18), blurRadius: 32, offset: const Offset(0, 10))],
            ),
            child: CustomPaint(painter: _BadgePainter(variant)),
          ),
          const SizedBox(height: 34),
          const Text('XiCore', style: TextStyle(color: Color(0xFFEAF6FA), fontSize: 38, fontWeight: FontWeight.w700, letterSpacing: 2.4)),
          const SizedBox(height: 14),
          Container(width: 36, height: 3, decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), gradient: const LinearGradient(colors: [Color(0xFF3EC6E0), Color(0xFF3ED6A5)]))),
          const SizedBox(height: 14),
          const Text('陪你说说话，也帮你把事办了', style: TextStyle(color: Color(0xFF8FB4C4), fontSize: 13, letterSpacing: 0.4)),
          const Spacer(flex: 5),
          Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), color: Colors.white.withValues(alpha: 0.06), border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.7)),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 6, height: 6, child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: Color(0xFF3ED6A5)))),
              SizedBox(width: 8),
              Text('正在准备…', style: TextStyle(color: Color(0xFF8FB4C4), fontSize: 11)),
            ])),
          const SizedBox(height: 60),
        ]),
      ]),
    );
  }
}

class _BadgePainter extends CustomPainter {
  final int v;
  _BadgePainter(this.v);
  Paint _grad(Rect r) => Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFF7FE3F2), Color(0xFF3EC6E0), Color(0xFF3ED6A5)]).createShader(r);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final rect = Rect.fromLTWH(16, 16, size.width - 32, size.height - 32);
    final p = _grad(rect);
    if (v == 0) {
      // A 鲸鱼跃出水面：弧形鲸身+尾鳍+水花波纹
      final body = Path()
        ..moveTo(cx - 42, cy + 18)
        ..quadraticBezierTo(cx - 30, cy - 34, cx + 14, cy - 38)
        ..quadraticBezierTo(cx + 40, cy - 40, cx + 46, cy - 18)
        ..quadraticBezierTo(cx + 30, cy - 6, cx + 8, cy + 2)
        ..quadraticBezierTo(cx - 22, cy + 12, cx - 42, cy + 18)
        ..close();
      canvas.drawPath(body, p);
      // tail fluke
      final tail = Path()
        ..moveTo(cx - 40, cy + 16)
        ..quadraticBezierTo(cx - 56, cy + 2, cx - 54, cy - 14)
        ..quadraticBezierTo(cx - 42, cy - 6, cx - 34, cy + 2)
        ..quadraticBezierTo(cx - 30, cy + 12, cx - 40, cy + 16)
        ..close();
      canvas.drawPath(tail, p);
      // eye
      canvas.drawCircle(Offset(cx + 30, cy - 22), 2.6, Paint()..color = const Color(0xFF071826));
      // water arcs + droplets
      final wave = Paint()..style = PaintingStyle.stroke..strokeWidth = 3..strokeCap = StrokeCap.round..color = const Color(0xFF3EC6E0).withValues(alpha: 0.8);
      canvas.drawArc(Rect.fromCenter(center: Offset(cx, cy + 34), width: 92, height: 26), 0.15 * pi, 0.7 * pi, false, wave);
      canvas.drawArc(Rect.fromCenter(center: Offset(cx, cy + 44), width: 64, height: 20), 0.2 * pi, 0.6 * pi, false, wave..color = const Color(0xFF3ED6A5).withValues(alpha: 0.6));
      for (final o in [(-30, -44), (6, -52), (38, -44)]) {
        canvas.drawCircle(Offset(cx + o.$1, cy + o.$2), 2.2, Paint()..color = const Color(0xFF9FE3ED));
      }
    } else if (v == 1) {
      // B 潮汐波纹 X：两条波浪交叉成 X
      for (final dir in [-1.0, 1.0]) {
        final path = Path();
        for (var i = 0; i <= 40; i++) {
          final k = i / 40;
          final x = cx - 40 + 80 * k;
          final y = cy + dir * (-36 + 72 * k) + sin(k * pi * 2) * 7 * dir;
          i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
        }
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 9..strokeCap = StrokeCap.round
          ..shader = const LinearGradient(colors: [Color(0xFF3EC6E0), Color(0xFF3ED6A5)]).createShader(rect));
      }
      canvas.drawCircle(Offset(cx, cy), 5, Paint()..color = const Color(0xFFEAF6FA));
      final ring = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xFF3EC6E0).withValues(alpha: 0.35);
      canvas.drawCircle(Offset(cx, cy), 52, ring);
    } else {
      // C 星鲸星座：鲸形轮廓点线+星点
      final pts = <Offset>[
        Offset(cx - 44, cy + 14), Offset(cx - 34, cy - 12), Offset(cx - 14, cy - 30),
        Offset(cx + 12, cy - 34), Offset(cx + 34, cy - 24), Offset(cx + 46, cy - 4),
        Offset(cx + 30, cy + 10), Offset(cx + 2, cy + 18), Offset(cx - 26, cy + 20),
      ];
      final line = Paint()..style = PaintingStyle.stroke..strokeWidth = 1.4..color = const Color(0xFF3EC6E0).withValues(alpha: 0.65);
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final pt in pts.skip(1)) { path.lineTo(pt.dx, pt.dy); }
      path.close();
      canvas.drawPath(path, line);
      // tail star branch
      canvas.drawLine(pts.first, Offset(cx - 54, cy - 8), line);
      canvas.drawLine(pts.first, Offset(cx - 52, cy + 26), line);
      for (var i = 0; i < pts.length; i++) {
        canvas.drawCircle(pts[i], i % 3 == 0 ? 3.4 : 2.2, Paint()..color = i % 3 == 0 ? const Color(0xFF9FE3ED) : const Color(0xFF3ED6A5));
      }
      canvas.drawCircle(Offset(cx - 54, cy - 8), 2.6, Paint()..color = const Color(0xFF9FE3ED));
      canvas.drawCircle(Offset(cx - 52, cy + 26), 2.6, Paint()..color = const Color(0xFF9FE3ED));
      canvas.drawCircle(Offset(cx + 30, cy - 18), 2.4, Paint()..color = const Color(0xFFEAF6FA));
      for (final o in [(-40, -44), (20, -50), (48, 22), (-8, 44)]) {
        canvas.drawCircle(Offset(cx + o.$1, cy + o.$2), 1.3, Paint()..color = const Color(0xFF9FE3ED).withValues(alpha: 0.7));
      }
    }
  }
  @override
  bool shouldRepaint(covariant _BadgePainter old) => old.v != v;
}
