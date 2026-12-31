import '../widgets/tr_text.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 无障碍：盲人模式 / 简单模式，一张卡两个开关，默认都关。
class AccessibilityPage extends StatelessWidget {
  const AccessibilityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('无障碍')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final prefs = AppPrefs.I;
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.lg, XiSpace.sm, XiSpace.lg, XiSpace.xxl),
            children: [
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(
                          child: const Icon(Icons.record_voice_over_outlined,
                              size: XiIconSize.sm)),
                      title: '盲人模式',
                      subtitle: '新回复和需要你点头的事，自动读出来',
                      showChevron: false,
                      trailing: XiSwitch(
                        value: prefs.blindMode,
                        onChanged: prefs.setBlindMode,
                      ),
                    ),
                    Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: XiSpace.lg),
                      child: Divider(height: 1, color: xi.line),
                    ),
                    TideListTile(
                      leading: TideIconCircle(
                          child: const Icon(Icons.text_fields_rounded,
                              size: XiIconSize.sm)),
                      title: '简单模式',
                      subtitle: '字放大一档，界面更简洁',
                      showChevron: false,
                      trailing: XiSwitch(
                        value: prefs.simpleMode,
                        onChanged: prefs.setSimpleMode,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    XiSpace.sm, XiSpace.md, XiSpace.sm, 0),
                child: Text('开着读屏软件（TalkBack）时，建议打开盲人模式。',
                    style: TextStyle(
                        fontSize: XiType.caption,
                        height: 1.5,
                        color: xi.muted)),
              ),
            ],
          );
        },
      ),
    ));
  }
}
