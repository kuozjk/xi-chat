import '../widgets/tr_text.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
import '../widgets/tide.dart';
import 'appearance_page.dart';
import 'characters_page.dart';
import 'memory_page.dart';
import 'persona_page.dart';
import 'voice_page.dart';
import '../widgets/glass.dart';

class MyXiPage extends StatelessWidget {
  const MyXiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('我的角色')),
      body: AnimatedBuilder(
        animation: Listenable.merge([CharacterStore.I, AppPrefs.I, ThemeController.I]),
        builder: (context, _) {
          final ch = CharacterStore.I.profile;
          final themeText = switch (ThemeController.I.mode) {
            ThemeMode.light => '浅色',
            ThemeMode.dark => '深色',
            _ => '跟随系统',
          };
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: const LinearGradient(
                      colors: [Color(0xFF1B7D8F), Color(0xFF2E9FB5)]),
                ),
                child: Row(
                  children: [
                    CharacterAvatar(character: ch, size: 64),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ch.name,
                              style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white)),
                          const SizedBox(height: 6),
                          Wrap(spacing: 6, children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text('当前角色 · ${ch.template.name}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF165868))),
                            ),
                          ]),
                          const SizedBox(height: 6),
                          Text(ch.template.desc,
                              style: const TextStyle(fontSize: 13, color: Color(0xFFD3F0F5))),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('角色', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: TideListTile(
                  leading: TideIconCircle(child: Icon(Icons.people_outline, size: 16)),
                  title: '全部角色',
                  subtitle: '新建、切换、复制、删除，每个角色分开存',
                  trailingText: '${CharacterStore.I.characters.length} 个',
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CharactersPage())),
                ),
              ),
              TideSectionTitle('这个角色', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.face_outlined, size: 16)),
                      title: '人设',
                      subtitle: '${ch.name}现在是什么样的人',
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const PersonaPage())),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.graphic_eq_rounded, size: 16)),
                      title: '朗读',
                      subtitle: AppPrefs.I.ttsLabel,
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const VoicePage())),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.palette_outlined, size: 16)),
                      title: '外观',
                      subtitle: '主题 · 字号 · 动效',
                      trailingText: themeText,
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const AppearancePage())),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('记着的事', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: TideListTile(
                  leading: TideIconCircle(child: Icon(Icons.psychology_outlined, size: 16)),
                  title: '记忆',
                  subtitle: '${ch.name}记着的事',
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const MemoryPage())),
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
