import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// XiCore v4 — 深色高级毛玻璃（与 tokens/glass 同源，默认深色、浅色保留）。
/// rgba(18,18,22,.55) + blur 24（只固定层）+ 圆角 24，红只给停止。
class V4 {
  static const ink = Color(0xFFF5F5F7);
  static const sub = Color(0xFF98989F);
  static const faint = Color(0xFF636366);
  static const navy = Color(0xFF121216);
  static const tide = XiBrand.cyan;
  static const mint = XiBrand.mint;
  static const stop = XiGlass.stop;
  static const hair = XiGlass.borderDark;
  static const inkLight = Color(0xFF0B1B2E);
  static const subLight = Color(0xFF5C6E84);
}

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

TextStyle vt(double s, FontWeight w, [Color c = V4.ink]) => TextStyle(
    fontSize: s, fontWeight: w, color: c, height: 1.4, letterSpacing: .1);

class V4Bg extends StatelessWidget {
  final Widget child;
  const V4Bg({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        RepaintBoundary(
            child: CustomPaint(
                painter: _P(_dark(context)), child: const SizedBox.expand())),
        child,
      ]);
}

class _P extends CustomPainter {
  final bool dark;
  const _P(this.dark);
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(
        r,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [
                    Color(0xFF050506),
                    Color(0xFF0A0A0C),
                    Color(0xFF101014)
                  ]
                : const [
                    Color(0xFFEEF3F7),
                    Color(0xFFFAFBFC),
                    Color(0xFFEDF2F6)
                  ],
          ).createShader(r));
    void blob(double x, double y, double rad, Color col) {
      final rect = Rect.fromCircle(
          center: Offset(x * s.width, y * s.height), radius: rad);
      c.drawCircle(
          rect.center,
          rad,
          Paint()
            ..shader = RadialGradient(colors: [col, col.withValues(alpha: 0)])
                .createShader(rect));
    }

    if (dark) {
      blob(.88, .02, s.width * .65, const Color(0x1F64D2FF));
      blob(.02, .62, s.width * .55, const Color(0x14FFFFFF));
    } else {
      blob(.9, .08, s.width * .55, const Color(0x269CC8E4));
      blob(.02, .92, s.width * .5, const Color(0x1A9AD8C8));
    }
  }

  @override
  bool shouldRepaint(covariant _P o) => o.dark != dark;
}

/// 滚动卡假玻璃（无真模糊）。
BoxDecoration v4Card({double radius = XiGlass.radius, bool dark = true}) =>
    BoxDecoration(
      gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [XiGlass.fillDarkTop, XiGlass.fillDark]
              : const [Color(0xE6FFFFFF), Color(0xBFFFFFFF)]),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
          color: dark ? XiGlass.borderDark : const Color(0xE6FFFFFF), width: 1),
      boxShadow: [
        BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .28 : .045),
            blurRadius: 16,
            offset: const Offset(0, 6))
      ],
    );

class V4Capsule extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final bool onDark;
  const V4Capsule(this.label,
      {super.key, this.icon, this.active = false, this.onDark = false});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context) || onDark;
    final fg = active ? const Color(0xFF06202E) : (dark ? V4.sub : V4.subLight);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: active
            ? V4.tide
            : (dark ? XiGlass.fillDark : const Color(0x99FFFFFF)),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: active
                ? V4.tide
                : (dark ? XiGlass.borderDark : const Color(0xE6FFFFFF))),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 6)
        ],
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
  const V4Avatar(this.text,
      {super.key,
      this.size = 50,
      this.online = false,
      this.colors = const [Color(0xFF2C2C34), Color(0xFF1F5C73)]});
  @override
  Widget build(BuildContext context) =>
      Stack(clipBehavior: Clip.none, children: [
        Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors),
                border: Border.all(color: XiGlass.borderDark, width: 1)),
            child: Text(text,
                style: vt(size * .36, FontWeight.w600, Colors.white))),
        if (online)
          Positioned(
              right: 0,
              bottom: 1,
              child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: V4.mint,
                      border: Border.all(
                          color: const Color(0xFF0A0A0C), width: 2.5)))),
      ]);
}

/// 固定层真玻璃条：blur 24。
class V4GlassBar extends StatelessWidget {
  final Widget child;
  const V4GlassBar({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return RepaintBoundary(
        child: ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: XiGlass.blur, sigmaY: XiGlass.blur),
          child: Container(
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [XiGlass.fillDarkTop, XiGlass.fillDark]
                        : const [Color(0xD9FFFFFF), Color(0xB8FFFFFF)]),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                    color: dark ? XiGlass.borderDark : const Color(0xE6FFFFFF),
                    width: 1),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? .35 : .07),
                      blurRadius: 24,
                      offset: const Offset(0, 8))
                ]),
            child: child,
          )),
    ));
  }
}

class V4Nav extends StatelessWidget {
  final int index;
  const V4Nav({super.key, this.index = 0});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    const items = [
      (Icons.chat_bubble_outline_rounded, '消息'),
      (Icons.explore_outlined, '动态'),
      (Icons.person_outline_rounded, '我的')
    ];
    return Padding(
        padding: const EdgeInsets.fromLTRB(26, 0, 26, 16),
        child: V4GlassBar(
            child: Padding(
                padding: const EdgeInsets.all(5),
                child: Row(children: [
                  for (var i = 0; i < 3; i++)
                    Expanded(
                        child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                          color: i == index
                              ? (dark ? const Color(0x24FFFFFF) : V4.inkLight)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999)),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(items[i].$1,
                            size: 19,
                            color: i == index
                                ? (dark ? V4.ink : Colors.white)
                                : V4.faint),
                        const SizedBox(height: 1),
                        Text(items[i].$2,
                            style: vt(
                                10.5,
                                FontWeight.w600,
                                i == index
                                    ? (dark ? V4.ink : Colors.white)
                                    : V4.faint)),
                      ]),
                    )),
                ]))));
  }
}

class V4Title extends StatelessWidget {
  final String kicker, title;
  final Widget? action;
  const V4Title(
      {super.key, required this.kicker, required this.title, this.action});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return Padding(
        padding: const EdgeInsets.fromLTRB(26, 20, 26, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(kicker,
                    style: vt(11, FontWeight.w600, V4.tide)
                        .copyWith(letterSpacing: 2.2)),
                const SizedBox(height: 4),
                Text(title,
                    style: vt(29, FontWeight.w700, dark ? V4.ink : V4.inkLight)
                        .copyWith(letterSpacing: -.4, height: 1.15)),
              ])),
          if (action != null) action!,
        ]));
  }
}

class V4RoundBtn extends StatelessWidget {
  final IconData icon;
  final bool dark;
  const V4RoundBtn(this.icon, {super.key, this.dark = false});
  @override
  Widget build(BuildContext context) {
    final isDark = _dark(context);
    return Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dark
                ? V4.tide
                : (isDark ? XiGlass.fillDark : const Color(0xCCFFFFFF)),
            border: Border.all(
                color: dark
                    ? V4.tide
                    : (isDark ? XiGlass.borderDark : const Color(0xE6FFFFFF)))),
        child: Icon(icon,
            size: 19,
            color: dark
                ? const Color(0xFF06202E)
                : (isDark ? V4.ink : V4.inkLight)));
  }
}
