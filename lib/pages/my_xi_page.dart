import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../character/character.dart';
import '../widgets/tide.dart';
import 'memory_page.dart';
import 'persona_page.dart';
import 'settings_page.dart';
import '../widgets/glass.dart';

class MyXiPage extends StatelessWidget {
  const MyXiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    return GlassRoot(child: return Scaffold(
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
          const SizedBox(height: 6),
          const _RoleCard(),
          const SizedBox(height: 6),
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
                          subtitle: '${ch.name}现在是什么样的人',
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
                      subtitle: '${ch.name}记着的事',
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
    ));
  }
}


class _RoleCard extends StatefulWidget {
  const _RoleCard();

  @override
  State<_RoleCard> createState() => _RoleCardState();
}

class _RoleCardState extends State<_RoleCard> {
  Future<void> _pick(CharacterTemplate t) async {
    final xi = context.xi;
    if (t.adultOnly) {
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认一下'),
          content: const Text('这个模板是伴侣向的内容，只适合成年人。确认你已经成年并愿意继续吗？'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('我已成年，继续')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!mounted) return;
    final choice = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('换成「${t.relation} · ${t.name}」'),
        content: const Text('她记着的那些事怎么办？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'reset'), child: const Text('重新开始')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'keep'), child: const Text('保留记忆')),
        ],
      ),
    );
    if (choice == null) return;
    final oldCall = CharacterStore.I.profile.callUser;
    CharacterStore.I.setTemplate(t, callUser: oldCall);
    await CharacterStore.I.save();
    if (choice == 'reset') {
      try {
        await XiAutoLogin.ensure();
        if (XiApi.I.loggedIn) await XiApi.I.clearMemory();
      } catch (_) {}
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(choice == 'reset'
            ? '换成「${t.name}」了，记忆也重新开始了'
            : '换成「${t.name}」了，记忆还留着')));
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TideSectionTitle('角色模板', padding: EdgeInsets.fromLTRB(8, 8, 8, 6)),
        TideCard(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in kCharacterTemplates)
                GestureDetector(
                  onTap: () => _pick(t),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: t.id == CharacterStore.I.profile.templateId
                          ? xi.primary
                          : xi.soft,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(t.relation,
                        style: TextStyle(
                            fontSize: 12,
                            color: t.id == CharacterStore.I.profile.templateId
                                ? Colors.white
                                : xi.text)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text('换模板后，人设会跟着换；记忆默认保留，也可以重新开始。',
              style: TextStyle(fontSize: 11, color: xi.muted)),
        ),
      ],
    );
  }
}
