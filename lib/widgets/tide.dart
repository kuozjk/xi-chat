import '../widgets/tr_text.dart';
import '../theme/tokens.dart';

/// 潮汐卡片：圆角 24、rgba(18,18,22,.55) 假玻璃、细描边、轻阴影。
class TideCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color;
  final bool outline;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  const TideCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin,
    this.radius = XiRadius.card,
    this.color,
    this.outline = true,
    this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final body = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        gradient: color == null
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                // 滚动卡假玻璃：rgba(18,18,22,.55) 同色填充，不挂真模糊
                colors: dark
                    ? const [XiGlass.fillDarkTop, XiGlass.fillDark]
                    : const [XiBrand.glassFillLight, Color(0xC4FFFFFF)],
              )
            : null,
        borderRadius: BorderRadius.circular(radius),
        border: outline
            ? Border.all(
                color: dark ? XiBrand.glassBorder : XiBrand.glassBorderLight,
                width: 1)
            : null,
        // 阴影模糊是列表滚动最贵的绘制之一（每张卡一次大半径
        // MaskFilter）：blur 16→8、偏移 4→3，深色底上观感几乎不变，
        // 滚动时每帧要糊的面积约减半。
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.28 : 0.07),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: onTap == null && onLongPress == null
          ? body
          : Semantics(
              button: true,
              child: GestureDetector(
                  onTap: onTap, onLongPress: onLongPress, child: body)),
    );
  }
}

/// 圆底图标。
class TideIconCircle extends StatelessWidget {
  // 装饰图标：读屏/朗读跳过，意思由旁边标题说清
  final Widget child;
  final double size;
  final Color? background;
  final Color? foreground;

  const TideIconCircle({
    super.key,
    required this.child,
    this.size = XiControl.iconCircle,
    this.background,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return ExcludeSemantics(
        child: Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background ?? xi.soft,
        shape: BoxShape.circle,
      ),
      child: IconTheme(
        data: IconThemeData(color: foreground ?? xi.primary, size: size * 0.5),
        child: DefaultTextStyle(
          style: TextStyle(
            color: foreground ?? xi.primary,
            fontSize: size * 0.42,
            fontWeight: FontWeight.w600,
          ),
          child: child,
        ),
      ),
    ));
  }
}

/// 胶囊按钮：primary 渐变 / secondary 描边。
class TidePillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool small;
  final bool danger;

  const TidePillButton({
    super.key,
    required this.label,
    this.onTap,
    this.primary = true,
    this.small = false,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final h = small ? 32.0 : 44.0;
    final fg = danger ? xi.danger : (primary ? xi.onMine : xi.text);
    final shape = StadiumBorder(
      side: primary ? BorderSide.none : BorderSide(color: xi.line),
    );
    final child = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
          fontSize: small ? 12 : 14, fontWeight: FontWeight.w600, color: fg),
    );
    if (primary) {
      return Semantics(
          button: true,
          enabled: onTap != null,
          label: label,
          child: Opacity(
              opacity: onTap == null ? 0.45 : 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: h),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    shape: shape,
                    gradient: LinearGradient(colors: [xi.primary, xi.accent]),
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      customBorder: shape,
                      onTap: onTap,
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: small ? 14 : 20),
                        // heightFactor 必须给：裸 Center 在有界高里
                        // （bottomNavigationBar / Expanded）会把按钮
                        // 撑满整高，变成巨大竖椭圆。宽度仍撑满，
                        // 列表里整行宽的主按钮不受影响；高度只认
                        // 文字 + 上面的 minHeight 定高。
                        child: Center(heightFactor: 1, child: child),
                      ),
                    ),
                  ),
                ),
              )));
    }
    return Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        child: Opacity(
            opacity: onTap == null ? 0.45 : 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: h),
              child: OutlinedButton(
                onPressed: onTap,
                style: OutlinedButton.styleFrom(
                  foregroundColor: fg,
                  side: BorderSide(color: xi.line),
                  shape: const StadiumBorder(),
                  padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20),
                  minimumSize: Size(0, h),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: child,
              ),
            )));
  }
}

/// 分组小标题。
class TideSectionTitle extends StatelessWidget {
  final String text;
  final EdgeInsetsGeometry padding;

  const TideSectionTitle(this.text,
      {super.key, this.padding = const EdgeInsets.fromLTRB(26, 14, 26, 6)});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Padding(
      padding: padding,
      child: Semantics(
          header: true,
          child: Text(text,
              style: TextStyle(
                  fontSize: 12, color: xi.muted, fontWeight: FontWeight.w500))),
    );
  }
}

/// 列表项：圆底图标 + 标题 + 副标题 + 右侧值/箭头。
class TideListTile extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;

  const TideListTile({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.onTap,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return MergeSemantics(
        child: Semantics(
            button: onTap != null,
            label: [title, subtitle, trailingText]
                .where((e) => e != null && e.isNotEmpty)
                .join('，'),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(XiRadius.small),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                          children: [
                            leading,
                            const SizedBox(width: XiSpace.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(title,
                                      style: TextStyle(
                                          fontSize: XiType.body,
                                          fontWeight: FontWeight.w500,
                                          color: xi.text)),
                                  if (subtitle != null && subtitle!.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(subtitle!,
                                          style: TextStyle(
                                              fontSize: XiType.caption,
                                              color: xi.muted)),
                                    ),
                                ],
                              ),
                            ),
                            if (trailingText != null)
                              Flexible(
                                  child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(trailingText!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: XiType.label,
                                        color: xi.muted)),
                              )),
                            if (trailing != null)
                              // 右侧胶囊/值最多占四成，标题副标题不被挤成窄条
                              ConstrainedBox(
                                  constraints: BoxConstraints(
                                      maxWidth: constraints.maxWidth * 0.4),
                                  child: trailing!),
                            if (onTap != null && showChevron)
                              Icon(Icons.chevron_right,
                                  size: XiIconSize.md, color: xi.muted),
                          ],
                        )),
              ),
            )));
  }
}

/// 胶囊标签（当前角色 / 模板名 / 状态）。small 给弹窗里的附属信息用，
/// 比标准档小一号，不抢标题和内容。
class TideCapsuleTag extends StatelessWidget {
  final String label;
  final bool filled;
  final bool small;
  final IconData? icon;
  const TideCapsuleTag(this.label,
      {super.key, this.filled = false, this.small = false, this.icon});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: small ? XiSpace.sm : 10, vertical: small ? 2 : 4),
      decoration: BoxDecoration(
        gradient:
            filled ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
        color: filled ? null : xi.soft,
        borderRadius: BorderRadius.circular(999),
        border: filled ? null : Border.all(color: xi.line, width: 0.7),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon,
              size: small ? XiType.tiny : 11,
              color: filled ? xi.onMine : xi.primary),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(label,
              // 窄处/小字号下宁可折两行，也不把标签挤成省略号
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: small ? XiType.tiny : 11,
                  fontWeight: FontWeight.w600,
                  color: filled ? xi.onMine : xi.primary)),
        ),
      ]),
    );
  }
}
