import 'dart:math';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// 全应用唯一 logo（关于页同款）：玻璃圆角底 + 外圈 + 两条波浪交叉成 X
/// + 中心珍珠。桌面图标/通知图标的矢量图与这里同一几何、同一中心。
/// [t] 入场 0..1，[phase] 波浪循环 0..1（0 = 静态）。
class TideXBadge extends StatelessWidget {
  final double size;
  final double t;
  final double phase;
  final double breathe;

  const TideXBadge({
    super.key,
    this.size = 88,
    this.t = 1,
    this.phase = 0,
    this.breathe = 0.5,
  });

  @override
  Widget build(BuildContext context) {
    // 圆角/阴影随尺寸等比：小 logo 不许套大徽章的固定圆角变形成胶囊
    final k = size / 88;
    return ExcludeSemantics(
        child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XiRadius.card * k),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x2E3EC6E0), Color(0x143ED6A5), Color(0x0DFFFFFF)],
        ),
        border: Border.all(
            color: XiBrand.cyan.withValues(alpha: 0.28 + 0.18 * breathe),
            width: 0.8),
        boxShadow: [
          BoxShadow(
            color: XiBrand.cyan.withValues(alpha: 0.12 + 0.14 * breathe),
            blurRadius: (24 + 14 * breathe) * k,
            offset: Offset(0, 8 * k),
          ),
        ],
      ),
      child: CustomPaint(painter: TideXMarkPainter(t: t, phase: phase)),
    ));
  }
}

class TideXMarkPainter extends CustomPainter {
  final double t; // entrance 0..1
  final double phase; // wave loop 0..1, 0 = static (reduce motion)
  TideXMarkPainter({required this.t, required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final u = size.width / 132; // badge sample was designed at 132
    canvas.save();
    canvas.translate(0, (1 - t) * 8);
    final rect =
        Rect.fromLTWH(16 * u, 16 * u, size.width - 32 * u, size.height - 32 * u);
    // breathing outer ring
    final breathe = 0.5 + 0.5 * sin(phase * pi * 2);
    canvas.drawCircle(
        Offset(cx, cy),
        (50 + 2 * breathe) * u,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = u
          ..color = XiBrand.cyan.withValues(alpha: (0.22 + 0.18 * breathe) * t));
    // two flowing waves crossing into X; phase shifts sine so waves travel
    for (final dir in [-1.0, 1.0]) {
      final path = Path();
      for (var i = 0; i <= 40; i++) {
        final k = i / 40;
        final x = cx + (-40 + 80 * k) * u;
        final y =
            cy + (dir * (-36 + 72 * k) + sin((k * 2 - phase * 2) * pi) * 7 * dir) * u;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 9 * u
            ..strokeCap = StrokeCap.round
            ..shader = const LinearGradient(colors: [XiBrand.cyan, XiBrand.mint])
                .createShader(rect));
    }
    // center pearl pulses gently
    canvas.drawCircle(Offset(cx, cy), (4.2 + 1.1 * breathe) * u,
        Paint()..color = XiBrand.mist.withValues(alpha: t));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant TideXMarkPainter old) =>
      old.t != t || old.phase != phase;
}
