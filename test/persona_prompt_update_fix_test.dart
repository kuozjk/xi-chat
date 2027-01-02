import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/persona_page.dart';
import 'package:xi_chat/pages/role_model_ui.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';

/// 本批三项 + 更新弹窗：
/// 1 人设保存按钮巨大竖椭圆（primary Center 撑满 bottom bar 高）
/// 2 编辑资料页纯黑（裸 Scaffold 无 GlassRoot）
/// 8 顶部提示与标题重叠看不清（横幅半透明压标题 / SnackBar 口径）
/// + 更新弹窗溢出与测试通道旧版本（0.5.0+207）冒充最新发布。
void main() {
  void setView(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('改人设底栏：保存按钮定高，不撑成竖椭圆', (tester) async {
    setView(tester, const Size(390, 844));
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: const PersonaEditPage(name: '汐', text: '定位：温柔陪伴'),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    Size sizeOf(String label) => tester.getSize(find.ancestor(
        of: find.text(label),
        matching: find.byType(
            label == '保存人设' ? Xi3PrimaryButton : Xi3SecondaryButton)));
    final save = sizeOf('保存人设');
    final cancel = sizeOf('算了');
    expect(save.height, lessThanOrEqualTo(48),
        reason: 'primary 按钮高度应定在 44 档，实际 ${save.height}');
    expect((save.height - cancel.height).abs(), lessThanOrEqualTo(2),
        reason: '保存/算了同高，实际 $save vs $cancel');
    expect(tester.takeException(), isNull);
  });

  testWidgets('TidePillButton primary 在有界高里不撑满', (tester) async {
    setView(tester, const Size(390, 844));
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(
        body: SizedBox(
          height: 300,
          child: Row(children: const [
            Expanded(child: TidePillButton(label: '主按钮')),
            Expanded(child: TidePillButton(label: '次按钮', primary: false)),
          ]),
        ),
      ),
    ));
    final h = tester
        .getSize(find.ancestor(
            of: find.text('主按钮'), matching: find.byType(TidePillButton)))
        .height;
    expect(h, lessThanOrEqualTo(48), reason: '有界高 300 里按钮仍应定高，实际 $h');
  });

  testWidgets('编辑资料页带 GlassRoot 背景，不是纯黑裸 Scaffold', (tester) async {
    setView(tester, const Size(390, 844));
    await tester.pumpWidget(
        MaterialApp(theme: xiTheme(true), home: const PersonaPage()));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(find.text('编辑资料'), 200,
        scrollable: find
            .descendant(
                of: find.byType(ListView), matching: find.byType(Scrollable))
            .first);
    await tester.ensureVisible(find.text('编辑资料'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('编辑资料'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('编辑资料'), findsOneWidget);
    expect(
        find.ancestor(of: find.text('编辑资料'), matching: find.byType(GlassRoot)),
        findsOneWidget,
        reason: '编辑资料页必须在 GlassRoot 里，否则透明底透出纯黑');
    expect(find.byType(GlassBackground), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶部新消息横幅：标题下方 + 实色底', (tester) async {
    setView(tester, const Size(390, 844));
    tester.view.padding = const FakeViewPadding(top: 24);
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(
        body: Stack(children: [
          const Positioned(top: 30, left: 16, child: Text('XiCore 标题')),
          HomeMessageBanner(text: '汐：新消息来了', onTap: () {}),
        ]),
      ),
    ));
    final bannerTop = tester.getTopLeft(find.text('汐：新消息来了')).dy;
    expect(bannerTop, greaterThan(24 + HomeMessageBanner.topOffset),
        reason: '横幅应在状态栏+标题行下方，不压标题');
    final container = tester.widget<Container>(find.ancestor(
        of: find.text('汐：新消息来了'), matching: find.byType(Container)));
    final deco = container.decoration! as BoxDecoration;
    expect(deco.color!.a, greaterThan(0.9),
        reason: '横幅底色必须接近不透明，不能是 12% 白的 surface');
    expect(deco.border, isNotNull);
  });

  testWidgets('SnackBar 底部悬浮实色，不压顶部标题', (tester) async {
    setView(tester, const Size(390, 844));
    for (final dark in [true, false]) {
      final theme = xiTheme(dark).snackBarTheme;
      expect(theme.behavior, SnackBarBehavior.floating);
      expect(theme.backgroundColor!.a, 1.0, reason: 'SnackBar 底色必须实色');
      expect(theme.insetPadding!.bottom, greaterThanOrEqualTo(14));
    }
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: Scaffold(
        appBar: AppBar(title: const Text('页面标题')),
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('存好了'))),
              child: const Text('提示'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('提示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final snack = tester.getRect(find.byType(SnackBar));
    final title = tester.getRect(find.text('页面标题'));
    expect(snack.top, greaterThan(title.bottom),
        reason: '提示不许压标题，snack=$snack title=$title');
    expect(snack.bottom, greaterThan(844 - 120), reason: '提示应贴底部，实际 $snack');
  });

  group('更新判断：测试通道旧标题版本', () {
    UpdateInfo ciOld() => parseRelease({
          'tag_name': 'ci-latest',
          'name': 'XiCore 0.5.0+207 (abc1234)',
          'prerelease': true,
          'assets': [
            {
              'name': 'app-debug.apk',
              'browser_download_url': 'https://example.com/app-debug.apk',
              // 资产是刚覆盖的新包，时间很新——也不能当热修复
              'updated_at': '2027-01-02T00:04:00Z',
            }
          ],
        }, fromTestChannel: true);

    test('当前 1.0.0 时 0.5.0+207 不判热修复/新版', () {
      final info = ciOld();
      expect(info.version, '0.5.0+207');
      expect(isOlderReleaseVersion(info.version, '1.0.0+209'), isTrue);
      expect(judgeUpdate(info, current: '1.0.0+209'), UpdateVerdict.upToDate);
      // 同版本构建号滞后仍走热修复口径，不被旧版本规则误伤
      expect(isOlderReleaseVersion('1.0.0+207', '1.0.0+209'), isFalse);
    });

    testWidgets('弹窗：窄屏不溢出，旧版本不叫最新发布', (tester) async {
      setView(tester, const Size(320, 640));
      final info = ciOld();
      await tester.pumpWidget(MaterialApp(
        theme: xiTheme(true),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showUpdateDialog(context,
                    tag: info.tag,
                    url: info.url,
                    info: info,
                    verdict: judgeUpdate(info)),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '长胶囊标签不许溢出弹窗（曾溢出 47px）');
      expect(find.text('测试通道最新包'), findsOneWidget);
      expect(find.text('最新发布'), findsNothing);
      expect(find.textContaining('0.5.0+207 · 旧版本'), findsOneWidget);
      expect(find.textContaining('不会让你降级'), findsOneWidget);
      expect(find.text('下载并安装'), findsNothing);
      expect(find.text(kAppVersionFull), findsOneWidget);
    });

    testWidgets('弹窗：正式发布新版文案区分正式/测试', (tester) async {
      setView(tester, const Size(320, 640));
      final info = parseRelease({
        'tag_name': 'v1.1.0',
        'name': 'XiCore 1.1.0+210',
        'prerelease': false,
        'assets': [
          {
            'name': 'app-release-very-long-file-name.apk',
            'browser_download_url': 'https://example.com/r.apk',
            'updated_at': '2027-02-01T00:00:00Z',
          }
        ],
      }, fromTestChannel: false);
      await tester.pumpWidget(MaterialApp(
        theme: xiTheme(true),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showUpdateDialog(context,
                    tag: info.tag,
                    url: info.url,
                    info: info,
                    verdict: judgeUpdate(info)),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('正式发布最新版'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);
    });
  });
}
