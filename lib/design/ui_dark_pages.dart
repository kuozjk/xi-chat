import 'dart:ui';
import 'package:flutter/material.dart';

/// B 套：深色科技毛玻璃层叠。深海底 + 青蓝辉光 + 毛玻璃卡片层叠 + 胶囊。
class D {
  static const ink = Color(0xFFF2F7FC);
  static const sub = Color(0xFF9FB4C8);
  static const faint = Color(0xFF6E8299);
  static const glow = Color(0xFF3EC6E0);
  static const mint = Color(0xFF3ED6A5);
  static const hair = Color(0x1FFFFFFF);
}
TextStyle dt(double s, FontWeight w, [Color c = D.ink]) =>
    TextStyle(fontSize: s, fontWeight: w, color: c, height: 1.4, letterSpacing: .1);

class DBg extends StatelessWidget {
  final Widget child;
  const DBg({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        const RepaintBoundary(child: CustomPaint(painter: _P(), child: SizedBox.expand())),
        child,
      ]);
}
class _P extends CustomPainter {
  const _P();
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(r, Paint()..shader = const LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFF06121F), Color(0xFF0A1E33), Color(0xFF071826)]).createShader(r));
    void blob(double x, double y, double rad, Color col) {
      final rect = Rect.fromCircle(center: Offset(x * s.width, y * s.height), radius: rad);
      c.drawCircle(rect.center, rad, Paint()..shader =
          RadialGradient(colors: [col, col.withValues(alpha: 0)]).createShader(rect));
    }
    blob(.85, .05, s.width * .6, const Color(0x403EC6E0));
    blob(.05, .55, s.width * .5, const Color(0x2E2E7FA8));
    blob(.9, .95, s.width * .55, const Color(0x263ED6A5));
    for (var i = 0; i < 3; i++) {
      c.drawCircle(Offset(s.width * 1.05, -s.height * .02), s.width * (.3 + i * .15),
        Paint()..style = PaintingStyle.stroke..strokeWidth = 1
          ..color = D.glow.withValues(alpha: .16 - i * .04));
    }
  }
  @override
  bool shouldRepaint(covariant CustomPainter o) => false;
}

BoxDecoration dCard({double radius = 30}) => BoxDecoration(
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0x2EFFFFFF), Color(0x14FFFFFF)]),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x33FFFFFF), width: .8),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .25), blurRadius: 28, offset: const Offset(0, 12))],
    );

class DCapsule extends StatelessWidget {
  final String label; final IconData? icon; final bool active;
  const DCapsule(this.label, {super.key, this.icon, this.active = false});
  @override
  Widget build(BuildContext context) {
    final fg = active ? const Color(0xFF06202E) : D.sub;
    return Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: active ? D.glow : const Color(0x1FFFFFFF),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: active ? D.glow : const Color(0x2EFFFFFF))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
        Text(label, style: dt(12.5, FontWeight.w600, fg)),
      ]));
  }
}

class DAvatar extends StatelessWidget {
  final String text; final double size; final bool online; final List<Color> colors;
  const DAvatar(this.text, {super.key, this.size = 50, this.online = false,
      this.colors = const [Color(0xFF1E6E8C), Color(0xFF3EC6E0)]});
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        Container(width: size, height: size, alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle,
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
            border: Border.all(color: const Color(0x66FFFFFF), width: 1.2),
            boxShadow: [BoxShadow(color: colors.last.withValues(alpha: .35), blurRadius: 18, offset: const Offset(0, 6))]),
          child: Text(text, style: dt(size * .36, FontWeight.w600, Colors.white))),
        if (online) Positioned(right: 0, bottom: 1, child: Container(width: 12, height: 12,
          decoration: BoxDecoration(shape: BoxShape.circle, color: D.mint,
            border: Border.all(color: const Color(0xFF0A1E33), width: 2.5)))),
      ]);
}

class DBar extends StatelessWidget {
  final Widget child;
  const DBar({super.key, required this.child});
  @override
  Widget build(BuildContext context) => RepaintBoundary(child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(decoration: BoxDecoration(color: const Color(0x3816324E),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x33FFFFFF), width: .8),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .3), blurRadius: 30, offset: const Offset(0, 12))]),
            child: child))));
}

class DNav extends StatelessWidget {
  final int index;
  const DNav({super.key, this.index = 0});
  @override
  Widget build(BuildContext context) {
    const items = [(Icons.chat_bubble_outline_rounded, '消息'),
      (Icons.explore_outlined, '动态'), (Icons.person_outline_rounded, '我的')];
    return Padding(padding: const EdgeInsets.fromLTRB(26, 0, 26, 16),
      child: DBar(child: Padding(padding: const EdgeInsets.all(5),
        child: Row(children: [
          for (var i = 0; i < 3; i++) Expanded(child: Container(
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(color: i == index ? D.glow : Colors.transparent,
              borderRadius: BorderRadius.circular(999)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(items[i].$1, size: 19, color: i == index ? const Color(0xFF06202E) : D.faint),
              const SizedBox(height: 1),
              Text(items[i].$2, style: dt(10.5, FontWeight.w600, i == index ? const Color(0xFF06202E) : D.faint)),
            ]))),
        ]))));
  }
}

Widget _page(Widget body, {int nav = 0, bool showNav = true}) => Scaffold(
      backgroundColor: const Color(0xFF071826),
      body: DBg(child: SafeArea(bottom: false, child: body)),
      bottomNavigationBar: showNav ? DNav(index: nav) : null,
    );

Widget _title(String kicker, String title, Widget action) => Padding(
      padding: const EdgeInsets.fromLTRB(26, 20, 26, 0),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(kicker, style: dt(11, FontWeight.w600, D.glow).copyWith(letterSpacing: 2.2)),
          const SizedBox(height: 4),
          Text(title, style: dt(29, FontWeight.w600).copyWith(letterSpacing: -.4, height: 1.15)),
        ])),
        action,
      ]));

Widget _round(IconData icon, {bool glow = false}) => Container(width: 42, height: 42,
      decoration: BoxDecoration(shape: BoxShape.circle,
        color: glow ? D.glow : const Color(0x24FFFFFF),
        border: Border.all(color: const Color(0x33FFFFFF))),
      child: Icon(icon, size: 19, color: glow ? const Color(0xFF06202E) : D.ink));

class DarkMessages extends StatelessWidget {
  const DarkMessages({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        _title('XICORE · TIDE', '晚上好', _round(Icons.add_rounded, glow: true)),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 18, 22, 14), children: [
          Container(padding: const EdgeInsets.all(22), decoration: dCard(radius: 34),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const DAvatar('温', size: 54, online: true),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('温柔陪伴', style: dt(18, FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('DeepSeek V4.1 Flash · 在线', style: dt(12, FontWeight.w500, D.sub)),
                ])),
                const DCapsule('切换', icon: Icons.swap_horiz_rounded),
              ]),
              const SizedBox(height: 20),
              Text('今天也辛苦了。\n剩下的事，我陪你慢慢理。', style: dt(19, FontWeight.w500).copyWith(height: 1.45)),
              const SizedBox(height: 18),
              const Row(children: [
                DCapsule('继续聊天', icon: Icons.chat_bubble_outline_rounded, active: true),
                SizedBox(width: 8),
                DCapsule('记忆 246', icon: Icons.auto_awesome_outlined),
              ]),
            ])),
          const SizedBox(height: 14),
          Container(height: 48, padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: dCard(radius: 999),
            child: Row(children: [
              const Icon(Icons.search_rounded, size: 19, color: D.faint),
              const SizedBox(width: 10),
              Text('搜索角色与聊天', style: dt(13.5, FontWeight.w500, D.faint)),
            ])),
          const SizedBox(height: 22),
          Row(children: [
            Text('最近聊天', style: dt(15.5, FontWeight.w600)),
            const Spacer(),
            const DCapsule('全部', active: true),
            const SizedBox(width: 8),
            const DCapsule('未读 2'),
          ]),
          const SizedBox(height: 12),
          Container(decoration: dCard(radius: 30), child: Column(children: [
            _row('温', '温柔陪伴', '好，那我先把明天的计划列出来', '20:41', badge: '2', online: true),
            _row('学', '学习搭子', '这道题我们一步一步来', '19:26',
                colors: const [Color(0xFF3A4A7A), Color(0xFF6E8AC8)]),
            _row('靠', '靠谱助手', '文件已经整理好了', '昨天', last: true,
                colors: const [Color(0xFF1E6E5A), Color(0xFF3ED6A5)]),
          ])),
        ])),
      ]));
  Widget _row(String a, String name, String msg, String time,
          {String? badge, bool online = false, bool last = false, List<Color>? colors}) =>
      Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: D.hair))),
        child: Row(children: [
          DAvatar(a, size: 48, online: online, colors: colors ?? const [Color(0xFF1E6E8C), Color(0xFF3EC6E0)]),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: dt(15, FontWeight.w600)),
            const SizedBox(height: 2),
            Text(msg, maxLines: 1, overflow: TextOverflow.ellipsis, style: dt(12.5, FontWeight.w500, D.sub)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(time, style: dt(11, FontWeight.w600, D.faint)),
            const SizedBox(height: 5),
            if (badge != null)
              Container(width: 19, height: 19, alignment: Alignment.center,
                decoration: const BoxDecoration(color: D.glow, shape: BoxShape.circle),
                child: Text(badge, style: dt(10.5, FontWeight.w600, const Color(0xFF06202E))))
            else const SizedBox(height: 19),
          ]),
        ]));
}

class DarkChat extends StatelessWidget {
  const DarkChat({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: DBar(child: Padding(padding: const EdgeInsets.fromLTRB(12, 7, 7, 7),
            child: Row(children: [
              const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: D.ink),
              const SizedBox(width: 10),
              const DAvatar('温', size: 38, online: true),
              const SizedBox(width: 11),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('温柔陪伴', style: dt(15, FontWeight.w600)),
                Text('在线 · DeepSeek V4.1 Flash', style: dt(11, FontWeight.w600, D.mint)),
              ])),
              _round(Icons.call_outlined),
              const SizedBox(width: 7),
              _round(Icons.more_horiz_rounded),
            ])))),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 22, 22, 12), children: [
          const Center(child: DCapsule('今天 20:41')),
          const SizedBox(height: 20),
          _b('哥，今天折腾一天了，累不累？', false),
          _b('有点，应用基础好多不行', true),
          _b('那咱们一项一项来，我陪你查，你只管告诉我哪里不对。', false),
          const SizedBox(height: 4),
          Container(padding: const EdgeInsets.all(18), decoration: dCard(radius: 28),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 34, height: 34,
                  decoration: const BoxDecoration(color: Color(0x263EC6E0), shape: BoxShape.circle),
                  child: const Icon(Icons.auto_awesome_outlined, size: 17, color: D.glow)),
                const SizedBox(width: 10),
                Text('正在帮你检查', style: dt(13.5, FontWeight.w600)),
                const Spacer(),
                const DCapsule('进行中', active: true),
              ]),
              const SizedBox(height: 14),
              _step('模型真实名称', true), _step('引擎状态', true), _step('全局界面', false),
            ])),
          const SizedBox(height: 16),
          Row(children: [
            const DAvatar('温', size: 28, online: true),
            const SizedBox(width: 9),
            Container(padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              decoration: dCard(radius: 999),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (final a in [.3, .6, 1.0]) ...[
                  Container(width: 6.5, height: 6.5, decoration: BoxDecoration(
                    color: D.glow.withValues(alpha: a), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                ],
              ])),
          ]),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
          child: DBar(child: Padding(padding: const EdgeInsets.all(6),
            child: Row(children: [
              _round(Icons.mic_none_rounded),
              Expanded(child: Padding(padding: const EdgeInsets.only(left: 12),
                child: Text('说点什么…', style: dt(14, FontWeight.w500, D.faint)))),
              _round(Icons.sentiment_satisfied_alt_rounded),
              const SizedBox(width: 6),
              _round(Icons.add_rounded),
              const SizedBox(width: 6),
              Container(width: 42, height: 42, decoration: const BoxDecoration(
                shape: BoxShape.circle, color: D.glow),
                child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF06202E), size: 20)),
            ])))),
      ]), showNav: false);
  Widget _step(String s, bool done) => Padding(padding: const EdgeInsets.only(bottom: 9),
    child: Row(children: [
      Icon(done ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
          size: 17, color: done ? D.mint : D.faint),
      const SizedBox(width: 9),
      Text(s, style: dt(12.5, FontWeight.w600, done ? D.ink : D.sub)),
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
                  gradient: const LinearGradient(colors: [Color(0xFF1E6E8C), Color(0xFF2FA8C8)]),
                  boxShadow: [BoxShadow(color: D.glow.withValues(alpha: .25), blurRadius: 20, offset: const Offset(0, 8))])
              : dCard(radius: 24),
          child: Text(s, style: dt(14, FontWeight.w500))));
}

class DarkMoments extends StatelessWidget {
  const DarkMoments({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        _title('MOMENTS', '动态', _round(Icons.edit_outlined, glow: true)),
        Padding(padding: const EdgeInsets.fromLTRB(26, 16, 22, 0),
          child: const Row(children: [
            DCapsule('全部', active: true), SizedBox(width: 8),
            DCapsule('温柔陪伴'), SizedBox(width: 8), DCapsule('学习搭子'),
          ])),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 16, 22, 14), children: [
          _post('温', '温柔陪伴', '刚刚', '把今天的烦心事都收进抽屉里了。剩下的时间，陪你慢慢来。', liked: true),
          _post('学', '学习搭子', '1 小时前', '新整理了一份复习清单，明天我们从最难的那章开始。',
              colors: const [Color(0xFF3A4A7A), Color(0xFF6E8AC8)]),
        ])),
      ]), nav: 1);
  Widget _post(String a, String name, String time, String text,
          {bool liked = false, List<Color>? colors}) =>
      Padding(padding: const EdgeInsets.only(bottom: 14),
        child: Container(padding: const EdgeInsets.all(20), decoration: dCard(radius: 32),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              DAvatar(a, size: 44, online: true, colors: colors ?? const [Color(0xFF1E6E8C), Color(0xFF3EC6E0)]),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: dt(14.5, FontWeight.w600)),
                Text(time, style: dt(11.5, FontWeight.w500, D.faint)),
              ])),
              const Icon(Icons.more_horiz_rounded, size: 20, color: D.faint),
            ]),
            const SizedBox(height: 14),
            Text(text, style: dt(14, FontWeight.w500).copyWith(height: 1.55)),
            const SizedBox(height: 14),
            ClipRRect(borderRadius: BorderRadius.circular(24),
              child: CustomPaint(painter: _Art(), child: const SizedBox(height: 148, width: double.infinity))),
            const SizedBox(height: 14),
            Row(children: [
              DCapsule(liked ? '已喜欢 12' : '喜欢 8', icon: Icons.favorite_rounded, active: liked),
              const SizedBox(width: 8),
              const DCapsule('评论 3', icon: Icons.chat_bubble_outline_rounded),
              const Spacer(),
              const DCapsule('分享', icon: Icons.ios_share_rounded),
            ]),
          ])));
}
class _Art extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.drawRect(r, Paint()..shader = const LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFF123A5E), Color(0xFF1E6E8C), Color(0xFF1E5A4E)]).createShader(r));
    c.drawCircle(Offset(s.width * .78, s.height * .3), 34, Paint()..color = const Color(0x403EC6E0));
    for (var i = 0; i < 4; i++) {
      final p = Path()..moveTo(0, s.height * (.55 + i * .13));
      for (var x = 0.0; x <= s.width; x += 8) {
        p.lineTo(x, s.height * (.55 + i * .13) + 7 * ((x / 46 + i) % 2 < 1 ? -1 : 1) * (1 - (x / s.width - .5).abs()));
      }
      c.drawPath(p, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6
        ..color = D.glow.withValues(alpha: .5 - i * .1));
    }
  }
  @override
  bool shouldRepaint(covariant CustomPainter o) => false;
}

class DarkMine extends StatelessWidget {
  const DarkMine({super.key});
  @override
  Widget build(BuildContext context) => _page(Column(children: [
        _title('PROFILE', '我的', _round(Icons.settings_outlined)),
        Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(22, 18, 22, 14), children: [
          Container(padding: const EdgeInsets.all(22), decoration: dCard(radius: 34),
            child: Column(children: [
              Row(children: [
                const DAvatar('温', size: 58, online: true),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('温柔陪伴', style: dt(19, FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('今天也在陪你 · 第 128 天', style: dt(12, FontWeight.w500, D.sub)),
                ])),
                const Icon(Icons.chevron_right_rounded, color: D.faint, size: 20),
              ]),
              const SizedBox(height: 18),
              const Row(children: [
                DCapsule('记忆 246'), SizedBox(width: 8),
                DCapsule('动态 38'), SizedBox(width: 8),
                DCapsule('聊天 1,204'),
              ]),
            ])),
          const SizedBox(height: 14),
          Container(decoration: dCard(radius: 30), child: Column(children: [
            _row(Icons.people_outline_rounded, '全部角色', '3 个'),
            _row(Icons.psychology_outlined, '人设与记忆', '温柔陪伴'),
            _row(Icons.record_voice_over_outlined, '声音', '温柔版 A', last: true),
          ])),
          const SizedBox(height: 14),
          Container(decoration: dCard(radius: 30), child: Column(children: [
            _row(Icons.hub_outlined, '模型', 'DeepSeek V4.1 Flash'),
            _row(Icons.memory_outlined, '本机引擎', '已就绪'),
            _row(Icons.palette_outlined, '外观', '深色玻璃'),
            _row(Icons.notifications_none_rounded, '通知', '声音 · 震动', last: true),
          ])),
        ])),
      ]), nav: 2);
  Widget _row(IconData icon, String title, String value, {bool last = false}) =>
      Container(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: D.hair))),
        child: Row(children: [
          Container(width: 37, height: 37,
            decoration: const BoxDecoration(color: Color(0x263EC6E0), shape: BoxShape.circle),
            child: Icon(icon, size: 18, color: D.glow)),
          const SizedBox(width: 13),
          Expanded(child: Text(title, style: dt(14, FontWeight.w600))),
          Text(value, style: dt(12, FontWeight.w500, D.sub)),
          const SizedBox(width: 3),
          const Icon(Icons.chevron_right_rounded, size: 18, color: D.faint),
        ]));
}
