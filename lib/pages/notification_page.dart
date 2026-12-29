import 'package:flutter/material.dart';
import '../audio/xi_audio.dart';
import '../audio/xi_notify.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 通知设置：分类开关、权限、试听自己的音效。
class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage> {
  bool _perm = true;

  @override
  void initState() {
    super.initState();
    _checkPerm();
  }

  Future<void> _checkPerm() async {
    try {
      final ok = await XiNotify.request();
      if (mounted) setState(() => _perm = ok);
    } catch (_) {}
  }

  Future<void> _try(String name, String label) async {
    final ok = await XiAudio.playEffect(name);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok ? '试听：$label' : '这台手机没放出声音')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('通知')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final p = AppPrefs.I;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideSectionTitle('通知权限', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: TideListTile(
                  leading: TideIconCircle(child: Icon(Icons.notifications_active_outlined, size: 16)),
                  title: '系统通知权限',
                  subtitle: _perm ? '已允许' : '没允许：收不到通知栏提醒',
                  trailingText: _perm ? '' : '去开启',
                  onTap: () async {
                    final ok = await XiNotify.request();
                    if (mounted) setState(() => _perm = ok);
                  },
                ),
              ),
              TideSectionTitle('提醒哪几类', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      title: const Text('新消息', style: TextStyle(fontSize: 14)),
                      subtitle: Text('她回复你、主动找你', style: TextStyle(fontSize: 11, color: xi.muted)),
                      value: p.notifyNew,
                      onChanged: (v) => p.setNotifyNew(v),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      title: const Text('需要你点头', style: TextStyle(fontSize: 14)),
                      subtitle: Text('审批/受阻提醒', style: TextStyle(fontSize: 11, color: xi.muted)),
                      value: p.notifyAlert,
                      onChanged: (v) => p.setNotifyAlert(v),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                      title: const Text('生活提醒', style: TextStyle(fontSize: 14)),
                      subtitle: Text('约定、纪念日、到点提醒', style: TextStyle(fontSize: 11, color: xi.muted)),
                      value: p.notifyRemind,
                      onChanged: (v) => p.setNotifyRemind(v),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('自己的音效', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.chat_bubble_outline, size: 16)),
                      title: '新消息',
                      subtitle: '柔和三音轻铃',
                      trailingText: '试听',
                      onTap: () => _try('msg', '新消息'),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.front_hand_outlined, size: 16)),
                      title: '需要你点头',
                      subtitle: '木质轻敲两下',
                      trailingText: '试听',
                      onTap: () => _try('approval', '需要你点头'),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    TideListTile(
                      leading: TideIconCircle(child: Icon(Icons.alarm_rounded, size: 16)),
                      title: '生活提醒',
                      subtitle: '潮汐铃',
                      trailingText: '试听',
                      onTap: () => _try('remind', '生活提醒'),
                    ),
                  ],
                ),
              ),
              TideSectionTitle('免打扰', padding: const EdgeInsets.fromLTRB(8, 12, 8, 6)),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    TideListTile(
                      leading: TideIconCircle(
                          child: Icon(Icons.do_not_disturb_on_outlined,
                              size: 16, color: xi.primary)),
                      title: '免打扰时段',
                      subtitle: '这段时间不弹新消息和生活提醒',
                      trailing: Switch(
                        value: p.dndOn,
                        onChanged: (v) {
                          p.setDndOn(v);
                          setState(() {});
                        },
                      ),
                      onTap: () => p.setDndOn(!p.dndOn),
                    ),
                    Divider(height: 1, color: xi.line, indent: 58, endIndent: 14),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                      child: Row(
                        children: [
                          Text('从', style: TextStyle(fontSize: 13, color: xi.text)),
                          const SizedBox(width: 8),
                          DropdownButton<int>(
                            value: p.dndStart,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (var h = 0; h < 24; h++)
                                DropdownMenuItem(
                                    value: h,
                                    child: Text('${h.toString().padLeft(2, '0')}:00',
                                        style: const TextStyle(fontSize: 12))),
                            ],
                            onChanged: (v) => p.setDndStart(v ?? 23),
                          ),
                          const SizedBox(width: 12),
                          Text('到', style: TextStyle(fontSize: 13, color: xi.text)),
                          const SizedBox(width: 8),
                          DropdownButton<int>(
                            value: p.dndEnd,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (var h = 0; h < 24; h++)
                                DropdownMenuItem(
                                    value: h,
                                    child: Text('${h.toString().padLeft(2, '0')}:00',
                                        style: const TextStyle(fontSize: 12))),
                            ],
                            onChanged: (v) => p.setDndEnd(v ?? 7),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('这些音效都是自己做的，全部走本机通知渠道，不联网。',
                    style: TextStyle(fontSize: 12, color: xi.muted)),
              ),
            ],
          );
        },
      ),
    ));
  }
}
