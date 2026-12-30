import '../widgets/tr_text.dart';
import '../theme/tokens.dart';

/// 潮汐卡片：圆角 20、细描边、轻阴影。
class TideCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final Color? color;
  final bool outline;
  final VoidCallback? onTap;

  const TideCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin,
    this.radius = XiRadius.card,
    this.color,
    this.outline = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final body = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        gradient: color == null
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: dark
                    ? const [Color(0x3AFFFFFF), Color(0x18FFFFFF)]
                    : const [Color(0xE0FFFFFF), Color(0xB0FFFFFF)],
              )
            : null,
        borderRadius: BorderRadius.circular(radius),
        border: outline
            ? Border.all(
                color: dark ? const Color(0x33FFFFFF) : const Color(0xF2FFFFFF),
                width: 1)
            : null,
        boxShadow: [
          BoxShadow(
            color: (dark ? Colors.black : const Color(0xFF0F3C48))
                .withValues(alpha: dark ? 0.28 : 0.07),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: onTap == null ? body : GestureDetector(onTap: onTap, child: body),
    );
  }
}

/// 圆底图标。
class TideIconCircle extends StatelessWidget {
  final Widget child;
  final double size;
  final Color? background;
  final Color? foreground;

  const TideIconCircle({
    super.key,
    required this.child,
    this.size = 34,
    this.background,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Container(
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
    );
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
    final fg = danger
        ? xi.danger
        : (primary ? Colors.white : xi.text);
    final shape = StadiumBorder(
      side: primary ? BorderSide.none : BorderSide(color: xi.line),
    );
    final child = Text(
      label,
      style: TextStyle(fontSize: small ? 12 : 14, fontWeight: FontWeight.w600, color: fg),
    );
    if (primary) {
      return SizedBox(
        height: h,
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
                padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20),
                child: Center(child: child),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: h,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          side: BorderSide(color: xi.line),
          shape: const StadiumBorder(),
          padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20),
        ),
        child: child,
      ),
    );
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
      child: Text(text,
          style: TextStyle(fontSize: 12, color: xi.muted, fontWeight: FontWeight.w500)),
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

  const TideListTile({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500, color: xi.text)),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!,
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ),
                ],
              ),
            ),
            if (trailingText != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(trailingText!,
                    style: TextStyle(fontSize: 12, color: xi.muted)),
              ),
            if (trailing != null) trailing!,
            if (onTap != null)
              Icon(Icons.chevron_right, size: 18, color: xi.muted),
          ],
        ),
      ),
    );
  }
}

/// 胶囊标签（当前角色 / 模板名 / 状态）。
class TideCapsuleTag extends StatelessWidget {
  final String label;
  final bool filled;
  final IconData? icon;
  const TideCapsuleTag(this.label, {super.key, this.filled = false, this.icon});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        gradient: filled ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
        color: filled ? null : xi.soft,
        borderRadius: BorderRadius.circular(999),
        border: filled ? null : Border.all(color: xi.line, width: 0.7),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 11, color: filled ? Colors.white : xi.primary),
          const SizedBox(width: 4),
        ],
        Text(label,
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: filled ? Colors.white : xi.primary)),
      ]),
    );
  }
}
