import 'package:flutter/material.dart';
import 'xicore_design.dart';

TextStyle _t(double s, FontWeight w, [Color c = XiC.ink]) =>
    TextStyle(fontSize: s, fontWeight: w, color: c, height: 1.35);

Widget _page(Widget body, {int nav = 0, bool showNav = true}) => Scaffold(
      backgroundColor: Colors.transparent,
      body: XiBackground(child: SafeArea(bottom: false, child: body)),
      bottomNavigationBar: showNav ? XiBottomNav(index: nav) : null,
    );

class XiMessagesSample extends StatelessWidget {
  const XiMessagesSample({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        const XiHeader(title: 'XiCore', subtitle: '陪你说说话，也帮你把事办了',
            actions: [XiIconButton(Icons.add_rounded, dark: true)]),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 22, 0),
          child: Container(
            height: 50, padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: xiGlass(radius: 999),
            child: Row(children: [
              const Icon(Icons.search_rounded, size: 20, color: XiC.ink3),
              const SizedBox(width: 10),
              Text('搜索角色与聊天', style: _t(14, FontWeight.w500, XiC.ink3)),
            ]),
          ),
        ),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 12), children: [
          // 当前角色主卡
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0xFF10273F), Color(0xFF1E4468)]),
              borderRadius: BorderRadius.circular(32),
              boxShadow: [BoxShadow(color: XiC.navy.withValues(alpha: .16), blurRadius: 30, offset: const Offset(0, 10))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const XiAvatar('温', size: 56, online: true),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('温柔陪伴', style: _t(19, FontWeight.w600, Colors.white)),
                  const SizedBox(height: 2),
                  Text('DeepSeek V4.1 Flash', style: _t(12.5, FontWeight.w500, const Color(0xBFD9E8FF))),
                ])),
                const XiPill('切换', icon: Icons.swap_horiz_rounded),
              ]),
              const SizedBox(height: 18),
              Text('“今天也辛苦了，先歇一会儿，我陪你把剩下的事慢慢理。”',
                  style: _t(14.5, FontWeight.w500, const Color(0xE6FFFFFF))),
            ]),
          ),
          const SizedBox(height: 22),
          Row(children: [
            Text('最近聊天', style: _t(16, FontWeight.w600)),
            const Spacer(),
            const XiPill('全部', active: true),
            const SizedBox(width: 8),
            const XiPill('未读 2'),
          ]),
          const SizedBox(height: 12),
          _chatRow('温', '温柔陪伴', '好，那我先把明天的计划列出来', '20:41', badge: '2', online: true),
          _chatRow('学', '学习搭子', '这道题我们一步一步来', '19:26',
              colors: const [Color(0xFF4B5878), Color(0xFF7C8AA8)]),
          _chatRow('靠', '靠谱助手', '文件已经整理好了', '昨天',
              colors: const [Color(0xFF2F6B62), Color(0xFF5E9A8E)]),
        ])),
      ]));

  Widget _chatRow(String a, String name, String msg, String time,
          {String? badge, bool online = false, List<Color>? colors}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: XiCard(
          padding: const EdgeInsets.all(16), radius: 26,
          child: Row(children: [
            XiAvatar(a, size: 50, online: online, colors: colors ?? const [Color(0xFF1D3E63), Color(0xFF4A729E)]),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: _t(15.5, FontWeight.w600)),
              const SizedBox(height: 3),
              Text(msg, maxLines: 1, overflow: TextOverflow.ellipsis, style: _t(13, FontWeight.w500, XiC.ink2)),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(time, style: _t(11.5, FontWeight.w600, XiC.ink3)),
              const SizedBox(height: 6),
              if (badge != null)
                Container(width: 20, height: 20, alignment: Alignment.center,
                    decoration: const BoxDecoration(color: XiC.navy, shape: BoxShape.circle),
                    child: Text(badge, style: _t(11, FontWeight.w600, Colors.white)))
              else
                const SizedBox(height: 20),
            ]),
          ]),
        ),
      );
}

class XiChatSample extends StatelessWidget {
  const XiChatSample({super.key});
  @override
  Widget build(BuildContext context) => _page(
        Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: XiFloatingGlass(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Row(children: [
                  const Icon(Icons.arrow_back_ios_new_rounded, size: 19, color: XiC.ink),
                  const SizedBox(width: 8),
                  const XiAvatar('温', size: 40, online: true),
                  const SizedBox(width: 11),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('温柔陪伴', style: _t(15.5, FontWeight.w600)),
                    Text('在线 · DeepSeek V4.1 Flash', style: _t(11.5, FontWeight.w600, XiC.mint)),
                  ])),
                  const XiIconButton(Icons.call_rounded),
                  const XiIconButton(Icons.more_horiz_rounded),
                ]),
              ),
            ),
          ),
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 12), children: [
            Center(child: XiPill('今天 20:41')),
            const SizedBox(height: 18),
            _bubble('哥，今天折腾一天了，累不累？', mine: false),
            _bubble('有点，应用基础好多不行', mine: true),
            _bubble('那咱们一项一项来，我陪你查，你只管告诉我哪里不对。', mine: false),
            const SizedBox(height: 6),
            // 帮忙做事过程卡
            XiCard(padding: const EdgeInsets.all(16), radius: 26, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 34, height: 34, decoration: const BoxDecoration(color: Color(0xFFEAF0F6), shape: BoxShape.circle),
                      child: const Icon(Icons.auto_awesome_rounded, size: 18, color: XiC.navy)),
                  const SizedBox(width: 10),
                  Text('正在帮你检查', style: _t(14, FontWeight.w600)),
                  const Spacer(),
                  const XiPill('进行中', active: true),
                ]),
                const SizedBox(height: 12),
                _step('模型真实名称', true),
                _step('引擎状态', true),
                _step('全局界面', false),
              ])),
            const SizedBox(height: 14),
            Row(children: [
              const XiAvatar('温', size: 30, online: true),
              const SizedBox(width: 9),
              Container(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: xiGlass(radius: 22),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    for (final a in [.35, .65, 1.0]) ...[
                      Container(width: 7, height: 7, decoration: BoxDecoration(
                          color: XiC.navy.withValues(alpha: a), shape: BoxShape.circle)),
                      const SizedBox(width: 5),
                    ],
                  ])),
            ]),
          ])),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
            child: XiFloatingGlass(child: Padding(
              padding: const EdgeInsets.all(7),
              child: Row(children: [
                const XiIconButton(Icons.mic_none_rounded),
                Expanded(child: Padding(padding: const EdgeInsets.only(left: 12),
                    child: Text('说点什么…', style: _t(14.5, FontWeight.w500, XiC.ink3)))),
                const XiIconButton(Icons.sentiment_satisfied_alt_rounded),
                const XiIconButton(Icons.add_rounded),
                const SizedBox(width: 6),
                Container(width: 44, height: 44, decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [Color(0xFF142E4D), Color(0xFF2C5A8A)]), shape: BoxShape.circle),
                    child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 21)),
              ]),
            )),
          ),
        ]),
        showNav: false,
      );

  Widget _step(String s, bool done) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              size: 18, color: done ? XiC.mint : XiC.ink3),
          const SizedBox(width: 9),
          Text(s, style: _t(13, FontWeight.w600, done ? XiC.ink : XiC.ink2)),
        ]),
      );

  Widget _bubble(String s, {required bool mine}) => Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 272),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
          decoration: mine
              ? BoxDecoration(
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                      colors: [Color(0xFF142E4D), Color(0xFF2C5A8A)]),
                  borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(24), topRight: Radius.circular(24),
                      bottomLeft: Radius.circular(24), bottomRight: Radius.circular(8)),
                  boxShadow: [BoxShadow(color: XiC.navy.withValues(alpha: .18), blurRadius: 20, offset: const Offset(0, 8))],
                )
              : xiGlass(radius: 24),
          child: Text(s, style: _t(14.5, FontWeight.w500, mine ? Colors.white : XiC.ink)),
        ),
      );
}

class XiMomentsSample extends StatelessWidget {
  const XiMomentsSample({super.key});
  @override
  Widget build(BuildContext context) => _page(
        Column(children: [
          const XiHeader(title: '动态', subtitle: '角色的生活，也在这里',
              actions: [XiIconButton(Icons.edit_rounded, dark: true)]),
          Padding(padding: const EdgeInsets.fromLTRB(24, 10, 22, 0),
              child: Row(children: const [
                XiPill('全部', active: true), SizedBox(width: 8),
                XiPill('温柔陪伴'), SizedBox(width: 8), XiPill('学习搭子'),
              ])),
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 12), children: [
            _post('温', '温柔陪伴', '刚刚', '把今天的烦心事都收进抽屉里了。剩下的时间，陪你慢慢来。',
                liked: true),
            _post('学', '学习搭子', '1 小时前', '新整理了一份复习清单，明天我们从最难的那章开始。',
                colors: const [Color(0xFF4B5878), Color(0xFF7C8AA8)]),
          ])),
        ]),
        nav: 1,
      );

  Widget _post(String a, String name, String time, String text,
          {bool liked = false, List<Color>? colors}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: XiCard(padding: const EdgeInsets.all(18), radius: 30, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              XiAvatar(a, size: 46, online: true,
                  colors: colors ?? const [Color(0xFF1D3E63), Color(0xFF4A729E)]),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: _t(15, FontWeight.w600)),
                Text(time, style: _t(12, FontWeight.w500, XiC.ink3)),
              ])),
              const Icon(Icons.more_horiz_rounded, color: XiC.ink3),
            ]),
            const SizedBox(height: 14),
            Text(text, style: _t(14.5, FontWeight.w500)),
            const SizedBox(height: 14),
            Container(height: 150, decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                  colors: [Color(0xFFB9CFE4), Color(0xFFE4EEF5), Color(0xFFC4DDD6)]),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white, width: 1.5),
            ), child: const Center(child: Icon(Icons.waves_rounded, size: 42, color: Color(0x9916365E)))),
            const SizedBox(height: 14),
            Row(children: [
              XiPill(liked ? '已喜欢 12' : '喜欢 8', icon: Icons.favorite_rounded, active: liked),
              const SizedBox(width: 8),
              const XiPill('评论 3', icon: Icons.chat_bubble_outline_rounded),
              const Spacer(),
              const XiPill('分享', icon: Icons.ios_share_rounded),
            ]),
          ])),
      );
}

class XiMineSample extends StatelessWidget {
  const XiMineSample({super.key});
  @override
  Widget build(BuildContext context) => _page(
        Column(children: [
          const XiHeader(title: '我的', subtitle: '角色、模型与偏好',
              actions: [XiIconButton(Icons.settings_rounded)]),
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(24, 14, 24, 12), children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                    colors: [Color(0xFF0E2238), Color(0xFF1E4468)]),
                borderRadius: BorderRadius.circular(32),
                boxShadow: [BoxShadow(color: XiC.navy.withValues(alpha: .16), blurRadius: 30, offset: const Offset(0, 10))],
              ),
              child: Column(children: [
                Row(children: [
                  const XiAvatar('温', size: 60, online: true),
                  const SizedBox(width: 14),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('温柔陪伴', style: _t(20, FontWeight.w600, Colors.white)),
                    const SizedBox(height: 3),
                    Text('今天也在陪你 · 第 128 天', style: _t(12.5, FontWeight.w500, const Color(0xBFD9E8FF))),
                  ])),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white70),
                ]),
                const SizedBox(height: 18),
                Row(children: [
                  _stat('记忆', '246'), _stat('动态', '38'), _stat('聊天', '1,204'),
                ]),
              ]),
            ),
            const SizedBox(height: 16),
            XiCard(padding: const EdgeInsets.symmetric(vertical: 6), radius: 30, child: Column(children: [
              _row(Icons.people_outline_rounded, '全部角色', '3 个'),
              _row(Icons.psychology_outlined, '人设与记忆', '温柔陪伴'),
              _row(Icons.record_voice_over_outlined, '声音', '温柔版 A'),
            ])),
            const SizedBox(height: 14),
            XiCard(padding: const EdgeInsets.symmetric(vertical: 6), radius: 30, child: Column(children: [
              _row(Icons.hub_outlined, '模型', 'DeepSeek V4.1 Flash'),
              _row(Icons.memory_outlined, '本机引擎', '已就绪'),
              _row(Icons.palette_outlined, '外观', '液态玻璃'),
              _row(Icons.notifications_none_rounded, '通知', '声音 · 震动', last: true),
            ])),
          ])),
        ]),
        nav: 2,
      );

  Widget _stat(String k, String v) => Expanded(child: Column(children: [
        Text(v, style: _t(17, FontWeight.w600, Colors.white)),
        const SizedBox(height: 2),
        Text(k, style: _t(11.5, FontWeight.w600, const Color(0x99D9E8FF))),
      ]));

  Widget _row(IconData icon, String title, String value, {bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: XiC.line))),
        child: Row(children: [
          Container(width: 38, height: 38, decoration: const BoxDecoration(color: Color(0xFFEAF0F6), shape: BoxShape.circle),
              child: Icon(icon, size: 19, color: XiC.navy)),
          const SizedBox(width: 13),
          Expanded(child: Text(title, style: _t(14.5, FontWeight.w600))),
          Text(value, style: _t(12.5, FontWeight.w600, XiC.ink2)),
          const SizedBox(width: 4),
          const Icon(Icons.chevron_right_rounded, size: 19, color: XiC.ink3),
        ]),
      );
}
