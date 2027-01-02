import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';

/// 批3（角色 / 人设 / 记忆 / 模型 / 账号 / 声音）共用排版组件。
/// 按成品图：极光夜色底（GlassRoot 提供）、玻璃分级但反光压低
/// （顶部高光只留一线、不做斜面反光带）、细线单色图标、胶囊、
/// 主按钮深青蓝绿渐变、选中态同色实心、开关走主题压深档。
/// 流畅：这里全部是半透明静态绘制，没有一处 BackdropFilter；
/// 真模糊只留给固定层（底栏/输入栏），滚动列表一律不实时模糊。
/// 浅色保留：同一套组件按亮度换雾白玻璃，不写死深色。

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

/// 玻璃分级：hero 主角大卡 / group 分组 / row 列表行 / selected 选中。
enum Xi3Tier { hero, group, row, selected }

BoxDecoration _glass(BuildContext context, Xi3Tier tier, double radius) {
  final dark = _dark(context);
  final List<Color> colors;
  final Color border;
  switch (tier) {
    case Xi3Tier.hero:
      colors = dark
          ? const [Color(0xB3141B28), Color(0x9E0A0E18)]
          : const [Color(0xE6FFFFFF), Color(0xC7F2F7FA)];
      border = dark ? const Color(0x24FFFFFF) : const Color(0xF2FFFFFF);
    case Xi3Tier.group:
      colors = dark
          ? const [Color(0x80121828), Color(0x660A0E18)]
          : const [Color(0xD9FFFFFF), Color(0xB3F2F7FA)];
      border = dark ? const Color(0x1FFFFFFF) : const Color(0xE6FFFFFF);
    case Xi3Tier.row:
      colors = dark
          ? const [Color(0x61080A12), Color(0x4D080A12)]
          : const [Color(0xBFFFFFFF), Color(0x99F2F7FA)];
      border = dark ? const Color(0x17FFFFFF) : const Color(0xD9FFFFFF);
    case Xi3Tier.selected:
      colors = dark
          ? const [Color(0x3312A594), Color(0x1F0E7C86)]
          : const [Color(0xFFD7F0EA), Color(0xFFC9EAE6)];
      border = XiGlass.selectedBorder;
  }
  return BoxDecoration(
    gradient: LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: border, width: AppPrefs.I.blindMode ? 1.4 : 0.8),
    boxShadow: tier == Xi3Tier.row
        ? null
        : [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.26 : 0.06),
              blurRadius: tier == Xi3Tier.hero ? 16 : 10,
              offset: const Offset(0, 5),
            ),
          ],
  );
}

/// 分级玻璃卡。圆角按成品图放大（hero 24 / group 22 / row 20），
/// 顶部只留一线低反光高光。
class Xi3Card extends StatelessWidget {
  final Widget child;
  final Xi3Tier tier;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double? radius;
  final VoidCallback? onTap;
  final String? semanticLabel;
  const Xi3Card({
    super.key,
    required this.child,
    this.tier = Xi3Tier.group,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.radius,
    this.onTap,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final rad = radius ??
        switch (tier) {
          Xi3Tier.hero => 24.0,
          Xi3Tier.row => 20.0,
          _ => 22.0,
        };
    final r = BorderRadius.circular(rad);
    Widget body = Container(
      margin: margin,
      decoration: _glass(context, tier, rad),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(children: [
          Positioned(
            top: 0,
            left: rad,
            right: rad,
            child: Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [
                  Colors.transparent,
                  dark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.65),
                  Colors.transparent,
                ]),
              ),
            ),
          ),
          Padding(padding: padding, child: child),
        ]),
      ),
    );
    if (onTap != null) {
      body = Semantics(
        button: true,
        label: semanticLabel,
        child: GestureDetector(onTap: onTap, child: body),
      );
    }
    return body;
  }
}

/// XiCore 标志：细线圆环 + 交叉波纹 X（成品图右上角）。
class Xi3LogoMark extends StatelessWidget {
  final double size;
  const Xi3LogoMark({super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => Semantics(
        label: 'XiCore',
        child: ExcludeSemantics(
          child: SizedBox(
              width: size,
              height: size,
              child: CustomPaint(painter: _LogoPainter(_dark(context)))),
        ),
      );
}

class _LogoPainter extends CustomPainter {
  final bool dark;
  const _LogoPainter(this.dark);
  @override
  void paint(Canvas c, Size s) {
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = dark ? XiBrand.cyan : XiBrand.primaryGradB;
    c.drawCircle(s.center(Offset.zero), s.width / 2 - 1, ring);
    final x = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..color = dark ? XiBrand.mist : const Color(0xFF0B1B2E);
    final a = s.width * 0.30, b = s.width * 0.70;
    final p1 = Path()
      ..moveTo(a, a)
      ..quadraticBezierTo(s.width / 2, s.height * 0.62, b, b);
    final p2 = Path()
      ..moveTo(b, a)
      ..quadraticBezierTo(s.width / 2, s.height * 0.62, a, b);
    c.drawPath(p1, x);
    c.drawPath(p2, x);
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.dark != dark;
}

/// 页面大标题头（固定层）：圆形玻璃返回 + 大标题/副题 + 右侧标志。
/// actions 给刷新/新建等圆形钮，排在标志左边。
class Xi3Header extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  const Xi3Header(
      {super.key, required this.title, this.subtitle, this.actions = const []});

  @override
  Size get preferredSize => const Size.fromHeight(88);

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final canPop = Navigator.of(context).canPop();
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (canPop) ...[
            Xi3CircleButton(
              icon: Icons.arrow_back,
              label: '返回',
              onTap: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // 大字号下标题头定高，字号封顶防上下溢出；
                      // 正文仍按系统大字号走。
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(minScaleFactor: 1, maxScaleFactor: 1.25),
                      style: TextStyle(
                          fontSize: 27,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: xi.text)),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(minScaleFactor: 1, maxScaleFactor: 1.25),
                        style: TextStyle(
                            fontSize: 12.5, height: 1.35, color: xi.muted)),
                  ],
                ]),
          ),
          ...actions,
          const SizedBox(width: 4),
          const Padding(padding: EdgeInsets.only(top: 2), child: Xi3LogoMark()),
        ]),
      ),
    );
  }
}

/// 圆形玻璃图标钮（返回 / 刷新 / 新建），细线单色。
class Xi3CircleButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const Xi3CircleButton(
      {super.key, required this.icon, required this.label, this.onTap});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final big = AppPrefs.I.simpleMode || AppPrefs.I.blindMode;
    final s = big ? 48.0 : 42.0;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: s,
            height: s,
            margin: const EdgeInsets.only(right: 8),
            decoration: _glass(context, Xi3Tier.row, 999),
            child: Icon(icon, size: 22, color: xi.text),
          ),
        ),
      ),
    );
  }
}

/// 分组标题：青绿短横 + 标题，右侧可带弱字说明/计数。
class Xi3Section extends StatelessWidget {
  final String title;
  final String? trailing;
  final EdgeInsetsGeometry padding;
  const Xi3Section(this.title,
      {super.key,
      this.trailing,
      this.padding = const EdgeInsets.fromLTRB(2, 20, 2, 10)});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Padding(
      padding: padding,
      child: Row(children: [
        Container(
          width: 14,
          height: 3,
          decoration: BoxDecoration(
              color: XiBrand.primaryGradA,
              borderRadius: BorderRadius.circular(2)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700, color: xi.text)),
          ),
        ),
        if (trailing != null && trailing!.isNotEmpty)
          Flexible(
            child: Text(trailing!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 12, color: xi.muted)),
          ),
      ]),
    );
  }
}

enum Xi3PillKind { filled, outline, neutral, danger }

/// 胶囊标签/小按钮：filled 深青蓝绿实心，outline 青绿描边，
/// neutral 玻璃，danger 红染色。onTap 为空就是纯标签。
class Xi3Pill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Xi3PillKind kind;
  final VoidCallback? onTap;
  const Xi3Pill(this.label,
      {super.key, this.icon, this.kind = Xi3PillKind.neutral, this.onTap});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final dark = _dark(context);
    final fg = switch (kind) {
      Xi3PillKind.filled => XiBrand.onPrimary,
      Xi3PillKind.outline =>
        dark ? XiGlass.selectedText : const Color(0xFF0B6B5E),
      Xi3PillKind.danger => xi.danger,
      Xi3PillKind.neutral => xi.muted,
    };
    final body = Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        gradient: kind == Xi3PillKind.filled
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [XiBrand.primaryGradA, XiBrand.primaryGradB])
            : null,
        color: switch (kind) {
          Xi3PillKind.filled => null,
          Xi3PillKind.outline => dark
              ? XiGlass.selectedFill.withValues(alpha: 0.10)
              : const Color(0xFFD7F0EA).withValues(alpha: 0.55),
          Xi3PillKind.danger => xi.danger.withValues(alpha: 0.10),
          Xi3PillKind.neutral => xi.soft,
        },
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: switch (kind) {
              Xi3PillKind.filled => Colors.transparent,
              Xi3PillKind.outline => XiGlass.selectedBorder,
              Xi3PillKind.danger => xi.danger.withValues(alpha: 0.45),
              Xi3PillKind.neutral => xi.line,
            },
            width: 0.8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
        ],
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
        ),
      ]),
    );
    if (onTap == null) return body;
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap!();
        },
        child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Center(widthFactor: 1, heightFactor: 1, child: body)),
      ),
    );
  }
}

/// 主按钮：深青蓝绿渐变大胶囊（成品图底部主动作）。
class Xi3PrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  const Xi3PrimaryButton(
      {super.key, required this.label, this.icon, this.onTap});
  @override
  Widget build(BuildContext context) {
    final big = AppPrefs.I.simpleMode || AppPrefs.I.blindMode;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: big ? 56 : 48,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                  color: XiBrand.primaryGradB.withValues(alpha: 0.35),
                  blurRadius: 16,
                  offset: const Offset(0, 6)),
            ],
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
              child: Center(
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (icon != null) ...[
                    Icon(icon, size: 19, color: XiBrand.onPrimary),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: XiBrand.onPrimary)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 次按钮：玻璃大胶囊（编辑资料 / 查看用量 / 添加服务…）。
class Xi3SecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool danger;
  const Xi3SecondaryButton(
      {super.key,
      required this.label,
      this.icon,
      this.onTap,
      this.danger = false});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final fg = danger ? xi.danger : xi.text;
    final big = AppPrefs.I.simpleMode || AppPrefs.I.blindMode;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: big ? 56 : 48,
          decoration: danger
              ? BoxDecoration(
                  color: xi.danger.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                      color: xi.danger.withValues(alpha: 0.45), width: 0.8))
              : _glass(context, Xi3Tier.group, 999),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Center(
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
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: fg)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分段选择：玻璃胶囊轨道，选中深青蓝绿实心（思考等级/新对话/筛选）。
class Xi3Segmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;
  const Xi3Segmented(
      {super.key,
      required this.options,
      required this.value,
      required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: _glass(context, Xi3Tier.row, 999),
      child: Row(children: [
        for (final (v, label) in options)
          Expanded(
            child: Semantics(
              button: true,
              selected: v == value,
              label: label,
              child: GestureDetector(
                onTap: onChanged == null
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onChanged!(v);
                      },
                child: AnimatedContainer(
                  duration:
                      AppPrefs.I.reduceMotion ? Duration.zero : XiMotion.fast,
                  curve: XiMotion.curve,
                  constraints: const BoxConstraints(minHeight: 42),
                  alignment: Alignment.center,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
                  decoration: BoxDecoration(
                    gradient: v == value
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                                XiBrand.primaryGradA,
                                XiBrand.primaryGradB
                              ])
                        : null,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              v == value ? FontWeight.w700 : FontWeight.w500,
                          color: v == value ? XiBrand.onPrimary : xi.muted)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// 说明条：细线图标 + 弱字说明（成品图底部 ⓘ 条）。
class Xi3Note extends StatelessWidget {
  final String text;
  final IconData icon;
  const Xi3Note(this.text, {super.key, this.icon = Icons.info_outline_rounded});
  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Xi3Card(
      tier: Xi3Tier.row,
      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: xi.muted),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: 12.5, height: 1.5, color: xi.muted)),
        ),
      ]),
    );
  }
}

/// 字段小标题（角色名字 / 它怎么称呼你…）。
class Xi3FieldLabel extends StatelessWidget {
  final String text;
  const Xi3FieldLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
        child: Text(text,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.xi.text)),
      );
}

/// 输入框装饰：大圆角玻璃底（成品图 18 圆角），聚焦青绿描边。
InputDecoration xi3Input(BuildContext context,
    {String? label, String? hint, Widget? prefixIcon, Widget? suffixIcon}) {
  final xi = context.xi;
  final dark = _dark(context);
  OutlineInputBorder border(Color c, [double w = 0.8]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(18),
      borderSide: BorderSide(color: c, width: w));
  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    filled: true,
    fillColor:
        dark ? const Color(0x4D080A12) : Colors.white.withValues(alpha: 0.62),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    border: border(xi.line),
    enabledBorder: border(xi.line),
    focusedBorder: border(XiBrand.primaryGradA, 1.3),
    hintStyle: TextStyle(fontSize: 13.5, color: xi.muted),
    labelStyle: TextStyle(fontSize: 13, color: xi.muted),
  );
}

/// 列表行分隔线（缩进对齐文字列）。
Widget xi3Divider(BuildContext context, {double indent = 16}) => Padding(
      padding: EdgeInsets.only(left: indent, right: 16),
      child: Divider(height: 1, thickness: 0.7, color: context.xi.line),
    );
