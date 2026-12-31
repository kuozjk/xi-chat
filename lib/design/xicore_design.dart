import 'dart:ui';
import 'package:flutter/material.dart';

/// XiCore Design System v2 — Liquid Glass
/// 雾白底 + 深海军蓝墨色 + 汐蓝光泽。胶囊与大圆角卡片，
/// 真模糊只用于固定层（导航/输入/顶栏），滚动卡片用半透明+高光边，保证流畅。
class XiC {
  static const ink = Color(0xFF0E1E33);
  static const ink2 = Color(0xFF64748C);
  static const ink3 = Color(0xFF9AA8BC);
  static const blue = Color(0xFF3D6FD1);
  static const sky = Color(0xFF8FB8E8);
  static const navy = Color(0xFF142E4D);
  static const mint = Color(0xFF3FA98A);
  static const amber = Color(0xFFF2A93B);
  static const card = Color(0xB8FFFFFF);
  static const cardSolid = Color(0xE8FFFFFF);
  static const line = Color(0x1A16365E);
}

class XiBackground extends StatelessWidget {
  final Widget child;
  const XiBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const RepaintBoundary(child: CustomPaint(painter: _Bg(), child: SizedBox.expand())),
        child,
      ]);
}

class _Bg extends CustomPainter {
  const _Bg();
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(r, Paint()..shader = const LinearGradient(
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [Color(0xFFF2F5F8), Color(0xFFFAFBFC), Color(0xFFF0F3F7)],
    ).createShader(r));
    void blob(double x, double y, double rad, Color col) {
      final rect = Rect.fromCircle(center: Offset(x * s.width, y * s.height), radius: rad);
      c.drawCircle(rect.center, rad, Paint()..shader =
          RadialGradient(colors: [col, col.withValues(alpha: 0)]).createShader(rect));
    }
    blob(.08, .04, s.width * .6, const Color(0x2E9CC2E8));
    blob(.98, .16, s.width * .5, const Color(0x1F8FD8CC));
    blob(.88, .74, s.width * .55, const Color(0x1A8FB8E8));
    blob(.02, .95, s.width * .5, const Color(0x14B9D7EE));
  }
  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

BoxDecoration xiGlass({double radius = 28, Color? color, bool shadow = true}) => BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [
        color ?? const Color(0xE6FFFFFF),
        const Color(0xB3FFFFFF),
      ]),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0xCCFFFFFF), width: .75),
      boxShadow: shadow
          ? [BoxShadow(color: const Color(0xFF142E4D).withValues(alpha: .035), blurRadius: 28, offset: const Offset(0, 8)),
          BoxShadow(color: const Color(0xFF142E4D).withValues(alpha: .02), blurRadius: 6, offset: const Offset(0, 1))]
          : null,
    );

class XiCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  const XiCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.radius = 28});
  @override
  Widget build(BuildContext context) => Container(
        decoration: xiGlass(radius: radius),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(children: [
            Positioned(top: 0, left: radius, right: radius, child: Container(height: 1,
                decoration: const BoxDecoration(gradient: LinearGradient(colors: [
                  Color(0x00FFFFFF), Color(0xE6FFFFFF), Color(0x00FFFFFF)])))),
            Padding(padding: padding, child: child),
          ]),
        ),
      );
}

/// 固定层真玻璃：导航、输入栏、顶栏。sigma 克制，独立重绘层。
class XiFloatingGlass extends StatelessWidget {
  final Widget child;
  final double radius;
  const XiFloatingGlass({super.key, required this.child, this.radius = 999});
  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xD9FFFFFF), Color(0xA6FFFFFF)]),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: const Color(0xE6FFFFFF), width: .75),
                boxShadow: [BoxShadow(color: const Color(0xFF142E4D).withValues(alpha: .06), blurRadius: 30, offset: const Offset(0, 10))],
              ),
              child: child,
            ),
          ),
        ),
      );
}

class XiAvatar extends StatelessWidget {
  final String text;
  final double size;
  final bool online;
  final List<Color> colors;
  const XiAvatar(this.text, {super.key, this.size = 52, this.online = false,
      this.colors = const [Color(0xFF1D3E63), Color(0xFF4A729E)]});
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Container(
          width: size, height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            border: Border.all(color: Colors.white, width: 1.5),
            boxShadow: [BoxShadow(color: colors.first.withValues(alpha: .18), blurRadius: 16, offset: const Offset(0, 6))],
          ),
          alignment: Alignment.center,
          child: Text(text, style: TextStyle(color: Colors.white, fontSize: size * .38, fontWeight: FontWeight.w600)),
        ),
        if (online)
          Positioned(right: 0, bottom: 1, child: Container(
            width: 13, height: 13,
            decoration: BoxDecoration(shape: BoxShape.circle, color: XiC.mint, border: Border.all(color: Colors.white, width: 2.5)),
          )),
      ]);
}

class XiPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final Color? color;
  const XiPill(this.label, {super.key, this.icon, this.active = false, this.color});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? XiC.ink : (color ?? const Color(0xB3FFFFFF)),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? XiC.ink : const Color(0xE6FFFFFF)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: active ? Colors.white : XiC.ink2),
            const SizedBox(width: 5),
          ],
          Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: active ? Colors.white : XiC.ink2)),
        ]),
      );
}

class XiBottomNav extends StatelessWidget {
  final int index;
  const XiBottomNav({super.key, this.index = 0});
  @override
  Widget build(BuildContext context) {
    const items = [(Icons.chat_bubble_outline_rounded, '消息'), (Icons.explore_outlined, '动态'), (Icons.person_outline_rounded, '我的')];
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
      child: XiFloatingGlass(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == index ? XiC.ink : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(items[i].$1, size: 20, color: i == index ? Colors.white : XiC.ink3),
                  const SizedBox(height: 2),
                  Text(items[i].$2, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, letterSpacing: .4, color: i == index ? Colors.white : XiC.ink3)),
                ]),
              )),
          ]),
        ),
      ),
    );
  }
}

class XiHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const XiHeader({super.key, required this.title, this.subtitle, this.actions = const []});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: XiC.ink, letterSpacing: -.3)),
            if (subtitle != null) ...[
              const SizedBox(height: 3),
              Text(subtitle!, style: const TextStyle(fontSize: 12.5, color: XiC.ink2, letterSpacing: .2)),
            ],
          ])),
          ...actions,
        ]),
      );
}

class XiIconButton extends StatelessWidget {
  final IconData icon;
  final bool dark;
  const XiIconButton(this.icon, {super.key, this.dark = false});
  @override
  Widget build(BuildContext context) => Container(
        width: 42, height: 42, margin: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: dark ? XiC.ink : const Color(0xCCFFFFFF),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xF2FFFFFF)),
          boxShadow: [BoxShadow(color: const Color(0xFF16365E).withValues(alpha: .08), blurRadius: 14, offset: const Offset(0, 6))],
        ),
        child: Icon(icon, size: 20, color: dark ? Colors.white : XiC.ink),
      );
}
