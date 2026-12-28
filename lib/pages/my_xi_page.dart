import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
import '../widgets/tide.dart';
import 'memory_page.dart';
import 'persona_page.dart';
import 'settings_page.dart';

class MyXiPage extends StatelessWidget {
  const MyXiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    return Scaffold(
      appBar: AppBar(title: const Text('我的角色')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                  colors: [Color(0xFF1B7D8F), Color(0xFF2E9FB5)]),
            ),
            child: Row(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFFE4F7FA),
                  ),
                  child: Text(ch.initial,
                      style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF165868))),
                ),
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
                      const SizedBox(height: 4),
                      Text(ch.relation == '妹妹' ? '傲娇嘴硬心软，会记着你的事' : '${ch.relation} · ${ch.template.desc}',
                          style: const TextStyle(fontSize: 13, color: Color(0xFFD3F0F5))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          AnimatedBuilder(
            animation: Listenable.merge([AppPrefs.I, ThemeController.I]),
            builder: (_, __) {
              final themeText = switch (ThemeController.I.mode) {
                ThemeMode.light => '浅色',
                ThemeMode.dark => '深色',
                _ => '跟随系统',
              };
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TideSectionTitle('这个样子', padding: const EdgeInsets.fromLTRB(8, 8, 8, 6)),
                  TideCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.face_outlined, size: 16)),
                          title: '人设',
                          subtitle: '汐现在是什么样的人',
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const PersonaPage())),
                        ),
                        Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                        TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.graphic_eq_rounded, size: 16)),
                          title: '朗读',
                          subtitle: AppPrefs.I.systemTts ? '手机自带声音' : '温柔版A',
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const SettingsPage())),
                        ),
                        Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                        TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.palette_outlined, size: 16)),
                          title: '外观',
                          subtitle: '主题 · 字号 · 动效',
                          trailingText: themeText,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const SettingsPage())),
                        ),
                      ],
                    ),
                  ),
                  TideSectionTitle('她记着的事', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                  TideCard(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.psychology_outlined, size: 16)),
                      title: '记忆',
                      subtitle: '汐记着的事',
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => const MemoryPage())),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
