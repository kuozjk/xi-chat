import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/tokens.dart';
import '../theme/app_prefs.dart';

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
/// 嵌套时只画一层：首页外层 + 三个页签各带一层，以前同屏叠了
/// 两张全屏渐变光斑图，白白多一层全屏混合。内层检测到祖先已
/// 有背景就直接透传，观感一模一样（同一张背景）。
/// 路由之间是兄弟不是父子，新推的页面照样自带背景、不透上一页。
class GlassRoot extends StatelessWidget {
  final Widget child;
  const GlassRoot({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (context.dependOnInheritedWidgetOfExactType<_GlassRootScope>() != null) {
      return child;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const GlassBackground(),
        _GlassRootScope(child: child),
      ],
    );
  }
}

class _GlassRootScope extends InheritedWidget {
  const _GlassRootScope({required super.child});

  @override
  bool updateShouldNotify(covariant _GlassRootScope oldWidget) => false;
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
          ? const [Color(0xFF0D1222), Color(0xFF05070D)]
          : [const Color(0xFFDCEAF6), const Color(0xFFF5F8FB)],
    );
    canvas.drawRect(rect, Paint()..shader = grad.createShader(rect));

    void blob(double fx, double fy, double r, Color c) {
      // 径向渐变代替大半径 MaskFilter.blur：静态层一次绘制
      final center = Offset(fx * w, fy * h);
      final rect = Rect.fromCircle(center: center, radius: r);
      final p = Paint()
        ..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)])
            .createShader(rect);
      canvas.drawCircle(center, r, p);
    }

    if (dark) {
      // 极光夜色（成品图/样板数值）：右上青、左中靛、右下紫，
      // 近黑底上三团压暗的光晕，玻璃面有东西可透不抢内容。
      blob(1.02, -0.08, w * 0.62, XiBrand.auroraTeal.withValues(alpha: 0.72));
      blob(-0.18, 0.34, w * 0.52, XiBrand.auroraIndigo.withValues(alpha: 0.58));
      blob(1.05, 1.04, w * 0.60, XiBrand.auroraPurple.withValues(alpha: 0.62));
      // 斜向极光带：横向渐变多边形（不用 maskBlur，静态零成本）
      final band = Path()
        ..moveTo(-50, h * .31)
        ..lineTo(w + 50, h * .11)
        ..lineTo(w + 50, h * .25)
        ..lineTo(-50, h * .49)
        ..close();
      canvas.drawPath(
          band,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Color(0x000A3442), Color(0x2E0A4A5A), Color(0x000A3442)],
            ).createShader(rect));
    } else {
      blob(0.10, 0.15, w * 0.42, const Color(0x669FC6E8));
      blob(0.92, 0.08, w * 0.36, const Color(0x59B9D7EE));
      blob(0.85, 0.36, w * 0.40, const Color(0x33D8E8F5));
      blob(0.16, 0.50, w * 0.38, const Color(0x4D9DBFE3));
      blob(0.78, 0.76, w * 0.44, const Color(0x38A9CBE8));
      blob(0.15, 0.90, w * 0.36, const Color(0x2EFFFFFF));
    }
  }

  @override
  bool shouldRepaint(covariant _GlassBgPainter old) => old.dark != dark;
}

/// 玻璃填充三段渐变（斜向反光若有若无）：左上微亮白 → 基色 → 右下极淡。
/// tier 决定实/轻/行填充；浅色走雾白。供各共用组件统一取。
LinearGradient xiGlassGradient(
    {required bool dark, XiGlassTier tier = XiGlassTier.group}) {
  if (!dark) {
    return const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xE6FFFFFF), Color(0xB8FFFFFF), Color(0xD9FFFFFF)],
      stops: xiSheenStops,
    );
  }
  final (top, base) = switch (tier) {
    XiGlassTier.hero => (XiGlass.fillHeroTop, XiGlass.fillHero),
    XiGlassTier.row => (XiGlass.fillGroupTop, XiGlass.fillRow),
    _ => (XiGlass.fillGroupTop, XiGlass.fillGroup),
  };
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    // 反光段：白 4% 混入上沿，中段落回基色，右下白 1.5%
    colors: [
      Color.alphaBlend(Colors.white.withValues(alpha: 0.04), top),
      base,
      Color.alphaBlend(Colors.white.withValues(alpha: 0.015), base),
    ],
    stops: xiSheenStops,
  );
}

/// 玻璃描边（细线）：hero 白14% / group·row 白12%，盲人高对比加粗由调用方传 width。
Border xiGlassBorder(
        {required bool dark,
        XiGlassTier tier = XiGlassTier.group,
        double width = 0.8}) =>
    Border.all(
      color: dark
          ? (tier == XiGlassTier.hero
              ? XiGlass.borderDark
              : XiGlass.borderGroup)
          : XiBrand.glassBorderLight,
      width: width,
    );

/// 真模糊玻璃（只给固定层：底栏、输入栏、顶栏、弹层、弹窗）。
/// 固定层实玻璃：hero 填充 + blur 18 + 圆角 20（胶囊传 999）。
/// 滚动列表里的卡不许用这个（逐帧糊背景必卡），用 [XiGlassCard] 假玻璃。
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
    this.blur = XiGlass.blur,
    this.decoration,
    this.padding,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = borderRadius ?? BorderRadius.circular(XiGlass.radius);
    final disable =
        MediaQuery.of(context).disableAnimations || AppPrefs.I.reduceMotion;
    final deco = decoration ??
        BoxDecoration(
          gradient: xiGlassGradient(dark: dark, tier: XiGlassTier.hero),
          borderRadius: r,
          border: xiGlassBorder(dark: dark, tier: XiGlassTier.hero),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.35 : 0.08),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        );
    final body = Container(
      margin: margin,
      padding: padding,
      decoration: deco,
      child: child,
    );
    // 固定层统一 blur 18（旧调用传的 8/14 一并归到参考值，
    // 全应用一个口径；blur<=0 表示明确不要模糊）。
    // 独立重绘层 + 只糊固定层那一小块，滚动卡本身不挂模糊。
    final sigma = blur <= 0 ? 0.0 : XiGlass.blur;
    if (disable || sigma == 0) {
      return ClipRRect(borderRadius: r, child: body);
    }
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: body,
        ),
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
    barrierColor: XiBrand.scrim,
    builder: (ctx) {
      return builder(ctx); // 不做全屏背景模糊，真机更顺
    },
  );
}

/// 玻璃底部弹层：顶部圆角 24、真模糊磨砂、中性遮罩、顶部拖动条。
/// 默认不再用系统 9/16 屏高上限：附件菜单 6 行在大字号下正好被
/// 这个上限挤出 0.5px 黄黑条。统一放宽到屏高 92%，内容超高时
/// 由各弹层自己滚动（菜单类都已包 SingleChildScrollView）。
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    constraints: BoxConstraints(
        maxWidth: 640, maxHeight: MediaQuery.sizeOf(context).height * 0.92),
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: XiBrand.scrim,
    builder: (ctx) {
      final dark = Theme.of(ctx).brightness == Brightness.dark;
      final body = GlassBlur(
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(XiGlass.radius)),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [XiGlass.fillDarkStrongTop, XiGlass.fillDarkStrong]
                : const [Color(0xF7FFFFFF), Color(0xE8F1F7FB)],
          ),
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(XiGlass.radius)),
          border: Border.all(
              color: dark ? XiGlass.borderDark : XiBrand.glassBorderLight),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.5 : 0.12),
                blurRadius: 24,
                offset: const Offset(0, -8)),
          ],
        ),
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 4.5,
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: dark ? const Color(0x4DFFFFFF) : const Color(0xFFB9D5DC),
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

/// 精致子页弹窗（全应用统一）：中性黑玻璃、顶部高光、胶囊按钮行。
/// 替代原生 AlertDialog 的平淡布局；title/content/actions 接口兼容。
class XiDialog extends StatelessWidget {
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final IconData? icon;

  /// 删除/退出等危险确认：图标块转红渐变，和普通弹窗一眼分开。
  final bool danger;
  const XiDialog(
      {super.key,
      this.title,
      this.content,
      this.actions,
      this.icon,
      this.danger = false});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final acts = actions ?? const <Widget>[];
    final ff = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      child: GlassBlur(
        borderRadius: BorderRadius.circular(XiGlass.radius),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [XiGlass.fillDarkStrongTop, XiGlass.fillDarkStrong]
                : const [Color(0xF7FFFFFF), Color(0xE8F1F7FB)],
          ),
          borderRadius: BorderRadius.circular(XiGlass.radius),
          border: Border.all(
              color: dark ? XiGlass.borderDark : XiBrand.glassBorderLight),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.5 : 0.12),
                blurRadius: 24,
                offset: const Offset(0, 10)),
          ],
        ),
        child: Stack(
          children: [
            // 顶部细高光线
            Positioned(
              top: 0,
              left: 28,
              right: 28,
              child: Container(
                height: 1.2,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    Colors.transparent,
                    (dark ? XiGlass.highlightDark : Colors.white),
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null)
                    Row(children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          gradient: danger
                              ? const LinearGradient(
                                  colors: [XiGlass.stopSoft, XiGlass.stop])
                              : null,
                          color: danger ? null : xi.soft,
                          border: danger
                              ? null
                              : Border.all(color: xi.line, width: 0.7),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon ?? Icons.auto_awesome_outlined,
                            size: 18,
                            color: danger ? Colors.white : xi.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DefaultTextStyle(
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                              fontFamily: ff,
                              color: xi.text),
                          child: title!,
                        ),
                      ),
                    ]),
                  if (content != null) ...[
                    const SizedBox(height: 16),
                    Flexible(
                      child: SingleChildScrollView(
                        child: DefaultTextStyle(
                          style: TextStyle(
                              fontSize: 14,
                              height: 1.55,
                              fontFamily: ff,
                              color: xi.text),
                          child: content!,
                        ),
                      ),
                    ),
                  ],
                  if (acts.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Theme(
                      data: Theme.of(context).copyWith(
                        textButtonTheme: TextButtonThemeData(
                          style: TextButton.styleFrom(
                            foregroundColor: xi.muted,
                            backgroundColor: dark
                                ? XiBrand.glassFill
                                : const Color(0xFFEAF1F7),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11),
                            textStyle: TextStyle(
                                fontSize: 14,
                                fontFamily: ff,
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                        filledButtonTheme: FilledButtonThemeData(
                          style: FilledButton.styleFrom(
                            backgroundColor: XiBrand.primaryGradB,
                            foregroundColor: XiBrand.onPrimary,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 11),
                            textStyle: TextStyle(
                                fontSize: 14,
                                fontFamily: ff,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          for (var i = 0; i < acts.length; i++) ...[
                            if (i > 0) const SizedBox(width: 10),
                            Expanded(child: acts[i]),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 菜单行（PopupMenu / 下拉共用）：图标小方块 + 13 号字，危险项转红。
/// 以前各菜单只有纯文字、字号还大，和弹窗的图标标题对不上。
class XiMenuRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool danger;
  const XiMenuRow(
      {super.key,
      required this.icon,
      required this.label,
      this.danger = false});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final fg = danger ? xi.danger : xi.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: danger ? xi.danger.withValues(alpha: 0.14) : xi.soft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: xi.line, width: 0.7),
          ),
          child: Icon(icon, size: 16, color: danger ? xi.danger : xi.primary),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: XiType.bodySmall,
                  fontWeight: FontWeight.w600,
                  color: fg)),
        ),
      ],
    );
  }
}

/// 带图标的弹出菜单项：行高 46、左右 12，和 XiMenuRow 一套。
PopupMenuItem<T> xiPopupMenuItem<T>({
  required T value,
  required IconData icon,
  required String label,
  bool danger = false,
  bool enabled = true,
}) {
  return PopupMenuItem<T>(
    value: value,
    enabled: enabled,
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: XiMenuRow(icon: icon, label: label, danger: danger),
  );
}

/// 紧凑开关：原生 Switch 52×32 在列表行里偏大，统一缩到
/// XiControl 一档（47×29），颜色/拇指图标走主题 switchTheme。
/// 全应用只许用这个，不许页面里直接放原生 Switch。
class XiSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;
  const XiSwitch(
      {super.key, required this.value, required this.onChanged, this.label});

  @override
  Widget build(BuildContext context) {
    return Semantics(
        toggled: value,
        enabled: onChanged != null,
        label: label ?? '开关',
        child: SizedBox(
          width: XiControl.switchWidth,
          height: XiControl.switchHeight,
          child: Transform.scale(
            scale: XiControl.switchScale,
            child: Switch(
              value: value,
              // 点下立刻有触感反馈：保存/同步在后台慢慢走，
              // 手上先知道这一下点到了，不像没反应。
              onChanged: onChanged == null
                  ? null
                  : (v) {
                      HapticFeedback.selectionClick();
                      onChanged!(v);
                    },
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ));
  }
}

/// 分级玻璃卡：group/row 无模糊（滚动安全），hero 实玻璃——
/// 只有固定层（不随列表滚动）才许传 blur:true 挂真 BackdropFilter。
class XiGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? radius;
  final XiGlassTier tier;
  final bool blur;
  final VoidCallback? onTap;
  const XiGlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius,
    this.tier = XiGlassTier.group,
    this.blur = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final blind = AppPrefs.I.blindMode;
    final rad = radius ??
        switch (tier) {
          XiGlassTier.hero => XiRadius.hero,
          XiGlassTier.capsule => XiRadius.capsule,
          _ => XiRadius.group,
        };
    final r = BorderRadius.circular(rad);
    Widget body = Container(
      margin: margin,
      decoration: BoxDecoration(
        gradient: xiGlassGradient(dark: dark, tier: tier),
        borderRadius: r,
        border: xiGlassBorder(dark: dark, tier: tier, width: blind ? 1.4 : 0.8),
        boxShadow: tier == XiGlassTier.row
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.30 : 0.07),
                  blurRadius: tier == XiGlassTier.hero ? 24 : 12,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(
          children: [
            Positioned(
              top: 0,
              left: rad,
              right: rad,
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [
                    Colors.transparent,
                    dark ? XiGlass.highlightDark : Colors.white,
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
            Padding(padding: padding ?? EdgeInsets.zero, child: child),
          ],
        ),
      ),
    );
    if (blur &&
        tier == XiGlassTier.hero &&
        !MediaQuery.of(context).disableAnimations &&
        !AppPrefs.I.reduceMotion) {
      body = RepaintBoundary(
          child: ClipRRect(
              borderRadius: r,
              child: BackdropFilter(
                  filter: ImageFilter.blur(
                      sigmaX: XiGlass.blur, sigmaY: XiGlass.blur),
                  child: body)));
    }
    if (onTap == null) return body;
    return Semantics(
      button: true,
      child: GestureDetector(onTap: onTap, child: body),
    );
  }
}

/// 红停止按钮：生成中/录音中等「停」动作统一红色玻璃圆钮，
/// 全应用只此一处定义红色停止，别再各页自调红。
class XiStopButton extends StatelessWidget {
  final VoidCallback? onTap;
  final double size;
  final String label;
  const XiStopButton({
    super.key,
    required this.onTap,
    this.size = 36,
    this.label = '停止',
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: GestureDetector(
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [XiGlass.stopSoft, XiGlass.stop],
              ),
              shape: BoxShape.circle,
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25), width: 1),
              boxShadow: [
                BoxShadow(
                  color: XiGlass.stop.withValues(alpha: 0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Icon(Icons.stop_rounded,
                size: size * 0.52, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
