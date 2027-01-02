import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/design/xicore_design.dart';
import 'package:xi_chat/theme/tokens.dart';

Widget _app(Widget child, {bool dark = true, double keyboard = 0}) =>
    MaterialApp(
      theme: xiTheme(dark),
      home: MediaQuery(
        data: MediaQueryData(
            size: const Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: keyboard),
            padding: const EdgeInsets.only(bottom: 24)),
        child: Scaffold(body: XiAuroraBackground(child: child)),
      ),
    );

void main() {
  testWidgets('共用组件深色渲染：底栏红点/列表行/分段/状态胶囊', (t) async {
    var nav = 0;
    await t.pumpWidget(_app(Column(children: [
      const XiPageTitle(title: '我的'),
      const XiStatusPill('已连接', tone: XiTone.ok, actionLabel: '刷新'),
      const XiSearchField(hint: '搜聊天…'),
      XiSegmented<int>(
          options: const [(0, '标准'), (1, '简单')], value: 0, onChanged: (_) {}),
      const XiGroupCard(
          child: XiListRow(
              icon: Icons.people_outline,
              title: '全部角色',
              subtitle: '管理和切换你的角色',
              value: '2 个')),
      XiPrimaryButton(label: '开始', onTap: () {}),
      XiBottomNav(
          index: nav, badges: const [3, 0, 0], onChanged: (i) => nav = i),
    ])));
    expect(find.text('全部角色'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await t.tap(find.text('动态'));
    expect(nav, 1);
    expect(t.takeException(), isNull);
  });

  testWidgets('聊天输入栏：发送键在栏内、键盘弹起贴上沿', (t) async {
    final c = TextEditingController(text: '明天陪我复习化学');
    var sent = 0;
    Widget bar() => XiChatComposer(
        bar: XiChatInputBar(
            controller: c,
            canSend: true,
            onSend: () => sent++,
            onVoiceToggle: () {},
            onEmoji: () {},
            onAttach: () {}));
    // 推荐用法：resize 关 + bottomNavigationBar 放 XiChatComposer
    Widget page() => MaterialApp(
        theme: xiTheme(true),
        home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: const XiAuroraBackground(child: SizedBox.expand()),
            bottomNavigationBar: bar()));
    await t.pumpWidget(page());
    expect(find.byIcon(Icons.mic_none_outlined), findsOneWidget);
    expect(find.byIcon(Icons.emoji_emotions_outlined), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
    await t.tap(find.byIcon(Icons.arrow_upward));
    expect(sent, 1);
    final before = t.getBottomLeft(find.byType(XiChatInputBar)).dy;
    // 键盘弹起 300：输入栏底边应上移约 300-安全区，不跳不白边
    t.view.viewInsets = FakeViewPadding(bottom: 300 * t.view.devicePixelRatio);
    addTearDown(t.view.reset);
    await t.pumpWidget(page());
    final after = t.getBottomLeft(find.byType(XiChatInputBar)).dy;
    expect(before - after, closeTo(300, 2)); // 贴键盘上沿上移键盘高
    expect(t.takeException(), isNull);
  });

  testWidgets('浅色主题组件不崩、字可见', (t) async {
    final c = TextEditingController();
    await t.pumpWidget(_app(
        Column(children: [
          const XiPageTitle(title: '设置'),
          const XiGroupCard(
              child: XiListRow(
                  icon: Icons.palette_outlined, title: '外观', value: '浅色')),
          XiChatInputBar(controller: c, canSend: false, onSend: () {}),
          const XiBottomNav(index: 2),
        ]),
        dark: false));
    expect(find.text('外观'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('菜单：高级折叠、危险沉底隔离', (t) async {
    var tapped = '';
    await t.pumpWidget(_app(SingleChildScrollView(
        child: XiMenuList(actions: [
      XiMenuAction(
          icon: Icons.delete_outline,
          label: '删除聊天',
          danger: true,
          onTap: () => tapped = 'del'),
      XiMenuAction(
          icon: Icons.verified_user_outlined,
          label: '权限',
          onTap: () => tapped = 'perm'),
      XiMenuAction(
          icon: Icons.tune_outlined,
          label: '先出方案',
          advanced: true,
          onTap: () => tapped = 'plan'),
    ]))));
    // 危险项在常用项下方、高级项默认折叠不可见
    expect(t.getTopLeft(find.text('删除聊天')).dy,
        greaterThan(t.getTopLeft(find.text('权限')).dy));
    expect(find.text('先出方案'), findsNothing);
    await t.tap(find.text('高级功能'));
    await t.pumpAndSettle();
    expect(find.text('先出方案'), findsOneWidget);
    await t.tap(find.text('权限'));
    expect(tapped, 'perm');
  });
}
