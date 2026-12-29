import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class VoicePage extends StatelessWidget {
  const VoicePage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(title: const Text('语音')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final system = AppPrefs.I.systemTts;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideSectionTitle('朗读方式', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.phone_android_rounded, size: 16)),
                      title: '手机自带声音',
                      subtitle: '用系统朗读，不联网',
                      trailing: system
                          ? Icon(Icons.check_circle_rounded, color: xi.primary, size: 18)
                          : null,
                      onTap: () => AppPrefs.I.setSystemTts(true),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.graphic_eq_rounded, size: 16)),
                      title: '温柔版A',
                      subtitle: '更自然的声音（需要语音服务在跑）',
                      trailing: !system
                          ? Icon(Icons.check_circle_rounded, color: xi.primary, size: 18)
                          : null,
                      onTap: () => AppPrefs.I.setSystemTts(false),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('字太小可以先在外观里把字号调大；想说的话直接按住输入框左边的麦克风。',
                    style: TextStyle(fontSize: 12, color: xi.muted)),
              ),
            ],
          );
        },
      ),
    ));
  }
}
