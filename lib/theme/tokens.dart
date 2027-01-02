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

  static const light = XiPalette(
    bg: Color(0xFFF4F7F9),
    surface: Color(0xD9FFFFFF),
    primary: Color(0xFF17365D),
    accent: Color(0xFF5B8DB8),
    text: Color(0xFF14243A),
    muted: Color(0xFF718096),
    line: Color(0xFFDCE5EC),
    danger: Color(0xFFD35B52),
    mine: Color(0xFF6E97B8),
    onMine: Colors.white,
    soft: Color(0xFFEAF1F7),
  );

  // 深色高级毛玻璃（默认）：中性近黑底 + rgba(18,18,22,.55) 玻璃面，
  // 只留一抹冰蓝作主色、红色只给停止/危险。旧深海蓝底已退役：
  // 蓝底+青辉光在真机上显廉价，中性黑灰才压得住高级感。
  static const dark = XiPalette(
    bg: Color(0xFF0A0A0C),
    surface: XiGlass.fillDark, // rgba(18,18,22,.55)
    primary: Color(0xFF64D2FF),
    accent: Color(0xFF30D158),
    text: Color(0xFFF5F5F7),
    muted: Color(0xFF98989F),
    line: Color(0x1AFFFFFF),
    danger: XiGlass.stop, // 红停止
    mine: Color(0xFF1F5C73),
    onMine: Color(0xFF06202E),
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

/// 全应用唯一圆角阶梯：卡片 24 / 弹层 24 / 内嵌面 18 / 气泡与菜单 20 /
/// 小块 14 / 胶囊 999。页面里不许再写阶梯外的值。
class XiRadius {
  static const card = 24.0;
  static const sheet = 24.0;
  static const inner = 18.0;
  static const bubble = 20.0;
  static const small = 14.0;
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

/// 字号阶梯：10/11/12/13/14/15/16/17/18/20/22/24/26。
/// 11 辅助小字，12 标签，13 正文小，14 正文，15 强调，17 弹窗标题，26 页标题。
class XiType {
  static const tiny = 10.0;
  static const caption = 11.0;
  static const label = 12.0;
  static const bodySmall = 13.0;
  static const body = 14.0;
  static const emphasis = 15.0;
  static const title = 17.0;
  static const pageTitle = 26.0;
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

/// 毛玻璃唯一出处（深色高级版参考值）：填充 rgba(18,18,22,.55)、
/// 固定层真模糊 sigma 24、圆角 24、停止红。
/// 流畅铁律：真模糊（BackdropFilter）只许固定层（底栏/输入栏/顶栏/
/// 弹层/弹窗）用；滚动列表里的卡一律假玻璃——同色半透明填充 +
/// 1px 高光描边，不挂 BackdropFilter，滚动不逐帧糊背景。
class XiGlass {
  static const fillDark = Color(0x8C121216); // rgba(18,18,22,.55)
  static const fillDarkTop = Color(0x991A1A20); // 渐变上沿，微亮
  static const fillDarkStrong = Color(0xE6121216); // 弹层/弹窗/菜单 .90
  static const fillDarkStrongTop = Color(0xF21C1C22);
  static const borderDark = Color(0x24FFFFFF); // 白 14% 描边
  static const highlightDark = Color(0x38FFFFFF); // 顶部高光线
  static const blur = 24.0; // 固定层真模糊 sigma
  static const radius = 24.0;
  static const stop = Color(0xFFFF453A); // 红停止/危险
  static const stopSoft = Color(0xFFFF6B61);
}

/// 品牌色唯一出处。深色高级：中性近黑 + 冰蓝主色 + 停止红。
/// 页面/组件不许再写裸 hex，一律引用这里或 context.xi。
class XiBrand {
  static const name = 'XiCore';
  static const tagline = '陪你说说话，也帮你把事办了';
  static const intro = '陪你说说话，也帮你把事办了。\n回复由你配置的模型生成，不代表真实人物。';
  static const cyan = Color(0xFF64D2FF); // 主色（深色）
  static const mint = Color(0xFF30D158); // 点缀/在线/成功
  static const deepSea = Color(0xFF0A0A0C); // 深色底（近黑）
  static const deepSea2 = Color(0xFF121216); // 深色弹层底
  static const deepSea3 = Color(0xFF050506); // 深色最深/遮罩
  static const onCyan = Color(0xFF06202E); // 青蓝面上的字
  static const mist = Color(0xFFF5F5F7); // 深色主字
  static const mist2 = Color(0xFFE4E4EA); // 深色卡上次字
  static const mist3 = Color(0xFF98989F); // 深色弱字
  static const cyanSoft = Color(0xFFA8E2FF); // 冰蓝浅光
  static const mineDeep = Color(0xFF1F5C73); // 我的气泡深青
  static const mineGradA = Color(0xFF1D6A85);
  static const mineGradB = Color(0xFF2E8FB0);
  static const warning = Color(0xFFFFB020); // 警告/待处理
  static const warningSoft = Color(0xFFFFC48F);
  static const dangerDeep = Color(0xFFFF453A); // 红停止
  // 玻璃面（白的透明度阶梯，只许这几档）
  static const glassBorder = XiGlass.borderDark; // 深色描边
  static const glassBorderLight = Color(0xF2FFFFFF); // 浅色描边
  static const glassFill = XiGlass.fillDark; // 深色填充 rgba(18,18,22,.55)
  static const glassFillLight = Color(0xE6FFFFFF); // 浅色填充
  static const scrim = Color(0x73000000); // 弹窗遮罩
}

/// 浮在页面内容之上的提示面（SnackBar / 顶部新消息横幅 / 拍一拍
/// 小提示）专用实色底。不能用 xi.surface：深色下它只有 12% 白，
/// 压在标题和正文上两边字叠一起、根本看不清。接近不透明 +
/// 描边，提示和底下内容一眼分开。
Color xiOverlaySurface(bool dark) =>
    dark ? const Color(0xF2121216) : const Color(0xF7FFFFFF);

ThemeData xiTheme(bool dark) {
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
      selectedColor: p.primary,
      labelStyle: TextStyle(
          fontSize: 12, color: p.text, fontFamilyFallback: XiFont.fallback),
      secondaryLabelStyle: TextStyle(
          fontSize: 12,
          color: p.onMine,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: XiFont.fallback),
      side: BorderSide(
          color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF)),
      showCheckmark: false,
      checkmarkColor: p.onMine,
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
      backgroundColor: dark ? XiGlass.fillDarkStrong : const Color(0xFF183A44),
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
          borderRadius: BorderRadius.circular(XiRadius.inner),
          borderSide: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(XiRadius.inner),
          borderSide: BorderSide(
              color: dark ? XiGlass.borderDark : const Color(0xF0FFFFFF),
              width: 1)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(XiRadius.inner),
          borderSide: BorderSide(color: p.primary, width: 1.4)),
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
        backgroundColor: p.primary,
        foregroundColor: p.onMine,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.primary),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(const StadiumBorder()),
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.primary : p.surface),
        foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? p.onMine : p.text),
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
              : (dark ? const Color(0xFFC7D6E4) : Colors.white)),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.accent : p.soft),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? Colors.transparent
              : (dark ? const Color(0x40FFFFFF) : p.line)),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
      thumbIcon: WidgetStateProperty.resolveWith((s) => Icon(
          s.contains(WidgetState.selected)
              ? Icons.check_rounded
              : Icons.close_rounded,
          size: 14,
          color: s.contains(WidgetState.selected) ? p.accent : p.muted)),
      overlayColor: WidgetStatePropertyAll(p.primary.withValues(alpha: 0.12)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.primary,
      inactiveTrackColor: p.soft,
      thumbColor: p.primary,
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
          s.contains(WidgetState.selected) ? p.primary : Colors.transparent),
      checkColor: WidgetStatePropertyAll(p.onMine),
      side: BorderSide(
          color: dark ? const Color(0x59FFFFFF) : p.line, width: 1.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? p.primary : p.muted),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
  );
}
