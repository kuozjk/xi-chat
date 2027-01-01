import '../widgets/tr_text.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 外观：预览 + 主题 / 语言 / 对话字号 / 动效，一页选完，没有子页。
/// 字号与动效只在这里一份（旧的「字号与动效」死页已删）。
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  static const _themes = [
    (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
    (ThemeMode.light, '浅色', Icons.light_mode_outlined),
    (ThemeMode.dark, '深色科技', Icons.dark_mode_outlined),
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

  /// 一行等宽胶囊单选：选中渐变，未选中玻璃底。
  Widget _capsuleRow<T>(
    BuildContext context, {
    required List<(T, String, IconData?)> options,
    required T selected,
    required ValueChanged<T> onPick,
    double height = 44,
    double Function(T value)? labelSize,
  }) {
    final xi = context.xi;
    return Row(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0) const SizedBox(width: XiSpace.sm),
          Expanded(
            child: Semantics(
              button: true,
              selected: options[i].$1 == selected,
              label: options[i].$2,
              child: InkWell(
                onTap: () => onPick(options[i].$1),
                borderRadius: BorderRadius.circular(XiRadius.capsule),
                child: Container(
                  constraints: BoxConstraints(minHeight: height),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: options[i].$1 == selected
                        ? LinearGradient(colors: [xi.primary, xi.accent])
                        : null,
                    color: options[i].$1 == selected ? null : xi.soft,
                    borderRadius: BorderRadius.circular(XiRadius.capsule),
                    border: options[i].$1 == selected
                        ? null
                        : Border.all(color: xi.line),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (options[i].$3 != null) ...[
                        Icon(options[i].$3,
                            size: XiIconSize.sm,
                            color: options[i].$1 == selected
                                ? xi.onMine
                                : xi.primary),
                        const SizedBox(width: XiSpace.xs),
                      ],
                      Flexible(
                        child: Text(
                          options[i].$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: labelSize?.call(options[i].$1) ??
                                XiType.bodySmall,
                            fontWeight: options[i].$1 == selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color:
                                options[i].$1 == selected ? xi.onMine : xi.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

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
    return TideCard(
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
              TideCapsuleTag(_themeLabel(tc.mode)),
              TideCapsuleTag('字号 · ${_fontLabel(prefs.textScale)}'),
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
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('外观')),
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
              const TideSectionTitle('主题',
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              TideCard(
                padding: const EdgeInsets.all(XiSpace.md),
                child: _capsuleRow<ThemeMode>(
                  context,
                  options: [for (final t in _themes) (t.$1, t.$2, t.$3)],
                  selected: tc.mode,
                  onPick: (m) => savePrefOrTell(context, () => tc.set(m), what: '主题'),
                ),
              ),
              const TideSectionTitle('语言',
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              TideCard(
                padding: const EdgeInsets.all(XiSpace.md),
                child: _capsuleRow<String>(
                  context,
                  options: [for (final l in _languages) (l.$1, l.$2, null)],
                  selected: prefs.language,
                  // 选完界面立刻变，不再弹「语言改好了」
                  onPick: (l) => savePrefOrTell(context, () => prefs.setLanguage(l), what: '语言'),
                ),
              ),
              if (prefs.language == 'en')
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.sm, XiSpace.sm, 0),
                  child: Text('English 还在补全，没译的先显示中文',
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                ),
              const TideSectionTitle('对话字号',
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              TideCard(
                padding: const EdgeInsets.all(XiSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _capsuleRow<double>(
                      context,
                      options: [for (final s in _fontSizes) (s.$1, s.$2, null)],
                      selected: _fontSizes
                          .firstWhere(
                              (s) => (s.$1 - prefs.textScale).abs() < 0.01,
                              orElse: () => _fontSizes.first)
                          .$1,
                      onPick: (s) => savePrefOrTell(context, () => prefs.setTextScale(s), what: '对话字号'),
                      height: 48,
                      // 胶囊里的字按档位大小画，一眼看出差别
                      labelSize: (v) => XiType.bodySmall * v,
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
              const TideSectionTitle('动效',
                  padding: EdgeInsets.fromLTRB(
                      XiSpace.sm, XiSpace.lg, XiSpace.sm, XiSpace.sm)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: TideListTile(
                  leading: TideIconCircle(
                      child: const Icon(Icons.animation_rounded,
                          size: XiIconSize.sm)),
                  title: '减少动画',
                  subtitle: '启动不等、长回复不分条慢慢出',
                  showChevron: false,
                  trailing: XiSwitch(
                    value: prefs.reduceMotion,
                    onChanged: prefToggle(context, prefs.setReduceMotion, what: '减少动画'),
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
