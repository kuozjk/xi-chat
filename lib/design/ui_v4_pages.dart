import 'package:flutter/material.dart';
import 'xicore_v4.dart';

Widget _page(Widget body, {int nav = 0, bool showNav = true}) => Scaffold(
      backgroundColor: const Color(0xFFF2F5F7),
      body: V4Bg(child: SafeArea(bottom: false, child: body)),
      bottomNavigationBar: showNav ? V4Nav(index: nav) : null,
    );

class V4Messages extends StatelessWidget {
  const V4Messages({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        const V4Title(kicker: 'XICORE · TIDE', title: '晚上好',
            action: V4RoundBtn(Icons.add_rounded, dark: true)),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 18, 22, 14), children: [
          // hero character card
          Container(padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(34),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF0B2440), Color(0xFF17456E), Color(0xFF1E6E8C)]),
              boxShadow: [BoxShadow(color: V4.navy.withValues(alpha: .18), blurRadius: 32, offset: const Offset(0, 14))]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const V4Avatar('温', size: 54, online: true),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('温柔陪伴', style: vt(18, FontWeight.w600, Colors.white)),
                  const SizedBox(height: 2),
                  Text('DeepSeek V4.1 Flash · 在线', style: vt(12, FontWeight.w500, const Color(0xBFD9E8FF))),
                ])),
                const V4Capsule('切换', icon: Icons.swap_horiz_rounded, onDark: true),
              ]),
              const SizedBox(height: 20),
              Text('今天也辛苦了。\n剩下的事，我陪你慢慢理。',
                  style: vt(19, FontWeight.w500, Colors.white).copyWith(height: 1.45)),
              const SizedBox(height: 18),
              const Row(children: [
                V4Capsule('继续聊天', icon: Icons.chat_bubble_outline_rounded, onDark: true),
                SizedBox(width: 8),
                V4Capsule('记忆 246', icon: Icons.auto_awesome_outlined, onDark: true),
              ]),
            ])),
          const SizedBox(height: 14),
          Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: v4Card(radius: 999),
            child: Row(children: [
              const Icon(Icons.search_rounded, size: 19, color: V4.faint),
              const SizedBox(width: 10),
              Text('搜索角色与聊天', style: vt(13.5, FontWeight.w500, V4.faint)),
            ])),
          const SizedBox(height: 22),
          Row(children: [
            Text('最近聊天', style: vt(15.5, FontWeight.w600)),
            const Spacer(),
            const V4Capsule('全部', active: true),
            const SizedBox(width: 8),
            const V4Capsule('未读 2'),
          ]),
          const SizedBox(height: 12),
          Container(decoration: v4Card(radius: 30), child: Column(children: [
            _row('温', '温柔陪伴', '好，那我先把明天的计划列出来', '20:41', badge: '2', online: true),
            _row('学', '学习搭子', '这道题我们一步一步来', '19:26',
                colors: const [Color(0xFF46536E), Color(0xFF71809E)]),
            _row('靠', '靠谱助手', '文件已经整理好了', '昨天', last: true,
                colors: const [Color(0xFF25685A), Color(0xFF4E9382)]),
          ])),
        ])),
      ]));

  Widget _row(String a, String name, String msg, String time,
          {String? badge, bool online = false, bool last = false, List<Color>? colors}) =>
      Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: V4.hair))),
        child: Row(children: [
          V4Avatar(a, size: 48, online: online, colors: colors ?? const [Color(0xFF16365E), Color(0xFF2E7FA8)]),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: vt(15, FontWeight.w600)),
            const SizedBox(height: 2),
            Text(msg, maxLines: 1, overflow: TextOverflow.ellipsis, style: vt(12.5, FontWeight.w500, V4.sub)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(time, style: vt(11, FontWeight.w600, V4.faint)),
            const SizedBox(height: 5),
            if (badge != null)
              Container(width: 19, height: 19, alignment: Alignment.center,
                decoration: const BoxDecoration(color: V4.tide, shape: BoxShape.circle),
                child: Text(badge, style: vt(10.5, FontWeight.w600, Colors.white)))
            else const SizedBox(height: 19),
          ]),
        ]));
}

class V4Chat extends StatelessWidget {
  const V4Chat({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: V4GlassBar(child: Padding(padding: const EdgeInsets.fromLTRB(12, 7, 7, 7),
            child: Row(children: [
              const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: V4.ink),
              const SizedBox(width: 10),
              const V4Avatar('温', size: 38, online: true),
              const SizedBox(width: 11),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('温柔陪伴', style: vt(15, FontWeight.w600)),
                Text('在线 · DeepSeek V4.1 Flash', style: vt(11, FontWeight.w600, V4.mint)),
              ])),
              const V4RoundBtn(Icons.call_outlined),
              const SizedBox(width: 7),
              const V4RoundBtn(Icons.more_horiz_rounded),
            ])))),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 22, 22, 12), children: [
          const Center(child: V4Capsule('今天 20:41')),
          const SizedBox(height: 20),
          _b('哥，今天折腾一天了，累不累？', false),
          _b('有点，应用基础好多不行', true),
          _b('那咱们一项一项来，我陪你查，你只管告诉我哪里不对。', false),
          const SizedBox(height: 4),
          Container(padding: const EdgeInsets.all(18), decoration: v4Card(radius: 28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 34, height: 34,
                  decoration: const BoxDecoration(color: Color(0xFFE7F0F5), shape: BoxShape.circle),
                  child: const Icon(Icons.auto_awesome_outlined, size: 17, color: V4.tide)),
                const SizedBox(width: 10),
                Text('正在帮你检查', style: vt(13.5, FontWeight.w600)),
                const Spacer(),
                const V4Capsule('进行中', active: true),
              ]),
              const SizedBox(height: 14),
              _step('模型真实名称', true), _step('引擎状态', true), _step('全局界面', false),
            ])),
          const SizedBox(height: 16),
          Row(children: [
            const V4Avatar('温', size: 28, online: true),
            const SizedBox(width: 9),
            Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              decoration: v4Card(radius: 999),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final a in [.3, .6, 1.0]) ...[
                  Container(width: 6.5, height: 6.5, decoration: BoxDecoration(
                    color: V4.tide.withValues(alpha: a), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                ],
              ])),
          ]),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
          child: V4GlassBar(child: Padding(padding: const EdgeInsets.all(6),
            child: Row(children: [
              const V4RoundBtn(Icons.mic_none_rounded),
              Expanded(child: Padding(padding: const EdgeInsets.only(left: 12),
                child: Text('说点什么…', style: vt(14, FontWeight.w500, V4.faint)))),
              const V4RoundBtn(Icons.sentiment_satisfied_alt_rounded),
              const SizedBox(width: 6),
              const V4RoundBtn(Icons.add_rounded),
              const SizedBox(width: 6),
              Container(width: 42, height: 42, decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [Color(0xFF0E2A47), Color(0xFF1E6E8C)])),
                child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 20)),
            ])))),
      ]), showNav: false);

  Widget _step(String s, bool done) => Padding(padding: const EdgeInsets.only(bottom: 9),
    child: Row(children: [
      Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
          size: 17, color: done ? V4.mint : V4.faint),
      const SizedBox(width: 9),
      Text(s, style: vt(12.5, FontWeight.w600, done ? V4.ink : V4.sub)),
    ]));

  Widget _b(String s, bool mine) => Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(constraints: const BoxConstraints(maxWidth: 268),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: mine
              ? BoxDecoration(borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(24), topRight: Radius.circular(24),
                    bottomLeft: Radius.circular(24), bottomRight: Radius.circular(7)),
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                    colors: [Color(0xFF0E2A47), Color(0xFF1E5A7E)]))
              : v4Card(radius: 24),
          child: Text(s, style: vt(14, FontWeight.w500, mine ? Colors.white : V4.ink))));
}

class V4Moments extends StatelessWidget {
  const V4Moments({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        const V4Title(kicker: 'MOMENTS', title: '动态',
            action: V4RoundBtn(Icons.edit_outlined, dark: true)),
        Padding(padding: const EdgeInsets.fromLTRB(26, 16, 22, 0),
          child: const Row(children: [
            V4Capsule('全部', active: true), SizedBox(width: 8),
            V4Capsule('温柔陪伴'), SizedBox(width: 8), V4Capsule('学习搭子'),
          ])),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 16, 22, 14), children: [
          _post('温', '温柔陪伴', '刚刚', '把今天的烦心事都收进抽屉里了。剩下的时间，陪你慢慢来。', liked: true),
          _post('学', '学习搭子', '1 小时前', '新整理了一份复习清单，明天我们从最难的那章开始。',
              colors: const [Color(0xFF46536E), Color(0xFF71809E)]),
        ])),
      ]), nav: 1);

  Widget _post(String a, String name, String time, String text,
          {bool liked = false, List<Color>? colors}) =>
      Padding(padding: const EdgeInsets.only(bottom: 14),
        child: Container(padding: const EdgeInsets.all(20), decoration: v4Card(radius: 32),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              V4Avatar(a, size: 44, online: true,
                  colors: colors ?? const [Color(0xFF16365E), Color(0xFF2E7FA8)]),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: vt(14.5, FontWeight.w600)),
                Text(time, style: vt(11.5, FontWeight.w500, V4.faint)),
              ])),
              const Icon(Icons.more_horiz_rounded, size: 20, color: V4.faint),
            ]),
            const SizedBox(height: 14),
            Text(text, style: vt(14, FontWeight.w500).copyWith(height: 1.55)),
            const SizedBox(height: 14),
            ClipRRect(borderRadius: BorderRadius.circular(24),
              child: CustomPaint(painter: _Art(), child: const SizedBox(height: 148, width: double.infinity))),
            const SizedBox(height: 14),
            Row(children: [
              V4Capsule(liked ? '已喜欢 12' : '喜欢 8', icon: Icons.favorite_rounded, active: liked),
              const SizedBox(width: 8),
              const V4Capsule('评论 3', icon: Icons.chat_bubble_outline_rounded),
              const Spacer(),
              const V4Capsule('分享', icon: Icons.ios_share_rounded),
            ]),
          ])));
}

class _Art extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(r, Paint()..shader = const LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFFA9C6DE), Color(0xFFDCE9F0), Color(0xFFB7D8CC)]).createShader(r));
    c.drawCircle(Offset(s.width * .78, s.height * .3), 34,
        Paint()..color = const Color(0x66FFFFFF));
    for (var i = 0; i < 4; i++) {
      final p = Path()..moveTo(0, s.height * (.55 + i * .13));
      for (var x = 0.0; x <= s.width; x += 8) {
        p.lineTo(x, s.height * (.55 + i * .13) + 7 * ((x / 46 + i) % 2 < 1 ? -1 : 1) * (1 - (x / s.width - .5).abs()));
      }
      c.drawPath(p, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6
        ..color = const Color(0xFF16365E).withValues(alpha: .28 - i * .05));
    }
  }
  @override
  bool shouldRepaint(covariant CustomPainter o) => false;
}

class V4Mine extends StatelessWidget {
  const V4Mine({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        const V4Title(kicker: 'PROFILE', title: '我的',
            action: V4RoundBtn(Icons.settings_outlined)),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 18, 22, 14), children: [
          Container(padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(34),
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF0B2440), Color(0xFF17456E), Color(0xFF1E6E8C)]),
              boxShadow: [BoxShadow(color: V4.navy.withValues(alpha: .18), blurRadius: 32, offset: const Offset(0, 14))]),
            child: Column(children: [
              Row(children: [
                const V4Avatar('温', size: 58, online: true),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('温柔陪伴', style: vt(19, FontWeight.w600, Colors.white)),
                  const SizedBox(height: 2),
                  Text('今天也在陪你 · 第 128 天', style: vt(12, FontWeight.w500, const Color(0xBFD9E8FF))),
                ])),
                const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 20),
              ]),
              const SizedBox(height: 18),
              const Row(children: [
                V4Capsule('记忆 246', onDark: true), SizedBox(width: 8),
                V4Capsule('动态 38', onDark: true), SizedBox(width: 8),
                V4Capsule('聊天 1,204', onDark: true),
              ]),
            ])),
          const SizedBox(height: 14),
          Container(decoration: v4Card(radius: 30), child: Column(children: [
            _row(Icons.people_outline_rounded, '全部角色', '3 个'),
            _row(Icons.psychology_outlined, '人设与记忆', '温柔陪伴'),
            _row(Icons.record_voice_over_outlined, '声音', '温柔版 A', last: true),
          ])),
          const SizedBox(height: 14),
          Container(decoration: v4Card(radius: 30), child: Column(children: [
            _row(Icons.hub_outlined, '模型', 'DeepSeek V4.1 Flash'),
            _row(Icons.memory_outlined, '本机引擎', '已就绪'),
            _row(Icons.palette_outlined, '外观', '液态玻璃'),
            _row(Icons.notifications_none_rounded, '通知', '声音 · 震动', last: true),
          ])),
        ])),
      ]), nav: 2);

  Widget _row(IconData icon, String title, String value, {bool last = false}) =>
      Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: V4.hair))),
        child: Row(children: [
          Container(width: 37, height: 37,
            decoration: const BoxDecoration(color: Color(0xFFE7F0F5), shape: BoxShape.circle),
            child: Icon(icon, size: 18, color: V4.navy)),
          const SizedBox(width: 13),
          Expanded(child: Text(title, style: vt(14, FontWeight.w600))),
          Text(value, style: vt(12, FontWeight.w500, V4.sub)),
          const SizedBox(width: 3),
          const Icon(Icons.chevron_right_rounded, size: 18, color: V4.faint),
        ]));
}
