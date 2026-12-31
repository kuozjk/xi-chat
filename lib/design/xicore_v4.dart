import 'dart:ui';
import 'package:flutter/material.dart';

/// XiCore v4 — Tide Glass. Editorial hierarchy, one grouped card per section,
/// capsules for actions/filters/nav. No heavy shadows; depth from glass + hairlines.
class V4 {
  static const ink = Color(0xFF0B1B2E);
  static const sub = Color(0xFF5C6E84);
  static const faint = Color(0xFF93A3B8);
  static const navy = Color(0xFF0E2A47);
  static const tide = Color(0xFF2E7FA8);
  static const mint = Color(0xFF35A37E);
  static const hair = Color(0x1416324E);
}

TextStyle vt(double s, FontWeight w, [Color c = V4.ink]) =>
    TextStyle(fontSize: s, fontWeight: w, color: c, height: 1.4, letterSpacing: .1);

class V4Bg extends StatelessWidget {
  final Widget child;
  const V4Bg({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const RepaintBoundary(child: CustomPaint(painter: _P(), child: SizedBox.expand())),
        child,
      ]);
}

class _P extends CustomPainter {
  const _P();
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(r, Paint()..shader = const LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFFEEF3F7), Color(0xFFFAFBFC), Color(0xFFEDF2F6)],
    ).createShader(r));
    // tide arcs, top-right
    for (var i = 0; i < 3; i++) {
      c.drawCircle(Offset(s.width * 1.02, -s.height * .04), s.width * (.34 + i * .16),
          Paint()..style = PaintingStyle.stroke..strokeWidth = 1
            ..color = const Color(0xFF2E7FA8).withValues(alpha: .10 - i * .025));
    }
    void blob(double x, double y, double rad, Color col) {
      final rect = Rect.fromCircle(center: Offset(x * s.width, y * s.height), radius: rad);
      c.drawCircle(rect.center, rad, Paint()..shader =
          RadialGradient(colors: [col, col.withValues(alpha: 0)]).createShader(rect));
    }
    blob(.9, .08, s.width * .55, const Color(0x269CC8E4));
    blob(.02, .92, s.width * .5, const Color(0x1A9AD8C8));
  }
  @override
  bool shouldRepaint(covariant CustomPainter o) => false;
}

BoxDecoration v4Card({double radius = 30}) => BoxDecoration(
      color: const Color(0xBFFFFFFF),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0xE6FFFFFF), width: .8),
      boxShadow: [BoxShadow(color: V4.navy.withValues(alpha: .045), blurRadius: 24, offset: const Offset(0, 8))],
    );

class V4Capsule extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final bool onDark;
  const V4Capsule(this.label, {super.key, this.icon, this.active = false, this.onDark = false});
  @override
  Widget build(BuildContext context) {
    final fg = active ? Colors.white : (onDark ? Colors.white : V4.sub);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: active ? V4.ink : (onDark ? const Color(0x2EFFFFFF) : const Color(0x99FFFFFF)),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: onDark ? const Color(0x40FFFFFF) : const Color(0xE6FFFFFF)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
        Text(label, style: vt(12.5, FontWeight.w600, fg)),
      ]),
    );
  }
}

class V4Avatar extends StatelessWidget {
  final String text;
  final double size;
  final bool online;
  final List<Color> colors;
  const V4Avatar(this.text, {super.key, this.size = 50, this.online = false,
      this.colors = const [Color(0xFF16365E), Color(0xFF2E7FA8)]});
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Container(width: size, height: size, alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            border: Border.all(color: Colors.white, width: 1.5)),
          child: Text(text, style: vt(size * .36, FontWeight.w600, Colors.white))),
        if (online) Positioned(right: 0, bottom: 1, child: Container(width: 12, height: 12,
          decoration: BoxDecoration(shape: BoxShape.circle, color: V4.mint,
            border: Border.all(color: Colors.white, width: 2.5)))),
      ]);
}

class V4GlassBar extends StatelessWidget {
  final Widget child;
  const V4GlassBar({super.key, required this.child});
  @override
  Widget build(BuildContext context) => RepaintBoundary(child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            decoration: BoxDecoration(color: const Color(0xB8FFFFFF),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0xE6FFFFFF), width: .8),
              boxShadow: [BoxShadow(color: V4.navy.withValues(alpha: .07), blurRadius: 28, offset: const Offset(0, 10))]),
            child: child)),
      ));
}

class V4Nav extends StatelessWidget {
  final int index;
  const V4Nav({super.key, this.index = 0});
  @override
  Widget build(BuildContext context) {
    const items = [(Icons.chat_bubble_outline_rounded, '消息'),
      (Icons.explore_outlined, '动态'), (Icons.person_outline_rounded, '我的')];
    return Padding(padding: const EdgeInsets.fromLTRB(26, 0, 26, 16),
      child: V4GlassBar(child: Padding(padding: const EdgeInsets.all(5),
        child: Row(children: [
          for (var i = 0; i < 3; i++) Expanded(child: Container(
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(color: i == index ? V4.ink : Colors.transparent,
              borderRadius: BorderRadius.circular(999)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(items[i].$1, size: 19, color: i == index ? Colors.white : V4.faint),
              const SizedBox(height: 1),
              Text(items[i].$2, style: vt(10.5, FontWeight.w600, i == index ? Colors.white : V4.faint)),
            ]))),
        ]))));
  }
}

class V4Title extends StatelessWidget {
  final String kicker, title;
  final Widget? action;
  const V4Title({super.key, required this.kicker, required this.title, this.action});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(26, 20, 26, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kicker, style: vt(11, FontWeight.w600, V4.tide).copyWith(letterSpacing: 2.2)),
            const SizedBox(height: 4),
            Text(title, style: vt(29, FontWeight.w600).copyWith(letterSpacing: -.4, height: 1.15)),
          ])),
          if (action != null) action!,
        ]));
}

class V4RoundBtn extends StatelessWidget {
  final IconData icon;
  final bool dark;
  const V4RoundBtn(this.icon, {super.key, this.dark = false});
  @override
  Widget build(BuildContext context) => Container(width: 42, height: 42,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: dark ? V4.ink : const Color(0xCCFFFFFF),
          border: Border.all(color: const Color(0xE6FFFFFF))),
        child: Icon(icon, size: 19, color: dark ? Colors.white : V4.ink));
}
