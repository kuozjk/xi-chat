import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import 'memory_page.dart';
import 'persona_page.dart';
import 'settings_page.dart';

class MyXiPage extends StatelessWidget {
  const MyXiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('我的汐')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: xi.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: xi.line, width: 0.6),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 32,
                  backgroundColor: xi.mine,
                  child: Text('汐', style: TextStyle(fontSize: 28, color: xi.onMine)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('汐', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text('傲娇嘴硬心软，会记着你的事',
                          style: TextStyle(fontSize: 13, color: xi.muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          AnimatedBuilder(
            animation: Listenable.merge([AppPrefs.I, ThemeController.I]),
            builder: (_, __) => Card(
              elevation: 0,
              color: xi.surface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: xi.line, width: 0.6)),
              child: Column(
                children: [
                  ListTile(
                    title: const Text('朗读'),
                    subtitle: Text(AppPrefs.I.systemTts ? '手机自带声音' : '温柔版A',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SettingsPage())),
                  ),
                  Divider(height: 1, color: xi.line),
                  ListTile(
                    title: const Text('外观'),
                    subtitle: Text(
                        switch (ThemeController.I.mode) {
                          ThemeMode.light => '浅色',
                          ThemeMode.dark => '深色',
                          _ => '跟随系统',
                        },
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SettingsPage())),
                  ),
                  Divider(height: 1, color: xi.line),
                  ListTile(
                    title: const Text('人设'),
                    subtitle: Text('汐现在是什么样的人',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PersonaPage())),
                  ),
                  Divider(height: 1, color: xi.line),
                  ListTile(
                    title: const Text('记忆'),
                    subtitle: Text('汐记着的事',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MemoryPage())),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
