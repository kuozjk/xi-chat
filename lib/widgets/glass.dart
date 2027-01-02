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
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          ? [XiBrand.deepSea3, XiBrand.deepSea2, XiBrand.deepSea]
          : [const Color(0xFFDCEAF6), const Color(0xFFF5F8FB)],
    );
    canvas.drawRect(rect, Paint()..shader = grad.createShader(rect));

    void blob(double fx, double fy, double r, Color c) {
      // 径向渐变代替大半径 MaskFilter.blur：真机滚动/转场不卡
      final center = Offset(fx * w, fy * h);
      final rect = Rect.fromCircle(center: center, radius: r);
      final p = Paint()
        ..shader = RadialGradient(colors: [c, c.withValues(alpha: 0)])
            .createShader(rect);
      canvas.drawCircle(center, r, p);
    }

    if (dark) {
      // B 套：青蓝辉光 + 深蓝 + 薄荷，径向渐变零模糊成本
      blob(0.85, 0.05, w * 0.6, const Color(0x403EC6E0));
      blob(0.05, 0.55, w * 0.5, const Color(0x2E2E7FA8));
      blob(0.9, 0.95, w * 0.55, const Color(0x263ED6A5));
      for (var i = 0; i < 3; i++) {
        canvas.drawCircle(
            Offset(w * 1.05, -h * 0.02),
            w * (0.3 + i * 0.15),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1
              ..color = XiBrand.cyan.withValues(alpha: 0.16 - i * 0.04));
      }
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
    this.blur = 10,
    this.decoration,
    this.padding,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = borderRadius ?? BorderRadius.circular(24);
    final disable =
        MediaQuery.of(context).disableAnimations || AppPrefs.I.reduceMotion;
    final deco = decoration ??
        BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0x3AFFFFFF), Color(0x18FFFFFF)]
                : const [XiBrand.glassFillLight, Color(0xC4FFFFFF)],
          ),
          borderRadius: r,
          border: Border.all(
              color: dark ? const Color(0x3DFFFFFF) : XiBrand.glassBorderLight,
              width: 1),
          boxShadow: [
            BoxShadow(
              color: (dark ? Colors.black : XiBrand.deepSea3)
                  .withValues(alpha: dark ? 0.28 : 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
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
    // 模糊克制：上限 14 且独立重绘层，滚动内容不跟着重绘
    final sigma = blur.clamp(0.0, 3.5); // 真机滚动：模糊上限再降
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

/// 玻璃底部弹层：顶部圆角 28、磨砂、深青遮罩、顶部拖动条。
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
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        blur: 8,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xF2163550), Color(0xF20A1E33)]
                : const [Color(0xF7FFFFFF), Color(0xE8F1F7FB)],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(
              color: dark ? const Color(0x40FFFFFF) : XiBrand.glassBorderLight),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.45 : 0.12),
                blurRadius: 18,
                offset: const Offset(0, -6)),
            if (dark)
              BoxShadow(
                  color: XiBrand.cyan.withValues(alpha: 0.12),
                  blurRadius: 16,
                  offset: const Offset(0, -4)),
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

/// 精致子页弹窗（全应用统一）：深海玻璃、顶部高光、胶囊按钮行。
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
        borderRadius: BorderRadius.circular(30),
        blur: 8,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [Color(0xF2163550), Color(0xF20A1E33)]
                : const [Color(0xF7FFFFFF), Color(0xE8F1F7FB)],
          ),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
              color: dark ? const Color(0x59FFFFFF) : XiBrand.glassBorderLight),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.45 : 0.12),
                blurRadius: 18,
                offset: const Offset(0, 10)),
            if (dark)
              BoxShadow(
                  color: XiBrand.cyan.withValues(alpha: 0.14),
                  blurRadius: 16,
                  offset: const Offset(0, -3)),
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
                    (dark ? XiBrand.cyan : Colors.white)
                        .withValues(alpha: 0.75),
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
                          gradient: LinearGradient(
                              colors: danger
                                  ? const [
                                      Color(0xFFF08C84),
                                      XiBrand.dangerDeep
                                    ]
                                  : const [XiBrand.cyan, XiBrand.mint]),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(icon ?? Icons.auto_awesome_outlined,
                            size: 18,
                            color: danger ? Colors.white : XiBrand.onCyan),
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
                            backgroundColor: xi.primary,
                            foregroundColor: xi.onMine,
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
