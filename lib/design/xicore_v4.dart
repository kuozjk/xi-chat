import 'package:flutter/material.dart';
import '../theme/tokens.dart';
import 'xicore_design.dart';

/// 旧 v4 设计文件兼容层：数值已统一到成品图标准，
/// 新代码直接用 xicore_design.dart 的 Xi* 组件，别再用 V4*。
class V4 {
  static const ink = XiBrand.mist;
  static const sub = XiBrand.mist3;
  static const faint = XiBrand.faint;
  static const navy = XiBrand.deepSea2;
  static const tide = XiBrand.cyan;
  static const mint = XiBrand.mint;
  static const stop = XiGlass.stop;
  static const hair = XiGlass.borderGroup;
  static const inkLight = Color(0xFF0B1B2E);
  static const subLight = Color(0xFF52657A);
}

TextStyle vt(double s, FontWeight w, [Color c = V4.ink]) => TextStyle(
    fontSize: s, fontWeight: w, color: c, height: 1.4, letterSpacing: .1);

typedef V4Bg = XiAuroraBackground;
typedef V4Capsule = XiPill;
typedef V4Avatar = XiAvatar;
typedef V4GlassBar = XiFloatingGlass;
typedef V4Nav = XiBottomNav;

BoxDecoration v4Card({double radius = XiRadius.group, bool dark = true}) =>
    xiGlass(radius: radius, dark: dark);

class V4Title extends StatelessWidget {
  final String kicker, title;
  final Widget? action;
  const V4Title(
      {super.key, required this.kicker, required this.title, this.action});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(kicker, style: XiText.kicker(context.xi)),
                const SizedBox(height: 4),
                Text(title, style: XiText.pageTitle(context.xi)),
              ])),
          if (action != null) action!,
        ]),
      );
}

typedef V4RoundBtn = XiIconButton;
