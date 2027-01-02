import '../widgets/tr_text.dart';
import '../design/xicore_design.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 外观：预览 + 主题 / 语言 / 对话字号 / 动效，一页选完，没有子页。
/// 字号与动效只在这里一份（旧的「字号与动效」死页已删）。
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  static const _themes = [
    (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
    (ThemeMode.light, '浅色', Icons.light_mode_outlined),
    (ThemeMode.dark, '极光夜汐', Icons.dark_mode_outlined),
  ];
  static const _languages = [
    ('zh_CN', '简体中文'),
    ('zh_TW', '繁體中文'),
    ('en', 'English'),
  ];
  static const _fontSizes = [(1.0, '标准'), (1.15, '大'), (1.3, '特大')];

  String _themeLabel(ThemeMode m) => _themes.firstWhere((t) => t.$1 == m).$2;
  String _fontLabel(double s) => _fontSizes
      .firstWhere((f) => (f.$1 - s).abs() < 0.01,
          orElse: () => _fontSizes.first)
      .$2;

  /// 顶部预览：当前主题/字号下聊天气泡长什么样，改了立刻变。
  Widget _preview(BuildContext context, ThemeController tc, AppPrefs prefs) {
    final xi = context.xi;
    // 简单模式会把字号至少抬到 1.25，预览按实际生效值画
    final effective =
        prefs.simpleMode && prefs.textScale < 1.25 ? 1.25 : prefs.textScale;
    final bubbleSize = XiType.body * effective;
    Widget bubble(String text, bool mine) => Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 260),
            padding: const EdgeInsets.symmetric(
                horizontal: XiSpace.md, vertical: XiSpace.sm),
            decoration: BoxDecoration(
              gradient:
                  mine ? LinearGradient(colors: [xi.mine, xi.primary]) : null,
              color: mine ? null : xi.soft,
              borderRadius: BorderRadius.circular(XiRadius.bubble),
              border: mine ? null : Border.all(color: xi.line),
            ),
            // 预览字号自己算，不再被全局缩放叠一层
            child: Text(
              text,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: bubbleSize,
                height: 1.4,
                color: mine ? xi.onMine : xi.text,
              ),
            ),
          ),
        );
    return XiHeroCard(
      padding: const EdgeInsets.all(XiSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: XiSpace.sm,
            runSpacing: XiSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('预览',
                  style: TextStyle(
                      fontSize: XiType.label,
                      fontWeight: FontWeight.w600,
                      color: xi.muted)),
              XiStatusPill(tr(_themeLabel(tc.mode)), tone: XiTone.info),
              XiStatusPill('${tr('字号')} · ${tr(_fontLabel(prefs.textScale))}'),
            ],
          ),
          const SizedBox(height: XiSpace.md),
          bubble('这样看起来舒服吗？', false),
          const SizedBox(height: XiSpace.sm),
          bubble('舒服，就这样。', true),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return XiAuroraBackground(
        child: Scaffold(
      appBar: AppBar(
          title: Text('外观',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
      body: AnimatedBuilder(
        animation: Listenable.merge([ThemeController.I, AppPrefs.I]),
        builder: (context, _) {
          final tc = ThemeController.I;
          final prefs = AppPrefs.I;
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
            children: [
              _preview(context, tc, prefs),
              XiSectionTitle(tr('主题'),
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              XiSegmented<ThemeMode>(
                options: [for (final t in _themes) (t.$1, tr(t.$2))],
                value: tc.mode,
                onChanged: (m) =>
                    savePrefOrTell(context, () => tc.set(m), what: '主题'),
              ),
              XiSectionTitle(tr('语言'),
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              XiSegmented<String>(
                options: [for (final l in _languages) (l.$1, l.$2)],
                value: prefs.language,
                // 选完界面立刻变，不再弹「语言改好了」
                onChanged: (l) => savePrefOrTell(
                    context, () => prefs.setLanguage(l),
                    what: '语言'),
              ),
              if (prefs.language == 'en')
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.sm, XiSpace.sm, 0),
                  child: Text('English 还在补全，没译的先显示中文',
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                ),
              XiSectionTitle(tr('对话字号'),
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              XiGroupCard(
                padding: const EdgeInsets.all(XiSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    XiSegmented<double>(
                      options: [for (final f in _fontSizes) (f.$1, tr(f.$2))],
                      value: _fontSizes
                          .firstWhere(
                              (f) => (f.$1 - prefs.textScale).abs() < 0.01,
                              orElse: () => _fontSizes.first)
                          .$1,
                      onChanged: (v) => savePrefOrTell(
                          context, () => prefs.setTextScale(v),
                          what: '对话字号'),
                    ),
                    if (prefs.simpleMode) ...[
                      const SizedBox(height: XiSpace.sm),
                      Text('简单模式开着，字号至少放大一档；在无障碍里关。',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                    ],
                  ],
                ),
              ),
              XiSectionTitle(tr('动效'),
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              XiGroupCard(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: XiListRow(
                  icon: Icons.visibility_outlined,
                  title: tr('减少动画'),
                  subtitle: tr('启动不等、长回复不分条慢慢出'),
                  showChevron: false,
                  trailing: XiSwitch(
                    value: prefs.reduceMotion,
                    onChanged: prefToggle(context, prefs.setReduceMotion,
                        what: '减少动画'),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
