import 'dart:ui';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// XiCore Design System — 深色高级毛玻璃（默认深色，浅色保留）。
/// 参考值统一走 [XiGlass]：rgba(18,18,22,.55) + blur 24 + 圆角 24，
/// 红色只给停止/危险。真模糊只用于固定层（导航/输入/顶栏），
/// 滚动卡片用同色半透明假玻璃，保证流畅。
class XiC {
  static const ink = Color(0xFFF5F5F7); // 深色主字
  static const ink2 = Color(0xFF98989F);
  static const ink3 = Color(0xFF636366);
  static const blue = XiBrand.cyan; // 冰蓝主色
  static const sky = XiBrand.cyanSoft;
  static const navy = Color(0xFF121216); // 玻璃基色
  static const mint = XiBrand.mint;
  static const amber = XiBrand.warning;
  static const stop = XiGlass.stop; // 红停止
  static const card = XiGlass.fillDark;
  static const cardSolid = XiGlass.fillDarkStrong;
  static const line = XiGlass.borderDark;
  // 浅色保留
  static const inkLight = Color(0xFF0E1E33);
  static const ink2Light = Color(0xFF64748C);
}

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

class XiBackground extends StatelessWidget {
  final Widget child;
  const XiBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
          child:
              CustomPaint(painter: _Bg(dark), child: const SizedBox.expand())),
      child,
    ]);
  }
}

class _Bg extends CustomPainter {
  final bool dark;
  const _Bg(this.dark);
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
                    Color(0xFFF2F5F8),
                    Color(0xFFFAFBFC),
                    Color(0xFFF0F3F7)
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
      blob(.08, .04, s.width * .6, const Color(0x2E9CC2E8));
      blob(.98, .16, s.width * .5, const Color(0x1F8FD8CC));
      blob(.88, .74, s.width * .55, const Color(0x1A8FB8E8));
    }
  }

  @override
  bool shouldRepaint(covariant _Bg old) => old.dark != dark;
}

/// 滚动卡假玻璃装饰（无真模糊）：深色 rgba(18,18,22,.55)，浅色雾白。
BoxDecoration xiGlass(
        {double radius = XiGlass.radius,
        Color? color,
        bool shadow = true,
        bool dark = true}) =>
    BoxDecoration(
      gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [color ?? XiGlass.fillDarkTop, XiGlass.fillDark]
              : [color ?? const Color(0xE6FFFFFF), const Color(0xB3FFFFFF)]),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
          color: dark ? XiGlass.borderDark : const Color(0xCCFFFFFF), width: 1),
      boxShadow: shadow
          ? [
              BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .28 : .05),
                  blurRadius: 16,
                  offset: const Offset(0, 6))
            ]
          : null,
    );

class XiCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  const XiCard(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(18),
      this.radius = XiGlass.radius});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return Container(
      decoration: xiGlass(radius: radius, dark: dark),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(children: [
          Positioned(
              top: 0,
              left: radius,
              right: radius,
              child: Container(
                  height: 1,
                  decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                    Colors.transparent,
                    dark ? XiGlass.highlightDark : const Color(0xE6FFFFFF),
                    Colors.transparent
                  ])))),
          Padding(padding: padding, child: child),
        ]),
      ),
    );
  }
}

/// 固定层真玻璃：导航、输入栏、顶栏。blur 24，独立重绘层。
class XiFloatingGlass extends StatelessWidget {
  final Widget child;
  final double radius;
  const XiFloatingGlass({super.key, required this.child, this.radius = 999});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: XiGlass.blur, sigmaY: XiGlass.blur),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: dark
                      ? const [XiGlass.fillDarkTop, XiGlass.fillDark]
                      : const [Color(0xD9FFFFFF), Color(0xA6FFFFFF)]),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                  color: dark ? XiGlass.borderDark : const Color(0xE6FFFFFF),
                  width: 1),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? .35 : .06),
                    blurRadius: 24,
                    offset: const Offset(0, 8))
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class XiAvatar extends StatelessWidget {
  final String text;
  final double size;
  final bool online;
  final List<Color> colors;
  const XiAvatar(this.text,
      {super.key,
      this.size = 52,
      this.online = false,
      this.colors = const [Color(0xFF2C2C34), Color(0xFF1F5C73)]});
  @override
  Widget build(BuildContext context) =>
      Stack(clipBehavior: Clip.none, children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors),
            border: Border.all(color: XiGlass.borderDark, width: 1),
          ),
          alignment: Alignment.center,
          child: Text(text,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: size * .38,
                  fontWeight: FontWeight.w600)),
        ),
        if (online)
          Positioned(
              right: 0,
              bottom: 1,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: XiC.mint,
                    border:
                        Border.all(color: const Color(0xFF0A0A0C), width: 2.5)),
              )),
      ]);
}

class XiPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final Color? color;
  const XiPill(this.label,
      {super.key, this.icon, this.active = false, this.color});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final fg = active
        ? (dark ? const Color(0xFF06202E) : Colors.white)
        : (dark ? XiC.ink2 : XiC.ink2Light);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: active
            ? XiC.blue
            : (color ?? (dark ? XiGlass.fillDark : const Color(0xB3FFFFFF))),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: active
                ? XiC.blue
                : (dark ? XiGlass.borderDark : const Color(0xE6FFFFFF))),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
        ],
        Text(label,
            style: TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
      ]),
    );
  }
}

class XiBottomNav extends StatelessWidget {
  final int index;
  const XiBottomNav({super.key, this.index = 0});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    const items = [
      (Icons.chat_bubble_outline_rounded, '消息'),
      (Icons.explore_outlined, '动态'),
      (Icons.person_outline_rounded, '我的')
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
      child: XiFloatingGlass(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                  child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: i == index
                      ? (dark ? const Color(0x24FFFFFF) : XiC.inkLight)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(items[i].$1,
                      size: 20,
                      color: i == index
                          ? (dark ? XiC.ink : Colors.white)
                          : XiC.ink3),
                  const SizedBox(height: 2),
                  Text(items[i].$2,
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .4,
                          color: i == index
                              ? (dark ? XiC.ink : Colors.white)
                              : XiC.ink3)),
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
  const XiHeader(
      {super.key, required this.title, this.subtitle, this.actions = const []});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: dark ? XiC.ink : XiC.inkLight,
                  letterSpacing: -.4)),
          if (subtitle != null) ...[
            const SizedBox(height: 3),
            Text(subtitle!,
                style: TextStyle(
                    fontSize: 12.5,
                    color: dark ? XiC.ink2 : XiC.ink2Light,
                    letterSpacing: .2)),
          ],
        ])),
        ...actions,
      ]),
    );
  }
}

class XiIconButton extends StatelessWidget {
  final IconData icon;
  final bool dark;
  const XiIconButton(this.icon, {super.key, this.dark = false});
  @override
  Widget build(BuildContext context) {
    final isDark = _dark(context);
    return Container(
      width: 42,
      height: 42,
      margin: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        color: dark
            ? XiC.blue
            : (isDark ? XiGlass.fillDark : const Color(0xCCFFFFFF)),
        shape: BoxShape.circle,
        border: Border.all(
            color: dark
                ? XiC.blue
                : (isDark ? XiGlass.borderDark : const Color(0xF2FFFFFF))),
      ),
      child: Icon(icon,
          size: 20,
          color: dark
              ? const Color(0xFF06202E)
              : (isDark ? XiC.ink : XiC.inkLight)),
    );
  }
}
