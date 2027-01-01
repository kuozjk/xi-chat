import 'package:flutter/semantics.dart';
import '../widgets/tr_text.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/prefs_save.dart';

/// 无障碍：盲人模式 / 简单模式，一张卡两个开关，默认都关。
/// 盲人模式打开当场就读一句确认（手机自带声音，不靠引擎/Breeze），
/// 读不出来如实提示，不让用户开了像没反应。
class AccessibilityPage extends StatefulWidget {
  const AccessibilityPage({super.key});

  @override
  State<AccessibilityPage> createState() => _AccessibilityPageState();
}

class _AccessibilityPageState extends State<AccessibilityPage> {
  bool _speaking = false;
  bool? _speakOk;

  Future<void> _confirmAloud() async {
    if (_speaking) return;
    setState(() {
      _speaking = true;
      _speakOk = null;
    });
    final view = View.of(context);
    SemanticsService.sendAnnouncement(view,
        '盲人模式已打开，新回复和需要你点头的事会自动读出来', TextDirection.ltr);
    final ok = await XiAudio.speakSystem(
        '盲人模式已打开。回聊天后，新回复和需要你点头的事，我会自动读出来。');
    if (!mounted) return;
    setState(() {
      _speaking = false;
      _speakOk = ok;
    });
  }

  Future<void> _setBlind(bool v) async {
    // 没存上就明说+可重试，也不播报「已打开/已关闭」假报成功。
    final ok = await savePrefOrTell(
        context, () => AppPrefs.I.setBlindMode(v),
        what: '盲人模式');
    if (!mounted || !ok) return;
    if (v) {
      await _confirmAloud();
    } else {
      final view = View.of(context);
      await XiAudio.stopSystem();
      SemanticsService.sendAnnouncement(view, '盲人模式已关闭', TextDirection.ltr);
      if (mounted) setState(() => _speakOk = null);
    }
  }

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
                      subtitle: '每页底部大按钮朗读，新回复自动读出来',
                      showChevron: false,
                      trailing: XiSwitch(
                        value: prefs.blindMode,
                        onChanged: _setBlind,
                      ),
                    ),
                    if (prefs.blindMode)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            XiSpace.lg, 0, XiSpace.lg, XiSpace.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _speaking
                                  ? '正在读给你听…'
                                  : _speakOk == false
                                      ? '已打开，但手机朗读没成：检查手机的文字转语音设置，再点试听。'
                                      : '已打开：每页底部有大按钮「朗读这一页」；回聊天后，新回复和等你点头的事会自动读出来。用手机自带声音，不靠引擎。',
                              style: TextStyle(
                                  fontSize: XiType.caption,
                                  height: 1.5,
                                  color: _speakOk == false
                                      ? xi.danger
                                      : xi.muted),
                            ),
                            const SizedBox(height: XiSpace.sm),
                            TidePillButton(
                              label: _speaking ? '正在试听…' : '试听一下',
                              small: true,
                              primary: false,
                              onTap: _speaking ? null : _confirmAloud,
                            ),
                          ],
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
                        onChanged: prefToggle(context, prefs.setSimpleMode, what: '简单模式'),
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
