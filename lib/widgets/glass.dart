import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// 全局柔和光斑背景（静态一次绘制，不随滚动重绘）。
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return RepaintBoundary(
      child: CustomPaint(
        painter: _GlassBgPainter(dark: dark),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 每个页面自带的背景层：路由切换时不会透出上一页。
class GlassRoot extends StatelessWidget {
  final Widget child;
  const GlassRoot({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const GlassBackground(),
        child,
      ],
    );
  }
}

class _GlassBgPainter extends CustomPainter {
  final bool dark;
  _GlassBgPainter({required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final grad = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: dark
          ? [const Color(0xFF0A1F28), const Color(0xFF0E2A34)]
          : [const Color(0xFFEAF7F9), const Color(0xFFF8FCFD)],
    );
    canvas.drawRect(rect, Paint()..shader = grad.createShader(rect));

    void blob(double fx, double fy, double r, Color c) {
      final p = Paint()
        ..color = c
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.55);
      canvas.drawCircle(Offset(fx * w, fy * h), r, p);
    }

    if (dark) {
      blob(0.18, 0.16, w * 0.42, const Color(0x99248AA0));
      blob(0.92, 0.10, w * 0.36, const Color(0x7740A8BC));
      blob(0.80, 0.46, w * 0.44, const Color(0x88206070));
      blob(0.15, 0.78, w * 0.46, const Color(0x772A8899));
    } else {
      blob(0.10, 0.15, w * 0.42, const Color(0xB3A9E0EB));
      blob(0.92, 0.08, w * 0.36, const Color(0xA6C4E8F2));
      blob(0.85, 0.36, w * 0.40, const Color(0x8CFFE0D0));
      blob(0.16, 0.50, w * 0.38, const Color(0x8CCCE2FF));
      blob(0.78, 0.76, w * 0.44, const Color(0x8CB6EAE0));
      blob(0.15, 0.90, w * 0.36, const Color(0x70FFE2E8));
    }

    final wv = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = dark ? const Color(0x2E57C7D8) : const Color(0x5578CDE0);
    for (var k = 0; k < 3; k++) {
      final path = Path();
      for (double x = -10; x <= w + 12; x += 6) {
        final y = h * (0.83 + k * 0.055) +
            (10 + k * 3) * math.sin((x / w) * math.pi * 4 + k);
        if (x == -10) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, wv);
    }
  }

  @override
  bool shouldRepaint(covariant _GlassBgPainter old) => old.dark != dark;
}

/// 真模糊玻璃（只给固定层：底栏、输入栏、顶栏、弹层、弹窗、海面卡）。
/// 开「减少动画」/系统关闭动画时自动降级为半透明不模糊。
class GlassBlur extends StatelessWidget {
  final Widget child;
  final BorderRadius? borderRadius;
  final double blur;
  final BoxDecoration? decoration;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  const GlassBlur({
    super.key,
    required this.child,
    this.borderRadius,
    this.blur = 14,
    this.decoration,
    this.padding,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = borderRadius ?? BorderRadius.circular(24);
    final disable = MediaQuery.of(context).disableAnimations;
    final deco = decoration ??
        BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0x3AFFFFFF), Color(0x1AFFFFFF)]
                : const [Color(0xE6FFFFFF), Color(0xC4FFFFFF)],
          ),
          borderRadius: r,
          border: Border.all(
              color: dark ? const Color(0x3DFFFFFF) : const Color(0xF2FFFFFF),
              width: 1),
          boxShadow: [
            BoxShadow(
              color: (dark ? Colors.black : const Color(0xFF0F3C48))
                  .withValues(alpha: dark ? 0.28 : 0.08),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        );
    final body = Container(
      margin: margin,
      padding: padding,
      decoration: deco,
      child: child,
    );
    if (disable) {
      return ClipRRect(borderRadius: r, child: body);
    }
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: body,
      ),
    );
  }
}

/// 玻璃弹窗：深青半透明遮罩 + 打开时背景模糊（模拟液态玻璃）。
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: const Color(0x66102A33),
    builder: (ctx) => builder(ctx),
  );
}

/// 玻璃底部弹层：顶部圆角 28、磨砂、深青遮罩、顶部拖动条。
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: const Color(0x66102A33),
    builder: (ctx) {
      final dark = Theme.of(ctx).brightness == Brightness.dark;
      final disable = MediaQuery.of(ctx).disableAnimations;
      final body = GlassBlur(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        blur: 16,
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: dark ? const Color(0x55FFFFFF) : const Color(0xFFB9D5DC),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Flexible(child: builder(ctx)),
          ],
        ),
      );
      return SafeArea(top: false, child: body);
    },
  );
}
