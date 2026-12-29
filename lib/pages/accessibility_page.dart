import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 无障碍：盲人模式 / 简单模式。两个开关都默认关，只在打开后生效。
class AccessibilityPage extends StatelessWidget {
  const AccessibilityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(title: const Text('无障碍')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final blind = AppPrefs.I.blindMode;
          final simple = AppPrefs.I.simpleMode;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideSectionTitle('读屏', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.record_voice_over_outlined, size: 16)),
                      title: '盲人模式',
                      subtitle: '回复自动朗读、审批请求朗读，语音优先',
                      trailing: Switch(
                        value: blind,
                        onChanged: (v) => AppPrefs.I.setBlindMode(v),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Text('开着读屏软件（TalkBack）时也建议打开。打开后：新回复会自动读出来，需要你点头的事也会读出来并等你回答。关掉就和平时一样。',
                    style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
              ),
              TideSectionTitle('看得清', padding: const EdgeInsets.fromLTRB(8, 16, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.text_fields_rounded, size: 16)),
                      title: '简单模式',
                      subtitle: '字号至少放大一档，界面更简洁',
                      trailing: Switch(
                        value: simple,
                        onChanged: (v) => AppPrefs.I.setSimpleMode(v),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Text('简单模式只影响字号和界面；平时是关的，不影响正常使用。',
                    style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
              ),
            ],
          );
        },
      ),
    ));
  }
}
