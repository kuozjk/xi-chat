import '../widgets/tr_text.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  Widget _chip(BuildContext context, String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          gradient: selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? Colors.white : xi.text)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('外观')),
      body: AnimatedBuilder(
        animation: Listenable.merge([ThemeController.I, AppPrefs.I]),
        builder: (context, _) {
          final tc = ThemeController.I;
          final prefs = AppPrefs.I;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideSectionTitle('语言', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final l in [
                      ('zh_CN', '简体中文', Icons.translate_rounded),
                      ('zh_TW', '繁體中文', Icons.translate_rounded),
                      ('en', 'English', Icons.translate_rounded),
                    ])
                      TideListTile(
                        leading: TideIconCircle(child: Icon(l.$3, size: 16)),
                        title: l.$2,
                        trailing: prefs.language == l.$1
                            ? Icon(Icons.check_circle_rounded,
                                color: xi.primary, size: 18)
                            : null,
                        onTap: () async {
                          await prefs.setLanguage(l.$1);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('语言改好了')));
                          }
                        },
                      ),
                  ],
                ),
              ),
              TideSectionTitle('主题', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final m in [
                      (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
                      (ThemeMode.light, '浅色', Icons.light_mode_outlined),
                      (ThemeMode.dark, '深色', Icons.dark_mode_outlined),
                    ])
                      TideListTile(
                        leading: TideIconCircle(child: Icon(m.$3, size: 16)),
                        title: m.$2,
                        trailing: tc.mode == m.$1
                            ? Icon(Icons.check_circle_rounded,
                                color: xi.primary, size: 18)
                            : null,
                        onTap: () => tc.set(m.$1),
                      ),
                  ],
                ),
              ),
              TideSectionTitle('对话字号', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final s in [(1.0, '标准'), (1.15, '大'), (1.3, '特大')])
                      _chip(context, s.$2, (prefs.textScale - s.$1).abs() < 0.01,
                          () => prefs.setTextScale(s.$1)),
                  ],
                ),
              ),
              TideSectionTitle('回复', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.call_split_rounded, size: 16)),
                      title: '分条显示',
                      subtitle: '长回复拆成几条慢慢发',
                      trailing: Switch(
                        value: prefs.splitReplies,
                        onChanged: (v) => prefs.setSplitReplies(v),
                      ),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.animation_rounded, size: 16)),
                      title: '减少动画',
                      subtitle: '关掉分条揭晓和页面动效',
                      trailing: Switch(
                        value: prefs.reduceMotion,
                        onChanged: (v) => prefs.setReduceMotion(v),
                      ),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('省 token', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final m in [
                          ('save', '省流'),
                          ('balance', '平衡'),
                          ('quality', '质量'),
                        ])
                          _chip(context, m.$2, prefs.tokenMode == m.$1, () async {
                            await prefs.setTokenMode(m.$1);
                            try {
                              await XiAutoLogin.ensure();
                              final cur = await XiApi.I.currentModel();
                              final sel = cur['selected'];
                              if (sel is Map) {
                                final provider = (sel['provider'] ?? '').toString();
                                final model = (sel['model'] ?? '').toString();
                                if (provider.isNotEmpty && model.isNotEmpty) {
                                  final effort = m.$1 == 'save'
                                      ? 'low'
                                      : (m.$1 == 'quality' ? 'high' : null);
                                  await XiApi.I.setModel(provider, model,
                                      reasoningEffort: effort);
                                }
                              }
                            } catch (_) {}
                          }),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('省流：当前聊天思考档位调低；平衡：用你现在的设置；质量：思考档位调高。',
                        style: TextStyle(fontSize: 11, color: xi.muted)),
                  ],
                ),
              ),
              TideSectionTitle('回复节奏', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final p in [(0.6, '快'), (1.0, '标准'), (1.4, '慢')])
                      _chip(context, p.$2, (prefs.replyPace - p.$1).abs() < 0.05,
                          () => prefs.setReplyPace(p.$1)),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
