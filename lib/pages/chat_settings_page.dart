import '../widgets/tr_text.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../audio/xi_audio.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import 'life_assistant_page.dart';
import 'notification_page.dart';
import 'voice_page.dart';

/// 聊天设置：主动找你 / 怎么发 / 回复样子 / 提醒勿扰。
/// 权限归「权限」、记忆归角色，这里不重复放。
/// 每项都接真实开关或真实页面，不放假开关。
class ChatSettingsPage extends StatefulWidget {
  const ChatSettingsPage({super.key});
  @override
  State<ChatSettingsPage> createState() => _ChatSettingsPageState();
}

class _ChatSettingsPageState extends State<ChatSettingsPage> {
  bool? _proactive;
  bool _busy = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngine);
    _load();
  }

  void _onEngine() {
    if (EngineStatus.I.isConnected && _proactive == null) _load();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngine);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await XiAutoLogin.ensure();
      final j = await XiApi.I.proactive();
      final p = j['proactive'];
      if (mounted) {
        setState(() {
          _proactive = p is Map && p['on'] == true;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  String _err(Object e) => e is XiApiException
      ? e.message
      : e.toString().replaceFirst('Exception: ', '');

  Future<void> _tapProactive() async {
    if (_busy) return;
    // 还不知道真假：点一下给反馈并重试，不装没反应
    if (_proactive == null) {
      final messenger = ScaffoldMessenger.of(context);
      messenger
          .showSnackBar(const SnackBar(content: Text('还没连上引擎，正在重试连接，连上就能改')));
      await _load();
      if (mounted && _proactive == null) {
        messenger.showSnackBar(
            const SnackBar(content: Text('引擎还没连上，先去「本机引擎」看看，好了回来点')));
      }
      return;
    }
    final v = !_proactive!;
    setState(() => _busy = true);
    try {
      final tz = await XiAudio.deviceTimeZone();
      final j = await XiApi.I
          .setProactiveCfg({'on': v, if (tz.isNotEmpty) 'timeZone': tz});
      final p = j['proactive'];
      if (mounted) {
        setState(() => _proactive = p is Map && p['on'] == true);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(v ? '开了，早、中、晚会主动找你' : '关了，不再主动打扰')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：${_err(e)}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _ic(BuildContext c, IconData i) =>
      TideIconCircle(child: Icon(i, size: XiIconSize.sm, color: c.xi.primary));
  Widget _line(BuildContext c) =>
      Divider(height: 1, color: c.xi.line, indent: 58, endIndent: 14);

  Widget _sw(BuildContext c, IconData i, String t, String s, bool v,
          ValueChanged<bool> f) =>
      TideListTile(
        leading: _ic(c, i),
        title: t,
        subtitle: s,
        showChevron: false,
        trailing: XiSwitch(value: v, onChanged: f),
        onTap: () => f(!v),
      );

  Widget _nav(BuildContext c, IconData i, String t, String s, Widget page) =>
      TideListTile(
        leading: _ic(c, i),
        title: t,
        subtitle: s,
        onTap: () => Navigator.of(c)
            .push(MaterialPageRoute(builder: (_) => page))
            .then((_) => _load()),
      );

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('聊天设置')),
      body: SafeArea(
        bottom: false,
        child: AnimatedBuilder(
          animation: AppPrefs.I,
          builder: (_, __) {
            final p = AppPrefs.I;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                TideSectionTitle('主动找你',
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    TideListTile(
                      leading: _ic(context, Icons.waving_hand_outlined),
                      title: '主动找你',
                      subtitle: _proactive == null
                          ? (_loadFailed ? '还没连上引擎，点一下重试' : '正在确认状态，点一下重试')
                          : '早、中、晚各一次；关了就不打扰',
                      showChevron: false,
                      trailing: XiSwitch(
                          value: _proactive == true,
                          onChanged: _busy ? null : (_) => _tapProactive()),
                      onTap: _busy ? null : _tapProactive,
                    ),
                    _line(context),
                    _nav(context, Icons.favorite_border_rounded, '关心我的日常',
                        '关心程度、生活提醒、感知与手机操控（默认关）', const LifeAssistantPage()),
                  ]),
                ),
                TideSectionTitle('怎么发消息',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    _sw(
                        context,
                        Icons.mic_none_rounded,
                        '我发语音条',
                        '说话时直接发录音，不转成文字',
                        p.voiceAsMessage,
                        p.setVoiceAsMessage),
                    _line(context),
                    _sw(context, Icons.touch_app_outlined, '拍一拍',
                        '双击聊天里对方的头像拍一拍', p.patEnabled, p.setPatEnabled),
                  ]),
                ),
                TideSectionTitle('回复的样子',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [
                    _sw(
                        context,
                        Icons.view_agenda_outlined,
                        '分条显示',
                        '长回复拆成几条慢慢发；关掉就整段显示',
                        p.splitReplies,
                        p.setSplitReplies),
                    _line(context),
                    _sw(
                        context,
                        Icons.graphic_eq_rounded,
                        '回复语音条',
                        p.ttsMode == 'system'
                            ? '角色回复带一条语音；先去语音里选一个声音（手机自带声音做不了语音条）'
                            : '角色回复带一条真语音条，点一下听，不用点朗读',
                        p.replyVoice,
                        p.setReplyVoice),
                    _line(context),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      child: Row(children: [
                        _ic(context, Icons.speed_rounded),
                        const SizedBox(width: XiSpace.md),
                        Expanded(
                            child: Text('回复节奏',
                                style: TextStyle(
                                    fontSize: XiType.body,
                                    fontWeight: FontWeight.w500,
                                    color: xi.text))),
                        for (final (label, v) in [
                          ('快', 0.6),
                          ('标准', 1.0),
                          ('慢', 1.4)
                        ])
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: ChoiceChip(
                              label: Text(label,
                                  style:
                                      const TextStyle(fontSize: XiType.label)),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              showCheckmark: false,
                              selected: (p.replyPace - v).abs() < 0.01,
                              onSelected: (_) => p.setReplyPace(v),
                            ),
                          ),
                      ]),
                    ),
                    _line(context),
                    _nav(context, Icons.record_voice_over_outlined, '声音',
                        '选声音、试听、自定义声音', const VoicePage()),
                  ]),
                ),
                TideSectionTitle('提醒与勿扰',
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                TideCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: _nav(
                      context,
                      Icons.notifications_none_rounded,
                      '提醒与勿扰',
                      p.dndOn
                          ? '免打扰中；新消息、需要你点头、生活提醒都在里面调'
                          : p.notifyNew
                              ? '新消息提醒开着；三类提醒和免打扰时段都在里面调'
                              : '新消息提醒关着；三类提醒和免打扰时段都在里面调',
                      const NotificationPage()),
                ),
              ],
            );
          },
        ),
      ),
    ));
  }
}
