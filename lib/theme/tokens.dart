import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 潮汐调色板（Tide）：浅色 / 深色。
class XiPalette extends ThemeExtension<XiPalette> {
  final Color bg;
  final Color surface;
  final Color primary;
  final Color accent;
  final Color text;
  final Color muted;
  final Color line;
  final Color danger;
  final Color mine;
  final Color onMine;
  final Color soft;

  const XiPalette({
    required this.bg,
    required this.surface,
    required this.primary,
    required this.accent,
    required this.text,
    required this.muted,
    required this.line,
    required this.danger,
    required this.mine,
    required this.onMine,
    required this.soft,
  });

  // 浅色保留入口：同蓝绿系、保证字看得清（本轮不逐页打磨）。
  static const light = XiPalette(
    bg: Color(0xFFEEF4F6),
    surface: Color(0xC7FFFFFF),
    primary: Color(0xFF0B7A6E),
    accent: Color(0xFF0284C7),
    text: Color(0xFF0B1B2E),
    muted: Color(0xFF52657A),
    line: Color(0xFFD3E0E8),
    danger: Color(0xFFD92D20),
    mine: Color(0xFF0E7C86),
    onMine: Color(0xFFF2FFFB),
    soft: Color(0xFFE0EDF1),
  );

  // 深色默认主打（成品图标准）：极光夜色近黑底，蓝绿只作点缀，
  // 图标单色细线、红只给未读/停止/危险。primary 是点缀青，
  // 不是大面积填充色；主按钮走 XiBrand.primaryGrad 深青蓝绿渐变。
  static const dark = XiPalette(
    bg: Color(0xFF05070D),
    surface: XiGlass.fillGroup,
    primary: Color(0xFF3ED6C5),
    accent: Color(0xFF7DD3FC),
    text: Color(0xFFF6F8FC),
    muted: Color(0xFFA4ADBE),
    line: Color(0x1AFFFFFF),
    danger: XiGlass.stop,
    mine: Color(0xFF0E7C86),
    onMine: Color(0xFFF2FFFB),
    soft: Color(0x14FFFFFF),
  );

  @override
  XiPalette copyWith({
    Color? bg,
    Color? surface,
    Color? primary,
    Color? accent,
    Color? text,
    Color? muted,
    Color? line,
    Color? danger,
    Color? mine,
    Color? onMine,
    Color? soft,
  }) =>
      XiPalette(
        bg: bg ?? this.bg,
        surface: surface ?? this.surface,
        primary: primary ?? this.primary,
        accent: accent ?? this.accent,
        text: text ?? this.text,
        muted: muted ?? this.muted,
        line: line ?? this.line,
        danger: danger ?? this.danger,
        mine: mine ?? this.mine,
        onMine: onMine ?? this.onMine,
        soft: soft ?? this.soft,
      );

  @override
  XiPalette lerp(ThemeExtension<XiPalette>? other, double t) {
    if (other is! XiPalette) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return XiPalette(
      bg: c(bg, other.bg),
      surface: c(surface, other.surface),
      primary: c(primary, other.primary),
      accent: c(accent, other.accent),
      text: c(text, other.text),
      muted: c(muted, other.muted),
      line: c(line, other.line),
      danger: c(danger, other.danger),
      mine: c(mine, other.mine),
      onMine: c(onMine, other.onMine),
      soft: c(soft, other.soft),
    );
  }
}

extension XiPaletteContext on BuildContext {
  XiPalette get xi => Theme.of(this).extension<XiPalette>() ?? XiPalette.light;
}

class XiMotion {
  static const fast = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 220);
  static const panel = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;
}

/// 全应用唯一圆角阶梯（成品图）：主角大卡 20 / 普通分组 14 /
/// 弹层抽屉 24 / 气泡与菜单 18 / 小块 12 / 胶囊与底栏 999。
/// 页面里不许再写阶梯外的值。
class XiRadius {
  static const hero = 20.0; // 主角大卡（实玻璃）
  static const group = 14.0; // 普通分组（轻玻璃）
  static const card = hero;
  static const sheet = 24.0;
  static const inner = 14.0;
  static const bubble = 18.0;
  static const small = 12.0;
  static const control = 999.0;
  static const capsule = 999.0;
}

/// 间距阶梯（2 的倍数）：4/6/8/10/12/14/16/18/20/24/28。
class XiSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
  static const page = 20.0; // 页面左右边距
}

/// 字号阶梯（成品图）：大标题 30 / 分组小标题 12.5 / 行标题 15.5 /
/// 小字说明 12 / 正文 14。字重层级见 [XiText]。
class XiType {
  static const tiny = 10.0;
  static const caption = 11.0;
  static const label = 12.0;
  static const section = 12.5; // 分组小标题
  static const bodySmall = 13.0;
  static const body = 14.0;
  static const rowTitle = 15.5; // 列表行标题
  static const emphasis = 15.0;
  static const title = 17.0;
  static const pageTitle = 30.0;
}

/// 字号+字重层级唯一出处，页面套用时从这里取，别再手写。
class XiText {
  static TextStyle pageTitle(XiPalette p) => TextStyle(
      fontSize: XiType.pageTitle,
      fontWeight: FontWeight.w700,
      height: 1.1,
      letterSpacing: -0.5,
      color: p.text,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle section(XiPalette p) => TextStyle(
      fontSize: XiType.section,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      color: p.muted,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle rowTitle(XiPalette p) => TextStyle(
      fontSize: XiType.rowTitle,
      fontWeight: FontWeight.w500,
      height: 1.25,
      color: p.text,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle rowSub(XiPalette p) => TextStyle(
      fontSize: XiType.label,
      height: 1.35,
      color: p.muted,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle rowValue(XiPalette p) => TextStyle(
      fontSize: XiType.bodySmall,
      fontWeight: FontWeight.w500,
      color: p.muted,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle body(XiPalette p) => TextStyle(
      fontSize: XiType.body,
      height: 1.5,
      color: p.text,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle caption(XiPalette p) => TextStyle(
      fontSize: XiType.caption,
      height: 1.4,
      color: p.muted,
      fontFamilyFallback: XiFont.fallback);
  static TextStyle kicker(XiPalette p) => TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 2,
      color: p.primary,
      fontFamilyFallback: XiFont.fallback);
}

/// 简单/盲人模式基础 token：大字靠 main 的字号保底（1.25），
/// 这里管大按钮/大行高/高对比，页面批套用、共用组件已自动接。
class XiModeTokens {
  final bool simple;
  final bool blind;
  const XiModeTokens({this.simple = false, this.blind = false});
  bool get big => simple || blind;
  double get minTap => blind ? 64 : (simple ? 56 : 44);
  double get buttonHeight => blind ? 60 : (simple ? 54 : 46);
  double get rowMinHeight => blind ? 72 : (simple ? 64 : 52);
  double get navHeight => big ? 72 : 62;
  double get iconSize => blind ? 26 : (simple ? 24 : 21);

  /// 盲人高对比：描边加粗、玻璃更实（组件据此切填充）。
  double get borderWidth => blind ? 1.4 : 0.8;
}

/// 图标尺寸阶梯：14/16/18/20/22/26。
class XiIconSize {
  static const xs = 14.0;
  static const sm = 16.0;
  static const md = 18.0;
  static const lg = 20.0;
  static const xl = 22.0;
}

/// 字体回退唯一出处：Android 命名变体都列上，标题/折叠行这类
/// 不继承正文字体的样式也不会落到缺字方框。
class XiFont {
  static const fallback = ['Noto Sans CJK SC', 'NotoSansCJK', 'sans-serif'];
}

/// 行内控件尺寸唯一出处：开关与图标圆底全应用一档，
/// 页面不许再用原生 Switch 或自定圆底大小。
class XiControl {
  static const switchWidth = 47.0;
  static const switchHeight = 29.0;
  static const switchScale = 0.9; // 原生 Switch 52×32 缩到上面尺寸
  static const iconCircle = 34.0;
}

/// 玻璃分级唯一出处（成品图数值）：
/// - 主角大卡 hero：实玻璃，圆角 20，可挂真 BackdropFilter（固定层）；
/// - 普通分组 group：轻玻璃，圆角 14，无模糊；
/// - 列表行 row：半透明深色 + 细描边，无模糊（滚动不逐帧糊）；
/// - 胶囊/底栏 capsule：圆角 999，底栏属固定层可真模糊。
/// 斜向反光压到若有若无（白 3~5% 斜渐变，见 xiSheenGradient）。
/// 流畅铁律：真模糊只许固定层（底栏/顶栏/主角大卡/弹层/弹窗）。
enum XiGlassTier { hero, group, row, capsule }

class XiGlass {
  // 深色填充（蓝黑玻璃基 #0A0E18 的透明度阶梯）
  static const fillHero = Color(0x9E0A0E18); // .62 实玻璃
  static const fillHeroTop = Color(0xB3121828);
  static const fillGroup = Color(0x730A0E18); // .45 轻玻璃
  static const fillGroupTop = Color(0x80121828);
  static const fillRow = Color(0x61080A12); // .38 列表行
  static const fillDark = fillGroup; // 旧名兼容
  static const fillDarkTop = fillGroupTop;
  static const fillDarkStrong = Color(0xEB0A0E18); // 弹层/弹窗/菜单 .92
  static const fillDarkStrongTop = Color(0xF2121828);
  static const borderDark = Color(0x24FFFFFF); // 白 14% 描边
  static const borderGroup = Color(0x1FFFFFFF); // 白 12%
  static const highlightDark = Color(0x2EFFFFFF); // 顶部高光线
  static const blur = 18.0; // 固定层真模糊 sigma（样板 14~22）
  static const radius = XiRadius.hero;
  static const stop = Color(0xFFFF4D4F); // 红停止/危险/未读
  static const stopSoft = Color(0xFFFF6B6B);
  // 选中态：蓝绿染色玻璃，不用纯白
  static const selectedFill = Color(0x2E12A594); // 青绿 18%
  static const selectedBorder = Color(0x6612A594);
  static const selectedText = Color(0xFF8FF0E2);
}

/// 斜向反光：左上微亮 → 中段透 → 右下极淡，若有若无。
/// 叠在玻璃填充之上（同一 BoxDecoration 的 gradient 位置由
/// 组件拼三段色实现，见 glass.dart / xicore_design.dart）。
const xiSheenStops = [0.0, 0.55, 1.0];

/// 品牌色唯一出处。极光夜色 + 蓝绿点缀；页面/组件不许写裸 hex。
class XiBrand {
  static const name = 'XiCore';
  static const tagline = '陪你说说话，也帮你把事办了';
  static const intro = '陪你说说话，也帮你把事办了。\n回复由你配置的模型生成，不代表真实人物。';
  static const cyan = Color(0xFF3ED6C5); // 点缀青（深色）
  static const teal = Color(0xFF5EEAD4); // 亮青绿（状态/小标签字）
  static const sky = Color(0xFF7DD3FC); // 次点缀蓝
  static const mint = Color(0xFF4ADE80); // 在线/成功
  // 主按钮深青蓝绿渐变 + 近白字（成品图定版）
  static const primaryGradA = Color(0xFF12A594);
  static const primaryGradB = Color(0xFF0E7C86);
  static const onPrimary = Color(0xFFF2FFFB);
  static const deepSea = Color(0xFF05070D); // 极光夜色底（近黑）
  static const deepSea2 = Color(0xFF0A0E18); // 玻璃基色
  static const deepSea3 = Color(0xFF03040A); // 最深/遮罩
  static const onCyan = Color(0xFF04211D); // 亮青面上的字
  static const mist = Color(0xFFF6F8FC); // 深色主字
  static const mist2 = Color(0xFFC7CEDD); // 深色卡上次字/图标
  static const mist3 = Color(0xFFA4ADBE); // 深色弱字
  static const faint = Color(0xFF748090); // 更弱（分组标题/未选）
  static const cyanSoft = Color(0xFF8FF0E2); // 青绿浅光
  static const mineDeep = Color(0xFF0E7C86); // 我的气泡深青
  static const mineGradA = primaryGradA;
  static const mineGradB = primaryGradB;
  static const warning = Color(0xFFFFB020);
  static const warningSoft = Color(0xFFFFC48F);
  static const dangerDeep = XiGlass.stop;
  // 极光光晕（背景预渲染用）
  static const auroraTeal = Color(0xFF0E5460);
  static const auroraIndigo = Color(0xFF222466);
  static const auroraPurple = Color(0xFF3E2060);
  static const glassBorder = XiGlass.borderDark;
  static const glassBorderLight = Color(0xF2FFFFFF);
  static const glassFill = XiGlass.fillGroup;
  static const glassFillLight = Color(0xC7FFFFFF);
  static const scrim = Color(0x73000000);
}

/// 浮在页面内容之上的提示面（SnackBar / 顶部新消息横幅 / 拍一拍
/// 小提示）专用实色底。不能用 xi.surface：深色下它只有 12% 白，
/// 压在标题和正文上两边字叠一起、根本看不清。接近不透明 +
/// 描边，提示和底下内容一眼分开。
Color xiOverlaySurface(bool dark) =>
    dark ? const Color(0xF20A0E18) : const Color(0xF7FFFFFF);

ThemeData? _xiThemeLight;
ThemeData? _xiThemeDark;

/// 主题对象缓存：偏好一变 MaterialApp 会重建，但深/浅主题本身不变，
/// 不必每次重新生成 ColorScheme 和整套 ThemeData。
ThemeData xiTheme(bool dark) => dark
    ? (_xiThemeDark ??= _buildXiTheme(true))
    : (_xiThemeLight ??= _buildXiTheme(false));

ThemeData _buildXiTheme(bool dark) {
  final p = dark ? XiPalette.dark : XiPalette.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.primary,
    brightness: dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: p.primary,
    secondary: p.accent,
    surface: p.surface,
    onSurface: p.text,
    outline: p.line,
    error: p.danger,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    extensions: [p],
    fontFamilyFallback: XiFont.fallback,
    // 细线单色图标规矩：默认图标只用主字/弱字单色，
    // 蓝绿只留给选中态与状态点缀，不给图标上彩色底。
    iconTheme: IconThemeData(color: p.muted, size: 21),
    textTheme: TextTheme(
      headlineLarge: XiText.pageTitle(p),
      titleLarge: TextStyle(
          fontSize: XiType.title,
          fontWeight: FontWeight.w700,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      titleMedium: XiText.rowTitle(p),
      bodyMedium: XiText.body(p),
      bodySmall: TextStyle(
          fontSize: XiType.bodySmall,
          height: 1.45,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      labelSmall: XiText.caption(p),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      iconTheme: IconThemeData(color: p.text, size: 22),
      actionsIconTheme: IconThemeData(color: p.muted, size: 20),
      systemOverlayStyle: dark
          ? const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.light)
          : const SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: Brightness.dark,
              statusBarBrightness: Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: Brightness.dark),
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: 0.7, space: 1),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.card),
          side: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      backgroundColor: p.surface,
      selectedColor: dark ? XiGlass.selectedFill : const Color(0xFFD7F0EA),
      labelStyle: TextStyle(
          fontSize: 12, color: p.text, fontFamilyFallback: XiFont.fallback),
      secondaryLabelStyle: TextStyle(
          fontSize: 12,
          color: dark ? XiGlass.selectedText : const Color(0xFF0B6B5E),
          fontWeight: FontWeight.w600,
          fontFamilyFallback: XiFont.fallback),
      side: BorderSide(
          color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF)),
      showCheckmark: false,
      checkmarkColor: dark ? XiGlass.selectedText : const Color(0xFF0B6B5E),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      elevation: 0,
      pressElevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? XiGlass.fillDarkStrong : const Color(0xF7FFFFFF),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.card),
          side: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF2FFFFFF),
              width: 1)),
      titleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      contentTextStyle: TextStyle(
          fontSize: 14,
          height: 1.5,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      iconColor: p.primary,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      actionsPadding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      modalBackgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(XiRadius.sheet))),
      // 拖动条由 showGlassSheet 自带，主题再开会双条
      showDragHandle: false,
      dragHandleColor: dark ? const Color(0x55FFFFFF) : const Color(0xFFB9D5DC),
      dragHandleSize: const Size(44, 4.5),
      constraints: const BoxConstraints(maxWidth: 640),
    ),
    // 提示一律底部悬浮（floating 默认就贴底、并自动避开
    // bottomNavigationBar），不往顶部标题上压；实色底 + 青蓝
    // 描边 + 阴影，压在任何内容上都看得清。个别 SnackBar
    // 不许再自带 behavior/margin 改位置，全应用一个口径。
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      // 顶部/底部提示必须实色：深色也用不透明底，压在气泡上不透字。
      backgroundColor: dark ? const Color(0xFF0A0E18) : const Color(0xFF183A44),
      contentTextStyle: const TextStyle(
          fontSize: 13,
          height: 1.4,
          color: Colors.white,
          fontFamilyFallback: XiFont.fallback),
      actionTextColor: XiBrand.cyanSoft,
      elevation: 8,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.bubble),
          side: BorderSide(
              color: dark
                  ? XiGlass.borderDark
                  : XiBrand.cyan.withValues(alpha: 0.7),
              width: 1)),
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
      closeIconColor: XiBrand.mist3,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      hintStyle: TextStyle(color: p.muted, fontSize: 13),
      labelStyle: TextStyle(color: p.muted, fontSize: 13),
      floatingLabelStyle: TextStyle(
          color: p.primary, fontSize: 12, fontWeight: FontWeight.w600),
      helperStyle: TextStyle(color: p.muted, fontSize: 11),
      errorStyle: TextStyle(color: p.danger, fontSize: 11),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(XiRadius.group),
          borderSide: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(XiRadius.group),
          borderSide: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(XiRadius.group),
          borderSide:
              const BorderSide(color: XiBrand.primaryGradA, width: 1.4)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? XiGlass.fillDarkStrongTop : const Color(0xF7FFFFFF),
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: dark ? 0.35 : 0.14),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.bubble),
          side: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
      textStyle: TextStyle(
          fontSize: XiType.bodySmall,
          fontWeight: FontWeight.w600,
          color: p.text),
      labelTextStyle: WidgetStatePropertyAll(TextStyle(
          fontSize: XiType.bodySmall,
          fontWeight: FontWeight.w600,
          color: p.text)),
      iconColor: p.primary,
      iconSize: 18,
      menuPadding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      position: PopupMenuPosition.under,
    ),
    // MenuAnchor / DropdownMenu 的菜单面与 PopupMenu 同一套深色玻璃
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(
            dark ? XiGlass.fillDarkStrongTop : const Color(0xF7FFFFFF)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: WidgetStatePropertyAll(
            Colors.black.withValues(alpha: dark ? 0.35 : 0.14)),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 6, horizontal: 4)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(XiRadius.bubble),
            side: BorderSide(
                color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF)))),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        textStyle: WidgetStatePropertyAll(TextStyle(
            fontSize: XiType.bodySmall,
            fontWeight: FontWeight.w600,
            color: p.text)),
        foregroundColor: WidgetStatePropertyAll(p.text),
        iconColor: WidgetStatePropertyAll(p.primary),
        iconSize: const WidgetStatePropertyAll(18),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: XiBrand.primaryGradB,
        foregroundColor: XiBrand.onPrimary,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        textStyle: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            fontFamilyFallback: XiFont.fallback),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.primary),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(const StadiumBorder()),
        backgroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? (dark ? XiGlass.selectedFill : const Color(0xFFD7F0EA))
                : p.surface),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? (dark ? XiGlass.selectedText : const Color(0xFF0B6B5E))
                : p.text),
        side: WidgetStatePropertyAll(BorderSide(
            color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF))),
        textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: XiType.bodySmall, fontWeight: FontWeight.w600)),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        iconSize: const WidgetStatePropertyAll(16),
      ),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor:
          dark ? XiGlass.fillDarkStrongTop : const Color(0xF7FFFFFF),
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.card),
          side: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF2FFFFFF))),
      dialBackgroundColor: p.soft,
      dialHandColor: p.primary,
      dialTextColor: p.text,
      hourMinuteColor: p.soft,
      hourMinuteTextColor: p.text,
      hourMinuteTextStyle:
          const TextStyle(fontSize: 34, fontWeight: FontWeight.w700),
      dayPeriodColor: p.soft,
      dayPeriodTextColor: p.text,
      dayPeriodBorderSide: BorderSide(color: p.line),
      entryModeIconColor: p.primary,
      helpTextStyle: TextStyle(color: p.muted, fontSize: 12),
      cancelButtonStyle: TextButton.styleFrom(foregroundColor: p.muted),
      confirmButtonStyle: TextButton.styleFrom(
          foregroundColor: p.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w700)),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor:
          dark ? XiGlass.fillDarkStrongTop : const Color(0xF7FFFFFF),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.card),
          side: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF2FFFFFF))),
      headerBackgroundColor: Colors.transparent,
      headerForegroundColor: p.text,
      headerHeadlineStyle:
          const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      headerHelpStyle: TextStyle(color: p.muted, fontSize: 12),
      weekdayStyle: TextStyle(color: p.muted, fontSize: 12),
      dayStyle: TextStyle(color: p.text, fontSize: 13),
      yearStyle: TextStyle(color: p.text, fontSize: 13),
      todayForegroundColor: WidgetStatePropertyAll(p.primary),
      todayBorder: BorderSide(color: p.primary),
      rangePickerBackgroundColor:
          dark ? XiGlass.fillDarkStrongTop : const Color(0xF7FFFFFF),
      cancelButtonStyle: TextButton.styleFrom(foregroundColor: p.muted),
      confirmButtonStyle: TextButton.styleFrom(
          foregroundColor: p.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w700)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.muted,
      textColor: p.text,
      titleTextStyle: TextStyle(
          fontSize: XiType.body,
          fontWeight: FontWeight.w500,
          color: p.text,
          fontFamilyFallback: XiFont.fallback),
      subtitleTextStyle: TextStyle(
          fontSize: XiType.caption,
          height: 1.4,
          color: p.muted,
          fontFamilyFallback: XiFont.fallback),
      leadingAndTrailingTextStyle:
          TextStyle(fontSize: XiType.bodySmall, color: p.muted),
      minTileHeight: 48,
      horizontalTitleGap: 12,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.bubble)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      iconColor: p.primary,
      collapsedIconColor: p.muted,
      textColor: p.text,
      collapsedTextColor: p.text,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.bubble)),
      collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XiRadius.bubble)),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: TextStyle(fontSize: XiType.bodySmall, color: p.text),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(
            dark ? XiGlass.fillDarkStrong : const Color(0xF7FFFFFF)),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(XiRadius.bubble),
            side: BorderSide(
                color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF)))),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 6, horizontal: 4)),
        elevation: const WidgetStatePropertyAll(6),
      ),
    ),
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? Colors.white
              : (dark ? const Color(0xFFD8DEE9) : Colors.white)),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? const Color(0xFF0C4A44)
              : (dark ? const Color(0x33FFFFFF) : const Color(0xFFCBD8E2))),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? Colors.transparent
              : (dark ? const Color(0x40FFFFFF) : p.line)),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
      thumbIcon: const WidgetStatePropertyAll(null),
      overlayColor: WidgetStatePropertyAll(p.primary.withValues(alpha: 0.12)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: XiBrand.primaryGradA,
      inactiveTrackColor: p.soft,
      thumbColor: XiBrand.primaryGradA,
      overlayColor: p.primary.withValues(alpha: 0.14),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      valueIndicatorColor: dark ? XiBrand.deepSea2 : p.primary,
      valueIndicatorTextStyle:
          const TextStyle(fontSize: 12, color: Colors.white),
      showValueIndicator: ShowValueIndicator.onDrag,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? XiBrand.primaryGradA
              : Colors.transparent),
      checkColor: const WidgetStatePropertyAll(XiBrand.onPrimary),
      side: BorderSide(
          color: dark ? const Color(0x59FFFFFF) : p.line, width: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? XiBrand.primaryGradA : p.muted),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
  );
}
