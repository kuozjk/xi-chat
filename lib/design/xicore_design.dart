import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';

/// XiCore 共用组件库（成品图标准，页面批统一套这里）：
/// 极光夜色背景 / 玻璃分级（hero 实玻璃 20、group 轻玻璃 14、
/// row 半透明无模糊、capsule 胶囊）/ 细线单色图标 / 主按钮深青
/// 蓝绿渐变 / 选中蓝绿染色玻璃 / 底栏胶囊 / 列表行 / 状态胶囊 /
/// 搜索框 / 分段选择 / 聊天输入栏。
/// 流畅铁律：真 BackdropFilter 只给固定层（底栏、顶栏、主角大卡、
/// 输入栏）；滚动列表行一律无模糊。动画只动位移/透明度。
class XiC {
  static const ink = XiBrand.mist;
  static const ink2 = XiBrand.mist3;
  static const ink3 = XiBrand.faint;
  static const blue = XiBrand.cyan;
  static const sky = XiBrand.sky;
  static const navy = XiBrand.deepSea2;
  static const mint = XiBrand.mint;
  static const amber = XiBrand.warning;
  static const stop = XiGlass.stop;
  static const card = XiGlass.fillGroup;
  static const cardSolid = XiGlass.fillDarkStrong;
  static const line = XiGlass.borderGroup;
  static const inkLight = Color(0xFF0B1B2E);
  static const ink2Light = Color(0xFF52657A);
}

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

/// 简单/盲人模式 token 快捷入口（读 AppPrefs 开关）。
extension XiModeContext on BuildContext {
  XiModeTokens get xiMode =>
      XiModeTokens(simple: AppPrefs.I.simpleMode, blind: AppPrefs.I.blindMode);
}

/// 极光夜色背景（预渲染静态层）：页面套在最外层即可；
/// 已有 GlassRoot 的页面不用再套（同一张背景）。
class XiAuroraBackground extends StatelessWidget {
  final Widget child;
  const XiAuroraBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) => GlassRoot(child: child);
}

class XiBackground extends StatelessWidget {
  final Widget child;
  const XiBackground({super.key, required this.child});
  @override
  Widget build(BuildContext context) => GlassRoot(child: child);
}

/// 玻璃装饰（无真模糊版）：tier 选分级，radius 缺省按 tier。
BoxDecoration xiGlass(
        {double? radius,
        XiGlassTier tier = XiGlassTier.group,
        Color? color,
        bool shadow = true,
        bool dark = true}) =>
    BoxDecoration(
      gradient: color == null ? xiGlassGradient(dark: dark, tier: tier) : null,
      color: color,
      borderRadius: BorderRadius.circular(radius ??
          switch (tier) {
            XiGlassTier.hero => XiRadius.hero,
            XiGlassTier.capsule => XiRadius.capsule,
            _ => XiRadius.group,
          }),
      border: xiGlassBorder(dark: dark, tier: tier),
      boxShadow: shadow && tier != XiGlassTier.row
          ? [
              BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? .30 : .06),
                  blurRadius: tier == XiGlassTier.hero ? 24 : 12,
                  offset: const Offset(0, 6))
            ]
          : null,
    );

/// 主角大卡：实玻璃圆角 20。固定层可传 blur:true 挂真模糊，
/// 随列表滚动的大卡保持 blur:false（默认）防卡。
class XiHeroCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool blur;
  final VoidCallback? onTap;
  const XiHeroCard(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(18),
      this.blur = false,
      this.onTap});
  @override
  Widget build(BuildContext context) => XiGlassCard(
      tier: XiGlassTier.hero,
      blur: blur,
      padding: padding,
      onTap: onTap,
      child: child);
}

/// 普通分组：轻玻璃圆角 14，无模糊。
class XiGroupCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  const XiGroupCard(
      {super.key,
      required this.child,
      this.padding = EdgeInsets.zero,
      this.onTap});
  @override
  Widget build(BuildContext context) => XiGlassCard(
      tier: XiGlassTier.group, padding: padding, onTap: onTap, child: child);
}

class XiCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  const XiCard(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(18),
      this.radius = XiRadius.hero});
  @override
  Widget build(BuildContext context) => XiGlassCard(
      tier: XiGlassTier.hero, radius: radius, padding: padding, child: child);
}

/// 固定层真玻璃（底栏/顶栏/输入栏）：blur 18，独立重绘层。
class XiFloatingGlass extends StatelessWidget {
  final Widget child;
  final double radius;
  const XiFloatingGlass({super.key, required this.child, this.radius = 999});
  @override
  Widget build(BuildContext context) =>
      GlassBlur(borderRadius: BorderRadius.circular(radius), child: child);
}

class XiAvatar extends StatelessWidget {
  final String text;
  final double size;
  final bool online;
  final List<Color> colors;
  final ImageProvider? image;
  const XiAvatar(this.text,
      {super.key,
      this.size = 52,
      this.online = false,
      this.colors = const [Color(0xFF1B2436), Color(0xFF0E4A56)],
      this.image});
  @override
  Widget build(BuildContext context) =>
      Stack(clipBehavior: Clip.none, children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: image == null
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors)
                : null,
            image: image == null
                ? null
                : DecorationImage(image: image!, fit: BoxFit.cover),
            border: Border.all(color: XiGlass.borderDark, width: 0.8),
          ),
          alignment: Alignment.center,
          child: image == null
              ? Text(text,
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: size * .38,
                      fontWeight: FontWeight.w600))
              : null,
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
                    border: Border.all(color: XiBrand.deepSea, width: 2.5)),
              )),
      ]);
}

/// 状态胶囊：圆点 + 文字（已连接/运行中/未开启…），可点。
enum XiTone { ok, info, warn, danger, neutral }

class XiStatusPill extends StatelessWidget {
  final String label;
  final XiTone tone;
  final IconData? icon;
  final VoidCallback? onTap;
  final String? actionLabel;
  const XiStatusPill(this.label,
      {super.key,
      this.tone = XiTone.neutral,
      this.icon,
      this.onTap,
      this.actionLabel});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    final dot = switch (tone) {
      XiTone.ok => XiBrand.mint,
      XiTone.info => XiBrand.teal,
      XiTone.warn => XiBrand.warning,
      XiTone.danger => XiGlass.stop,
      XiTone.neutral => xi.muted,
    };
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        gradient: xiGlassGradient(dark: dark, tier: XiGlassTier.capsule),
        borderRadius: BorderRadius.circular(999),
        border: xiGlassBorder(dark: dark, tier: XiGlassTier.capsule),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: dot),
          const SizedBox(width: 6),
        ] else ...[
          Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 7),
        ],
        Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: xi.muted))),
        if (actionLabel != null) ...[
          const SizedBox(width: 12),
          Text(actionLabel!,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: dark ? XiBrand.teal : xi.primary)),
        ],
      ]),
    );
    if (onTap == null) return body;
    return Semantics(
        button: true,
        label: label,
        child: GestureDetector(onTap: onTap, child: body));
  }
}

/// 旧名兼容：选中=蓝绿染色玻璃（不用纯白实心）。
class XiPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool active;
  final Color? color;
  final VoidCallback? onTap;
  const XiPill(this.label,
      {super.key, this.icon, this.active = false, this.color, this.onTap});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    final fg = active
        ? (dark ? XiGlass.selectedText : const Color(0xFF0B6B5E))
        : xi.muted;
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: active
            ? (dark ? XiGlass.selectedFill : const Color(0xFFD7F0EA))
            : (color ?? xi.soft),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: active ? XiGlass.selectedBorder : xi.line, width: 0.8),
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
    if (onTap == null) return body;
    return Semantics(
        button: true,
        selected: active,
        label: label,
        child: GestureDetector(onTap: onTap, child: body));
  }
}

/// 主按钮：深青蓝绿渐变（#12A594→#0E7C86）+ 近白字，胶囊。
class XiPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;
  final bool compact;
  const XiPrimaryButton(
      {super.key,
      required this.label,
      required this.onTap,
      this.icon,
      this.expand = false,
      this.compact = false});
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: context.xiMode.buttonHeight,
              minWidth: expand ? double.infinity : 0),
          child: DecoratedBox(
            decoration: const ShapeDecoration(
              shape: StadiumBorder(),
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap == null
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onTap!();
                      },
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 22),
                  child: Center(
                    heightFactor: 1,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (icon != null) ...[
                        Icon(icon, size: 18, color: XiBrand.onPrimary),
                        const SizedBox(width: 7),
                      ],
                      Flexible(
                          child: Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: compact ? 13 : 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: XiBrand.onPrimary))),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 次按钮：玻璃胶囊单色字。危险版 XiDangerButton 红染色玻璃。
class XiSecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;
  final bool compact;
  const XiSecondaryButton(
      {super.key,
      required this.label,
      required this.onTap,
      this.icon,
      this.expand = false,
      this.compact = false});
  @override
  Widget build(BuildContext context) => _glassButton(context,
      label: label,
      onTap: onTap,
      icon: icon,
      expand: expand,
      danger: false,
      compact: compact);
}

class XiDangerButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;
  const XiDangerButton(
      {super.key,
      required this.label,
      required this.onTap,
      this.icon,
      this.expand = false});
  @override
  Widget build(BuildContext context) => _glassButton(context,
      label: label, onTap: onTap, icon: icon, expand: expand, danger: true);
}

Widget _glassButton(BuildContext context,
    {required String label,
    required VoidCallback? onTap,
    IconData? icon,
    required bool expand,
    required bool danger,
    bool compact = false}) {
  final xi = context.xi;
  final fg = danger ? xi.danger : xi.text;
  return Semantics(
    button: true,
    enabled: onTap != null,
    label: label,
    child: Opacity(
      opacity: onTap == null ? 0.45 : 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            minHeight: context.xiMode.buttonHeight,
            minWidth: expand ? double.infinity : 0),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: danger ? xi.danger.withValues(alpha: 0.12) : xi.soft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: danger ? xi.danger.withValues(alpha: 0.45) : xi.line,
                width: 0.8),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 20),
                child: Center(
                  heightFactor: 1,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (icon != null) ...[
                      Icon(icon, size: 18, color: fg),
                      const SizedBox(width: 7),
                    ],
                    Flexible(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: compact ? 13 : 14.5,
                                fontWeight: FontWeight.w600,
                                color: fg))),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 列表行：细线单色图标 + 标题 + 小字说明 + 右值 + 箭头。
/// 无模糊（滚动安全）；放进 XiGroupCard 时传 divider 分隔线。
class XiListRow extends StatelessWidget {
  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;
  final bool danger;
  final bool divider;
  const XiListRow(
      {super.key,
      this.icon,
      this.leading,
      required this.title,
      this.subtitle,
      this.value,
      this.trailing,
      this.onTap,
      this.showChevron = true,
      this.danger = false,
      this.divider = false});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = _dark(context);
    final mode = context.xiMode;
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        label: [title, subtitle, value]
            .where((e) => e != null && e.isNotEmpty)
            .join('，'),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(XiRadius.group),
          child: Container(
            constraints: BoxConstraints(minHeight: mode.rowMinHeight),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: divider
                ? BoxDecoration(
                    border: Border(
                        bottom: BorderSide(
                            color: xi.line.withValues(alpha: 0.7), width: 0.7)))
                : null,
            child: Row(children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: 12),
              ] else if (icon != null) ...[
                Icon(icon,
                    size: mode.iconSize,
                    color:
                        danger ? xi.danger : (dark ? XiBrand.mist2 : xi.text)),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: XiText.rowTitle(xi)
                              .copyWith(color: danger ? xi.danger : xi.text)),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: XiText.rowSub(xi)),
                      ],
                    ]),
              ),
              if (value != null) ...[
                const SizedBox(width: 10),
                Flexible(
                    child: Text(value!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: XiText.rowValue(xi))),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 10),
                trailing!,
              ],
              if (onTap != null && showChevron) ...[
                const SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 18, color: dark ? XiBrand.faint : xi.muted),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// 分组小标题（成品图：灰字 12.5）。
class XiSectionTitle extends StatelessWidget {
  final String text;
  final EdgeInsetsGeometry padding;
  const XiSectionTitle(this.text,
      {super.key, this.padding = const EdgeInsets.fromLTRB(4, 18, 4, 8)});
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Semantics(
            header: true, child: Text(text, style: XiText.section(context.xi))),
      );
}

/// 大标题行：30 号粗体 + 右侧动作。
class XiPageTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const XiPageTitle(
      {super.key, required this.title, this.subtitle, this.actions = const []});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: XiText.pageTitle(xi)),
        if (subtitle != null) ...[
          const SizedBox(height: 3),
          Text(subtitle!, style: XiText.rowSub(xi)),
        ],
      ])),
      ...actions,
    ]);
  }
}

class XiHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const XiHeader(
      {super.key, required this.title, this.subtitle, this.actions = const []});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        child: XiPageTitle(title: title, subtitle: subtitle, actions: actions),
      );
}

/// 圆形玻璃图标钮（顶栏搜索/电话/更多、设置齿轮…）单色细线。
class XiIconButton extends StatelessWidget {
  final IconData icon;
  final bool dark; // 旧参数：true=青绿染色玻璃选中态
  final VoidCallback? onTap;
  final String? label;
  final double size;
  const XiIconButton(this.icon,
      {super.key, this.dark = false, this.onTap, this.label, this.size = 42});
  @override
  Widget build(BuildContext context) {
    final isDark = _dark(context);
    final xi = context.xi;
    final s = context.xiMode.big && size < 48 ? 48.0 : size;
    return Semantics(
      button: onTap != null,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: s,
          height: s,
          margin: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(
            gradient: dark
                ? null
                : xiGlassGradient(dark: isDark, tier: XiGlassTier.capsule),
            color: dark ? XiGlass.selectedFill : null,
            shape: BoxShape.circle,
            border: Border.all(
                color: dark ? XiGlass.selectedBorder : xi.line, width: 0.8),
          ),
          child: Icon(icon,
              size: 20,
              color: dark
                  ? XiGlass.selectedText
                  : (isDark ? XiBrand.mist2 : xi.text)),
        ),
      ),
    );
  }
}

/// 搜索框：胶囊玻璃 + 放大镜 + 提示字，可带清除钮。
class XiSearchField extends StatelessWidget {
  final TextEditingController? controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final bool autofocus;
  const XiSearchField(
      {super.key,
      this.controller,
      this.hint = '搜索…',
      this.onChanged,
      this.onSubmitted,
      this.onClear,
      this.autofocus = false});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    return Container(
      constraints: BoxConstraints(minHeight: context.xiMode.big ? 56 : 48),
      decoration: BoxDecoration(
        gradient: xiGlassGradient(dark: dark, tier: XiGlassTier.capsule),
        borderRadius: BorderRadius.circular(999),
        border: xiGlassBorder(dark: dark, tier: XiGlassTier.capsule),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        Icon(Icons.search, size: 20, color: xi.muted),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            textInputAction: TextInputAction.search,
            cursorColor: XiBrand.primaryGradA,
            style: TextStyle(fontSize: 14.5, color: xi.text),
            decoration: InputDecoration(
              isCollapsed: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: hint,
              hintStyle: TextStyle(fontSize: 14.5, color: xi.muted),
            ),
          ),
        ),
        if (onClear != null)
          Semantics(
            button: true,
            label: '清除搜索',
            child: GestureDetector(
              onTap: onClear,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.close, size: 18, color: xi.muted),
              ),
            ),
          ),
      ]),
    );
  }
}

/// 分段选择：玻璃胶囊轨道，选中蓝绿染色玻璃（不用纯白）。
class XiSegmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  const XiSegmented(
      {super.key,
      required this.options,
      required this.value,
      required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        gradient: xiGlassGradient(dark: dark, tier: XiGlassTier.capsule),
        borderRadius: BorderRadius.circular(999),
        border: xiGlassBorder(dark: dark, tier: XiGlassTier.capsule),
      ),
      child: Row(children: [
        for (final (v, label) in options)
          Expanded(
            child: Semantics(
              button: true,
              selected: v == value,
              label: label,
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onChanged(v);
                },
                child: AnimatedContainer(
                  duration:
                      AppPrefs.I.reduceMotion ? Duration.zero : XiMotion.fast,
                  curve: XiMotion.curve,
                  constraints:
                      BoxConstraints(minHeight: context.xiMode.big ? 48 : 38),
                  alignment: Alignment.center,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  decoration: BoxDecoration(
                    color: v == value
                        ? (dark
                            ? XiGlass.selectedFill
                            : const Color(0xFFD7F0EA))
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: v == value
                            ? XiGlass.selectedBorder
                            : Colors.transparent,
                        width: 0.8),
                  ),
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              v == value ? FontWeight.w700 : FontWeight.w500,
                          color: v == value
                              ? (dark
                                  ? XiGlass.selectedText
                                  : const Color(0xFF0B6B5E))
                              : xi.muted)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// 底栏胶囊：消息/动态/我的，选中内胶囊 + 未读红点。
/// 固定层真模糊；labels 由页面传（多语言），badges 为各页未读数。
class XiBottomNav extends StatelessWidget {
  final int index;
  final ValueChanged<int>? onChanged;
  final List<String> labels;
  final List<int> badges;
  const XiBottomNav(
      {super.key,
      this.index = 0,
      this.onChanged,
      this.labels = const ['消息', '动态', '我的'],
      this.badges = const [0, 0, 0]});
  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    final mode = context.xiMode;
    const icons = [
      Icons.chat_bubble_outline,
      Icons.auto_awesome_outlined,
      Icons.person_outline,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: XiFloatingGlass(
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: SizedBox(
            height: mode.navHeight - 10,
            child: Row(children: [
              for (var i = 0; i < 3; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: i == index,
                    label: labels[i],
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onChanged == null
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              onChanged!(i);
                            },
                      child: AnimatedContainer(
                        duration: AppPrefs.I.reduceMotion
                            ? Duration.zero
                            : XiMotion.fast,
                        curve: XiMotion.curve,
                        decoration: BoxDecoration(
                          color: i == index
                              ? (dark
                                  ? Colors.white.withValues(alpha: 0.10)
                                  : const Color(0xFFD7F0EA))
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                              color: i == index
                                  ? (dark
                                      ? Colors.white.withValues(alpha: 0.16)
                                      : XiGlass.selectedBorder)
                                  : Colors.transparent,
                              width: 0.8),
                        ),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Stack(clipBehavior: Clip.none, children: [
                                Icon(icons[i],
                                    size: mode.big ? 25 : 22,
                                    color: i == index
                                        ? xi.text
                                        : (dark ? XiBrand.faint : xi.muted)),
                                if (i < badges.length && badges[i] > 0)
                                  Positioned(
                                    right: -7,
                                    top: -3,
                                    child: Container(
                                      constraints: const BoxConstraints(
                                          minWidth: 16, minHeight: 16),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 4),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: XiGlass.stop,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                            color: XiBrand.deepSea, width: 1.5),
                                      ),
                                      child: Text(
                                          badges[i] > 99
                                              ? '99+'
                                              : '${badges[i]}',
                                          style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white)),
                                    ),
                                  ),
                              ]),
                              const SizedBox(height: 2),
                              Text(labels[i],
                                  style: TextStyle(
                                      fontSize: mode.big ? 12.5 : 11,
                                      fontWeight: i == index
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: i == index
                                          ? xi.text
                                          : (dark ? XiBrand.faint : xi.muted))),
                            ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 聊天输入栏（成品图）：整宽胶囊玻璃，栏内依次
/// 语音钮 / 输入框 / 表情 / 附件＋ / 青绿圆形发送键↑。
/// 发送键在栏内，不依赖键盘发送键（回车换行）。
/// 两条线：干活不挡聊天，输入栏永远是发送键；停任务只在进度卡里。
/// generating/onStop 只留作旧调用兼容，不再渲染停止叉。
class XiChatInputBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final bool canSend;
  final bool generating;
  final bool voiceMode;
  final VoidCallback? onSend;
  final VoidCallback? onStop;
  final VoidCallback? onVoiceToggle;
  final VoidCallback? onEmoji;
  final VoidCallback? onAttach;
  final ValueChanged<String>? onChanged;
  final GestureLongPressStartCallback? onVoiceHoldStart;
  final GestureLongPressEndCallback? onVoiceHoldEnd;
  final String voiceHoldLabel;
  const XiChatInputBar({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint = '说点什么…',
    this.canSend = false,
    this.generating = false,
    this.voiceMode = false,
    this.onSend,
    this.onStop,
    this.onVoiceToggle,
    this.onEmoji,
    this.onAttach,
    this.onChanged,
    this.onVoiceHoldStart,
    this.onVoiceHoldEnd,
    this.voiceHoldLabel = '按住说话',
  });

  Widget _iconBtn(
      BuildContext context, IconData icon, String label, VoidCallback? onTap) {
    final xi = context.xi;
    final s = context.xiMode.big ? 48.0 : 40.0;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap();
              },
        child: SizedBox(
          width: s,
          height: s,
          child: Icon(icon,
              size: context.xiMode.big ? 26 : 23,
              color:
                  onTap == null ? xi.muted.withValues(alpha: 0.45) : xi.muted),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final xi = context.xi;
    final mode = context.xiMode;
    final sendSize = mode.big ? 52.0 : 46.0;
    // 输入栏是固定层：真模糊胶囊玻璃，极光从底下透出来
    return GlassBlur(
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 5, 5, 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _iconBtn(
              context,
              voiceMode ? Icons.keyboard_outlined : Icons.mic_none_outlined,
              voiceMode ? '切换到打字' : '切换到语音',
              onVoiceToggle),
          Expanded(
            child: voiceMode
                ? Semantics(
                    button: true,
                    label: voiceHoldLabel,
                    child: GestureDetector(
                      onLongPressStart: onVoiceHoldStart,
                      onLongPressEnd: onVoiceHoldEnd,
                      child: Container(
                        constraints:
                            BoxConstraints(minHeight: mode.big ? 52 : 44),
                        alignment: Alignment.center,
                        child: Text(voiceHoldLabel,
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: xi.text)),
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: onChanged,
                      minLines: 1,
                      maxLines: 5,
                      // 回车换行，发送走栏内↑键，不依赖键盘发送键
                      textInputAction: TextInputAction.newline,
                      keyboardType: TextInputType.multiline,
                      cursorColor: XiBrand.teal,
                      style: TextStyle(
                          fontSize: mode.big ? 17 : 15.5,
                          height: 1.35,
                          color: xi.text),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: hint,
                        hintStyle: TextStyle(
                            fontSize: mode.big ? 17 : 15.5, color: xi.muted),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 9),
                      ),
                    ),
                  ),
          ),
          _iconBtn(context, Icons.emoji_emotions_outlined, '表情', onEmoji),
          _iconBtn(context, Icons.add, '附件', onAttach),
          const SizedBox(width: 2),
          Semantics(
            button: true,
            enabled: canSend && onSend != null,
            label: '发送',
            child: GestureDetector(
              onTap: canSend && onSend != null
                  ? () {
                      HapticFeedback.selectionClick();
                      onSend!();
                    }
                  : null,
              child: AnimatedOpacity(
                duration:
                    AppPrefs.I.reduceMotion ? Duration.zero : XiMotion.fast,
                opacity: canSend ? 1 : 0.38,
                child: Container(
                  width: sendSize,
                  height: sendSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.22),
                        width: 0.8),
                    boxShadow: [
                      BoxShadow(
                          color: XiBrand.primaryGradB
                              .withValues(alpha: dark ? 0.45 : 0.30),
                          blurRadius: 14,
                          offset: const Offset(0, 4)),
                    ],
                  ),
                  child: Icon(Icons.arrow_upward,
                      size: mode.big ? 26 : 23, color: XiBrand.onPrimary),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// 聊天输入区外壳：键盘弹起时输入栏贴键盘上沿、极光背景延伸、
/// 无白边无跳动。用法（二选一，别叠加）：
/// 1) Scaffold(resizeToAvoidBottomInset: false,
///      bottomNavigationBar: XiChatComposer(...)) —— 推荐；
/// 2) body 里 Align(bottomCenter) 放本组件，同样关 resize。
/// 原理：底边距 = max(键盘高, 安全区) + 间隙，viewInsets 由系统
/// 逐帧动画，本组件只跟随不自加动画，所以不跳、不闪白边；
/// 栏上方一条透明→极光底色的渐隐带，消息滚到栏后自然淡出。
class XiChatComposer extends StatelessWidget {
  final Widget bar; // 一般是 XiChatInputBar
  final Widget? above; // 引用条/附件预览/进度，贴在输入栏上方
  final bool followKeyboard;
  const XiChatComposer(
      {super.key, required this.bar, this.above, this.followKeyboard = true});
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = followKeyboard ? mq.viewInsets.bottom : 0.0;
    final safe = mq.padding.bottom;
    final base = keyboard > safe ? keyboard : safe;
    final gap = keyboard > 0 ? 8.0 : 10.0;
    final dark = _dark(context);
    final fadeBase = dark ? XiBrand.deepSea : const Color(0xFFEEF4F6);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      IgnorePointer(
        child: Container(
          height: 22,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                fadeBase.withValues(alpha: 0),
                fadeBase.withValues(alpha: 0.55),
              ],
            ),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, base + gap),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (above != null) ...[above!, const SizedBox(height: 8)],
          bar,
        ]),
      ),
    ]);
  }
}

/// 菜单动作（顶栏更多/长按消息/长按聊天列表/设置子菜单统一）：
/// 排版规矩——常用在前、高级功能收纳折叠、危险最后红色隔离。
/// 页面只给动作清单，顺序与隔离由组件保证，不靠各页自觉。
class XiMenuAction {
  final IconData icon;
  final String label;
  final String? subtitle;
  final String? state; // 右侧状态字（如「有开着的」），开着时青绿
  final bool stateOn;
  final bool danger; // 删除类：自动沉到最后、红色隔离区
  final bool advanced; // 高级功能：自动收进折叠区
  final bool enabled;
  final VoidCallback? onTap;
  const XiMenuAction(
      {required this.icon,
      required this.label,
      this.subtitle,
      this.state,
      this.stateOn = false,
      this.danger = false,
      this.advanced = false,
      this.enabled = true,
      this.onTap});
}

/// 菜单列表本体（可嵌子页，也可经 showXiMenuSheet 弹抽屉）。
/// 常用区按传入顺序（页面把最常用排前面）→ 高级折叠区 →
/// 分隔线 → 危险区（红字红图标、与常用区物理隔离）。
class XiMenuList extends StatefulWidget {
  final List<XiMenuAction> actions;
  final String advancedLabel;
  final bool advancedExpanded;
  const XiMenuList(
      {super.key,
      required this.actions,
      this.advancedLabel = '高级功能',
      this.advancedExpanded = false});
  @override
  State<XiMenuList> createState() => _XiMenuListState();
}

class _XiMenuListState extends State<XiMenuList> {
  late bool _advOpen = widget.advancedExpanded;

  Widget _row(XiMenuAction a) => Opacity(
        opacity: a.enabled ? 1 : 0.45,
        child: XiListRow(
          icon: a.icon,
          title: a.label,
          subtitle: a.subtitle,
          value: a.state,
          danger: a.danger,
          showChevron: false,
          onTap: a.enabled ? a.onTap : null,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final common =
        widget.actions.where((a) => !a.advanced && !a.danger).toList();
    final advanced = widget.actions.where((a) => a.advanced).toList();
    final danger = widget.actions.where((a) => a.danger).toList();
    final advOn = advanced.any((a) => a.stateOn);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < common.length; i++) ...[
        if (i > 0) Divider(height: 1, indent: 52, color: xi.line),
        _row(common[i]),
      ],
      if (advanced.isNotEmpty) ...[
        if (common.isNotEmpty) Divider(height: 1, indent: 52, color: xi.line),
        XiListRow(
          icon: Icons.tune_outlined,
          title: widget.advancedLabel,
          value: advOn ? '有开着的' : null,
          showChevron: false,
          trailing: AnimatedRotation(
            turns: _advOpen ? 0.25 : 0,
            duration: AppPrefs.I.reduceMotion ? Duration.zero : XiMotion.fast,
            child: Icon(Icons.chevron_right, size: 18, color: xi.muted),
          ),
          onTap: () => setState(() => _advOpen = !_advOpen),
        ),
        AnimatedSize(
          duration: AppPrefs.I.reduceMotion ? Duration.zero : XiMotion.fast,
          curve: XiMotion.curve,
          alignment: Alignment.topCenter,
          child: _advOpen
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final a in advanced) ...[
                    Divider(height: 1, indent: 52, color: xi.line),
                    _row(a),
                  ],
                ])
              : const SizedBox(width: double.infinity),
        ),
      ],
      if (danger.isNotEmpty) ...[
        // 危险隔离：更宽的间隔 + 整宽分隔线，不与常用项贴在一起
        const SizedBox(height: 10),
        Divider(height: 1, color: xi.danger.withValues(alpha: 0.35)),
        for (final a in danger) _row(a),
      ],
    ]);
  }
}

/// 底部抽屉菜单（玻璃）：标题可选，动作规矩同 XiMenuList。
/// 点动作先关抽屉再执行，页面不用自己 pop。
Future<void> showXiMenuSheet(BuildContext context,
    {String? title, required List<XiMenuAction> actions}) {
  return showGlassSheet<void>(
    context: context,
    builder: (ctx) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: XiText.section(ctx.xi))),
          ),
        XiMenuList(actions: [
          for (final a in actions)
            XiMenuAction(
              icon: a.icon,
              label: a.label,
              subtitle: a.subtitle,
              state: a.state,
              stateOn: a.stateOn,
              danger: a.danger,
              advanced: a.advanced,
              enabled: a.enabled,
              onTap: a.onTap == null
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      a.onTap!();
                    },
            ),
        ]),
      ]),
    ),
  );
}
