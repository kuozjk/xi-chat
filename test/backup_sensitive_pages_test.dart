import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/design/xicore_design.dart';
import 'package:xi_chat/life/sensitive_apps.dart';
import 'package:xi_chat/pages/backup_page.dart';
import 'package:xi_chat/permission/sensitive_apps_page.dart';
import 'package:xi_chat/theme/tokens.dart';

/// 页面批2 新增：备份与恢复独立页、敏感 App 点选页。
void main() {
  Future<void> pump(WidgetTester tester, Widget home,
      {bool dark = true}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false, theme: xiTheme(dark), home: home));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('备份与恢复：导出四项+恢复入口都在，深浅色不崩', (tester) async {
    await pump(tester, const BackupPage());
    for (final t in [
      '备份与恢复',
      '导出当前角色包',
      '完整备份（不含钥匙）',
      '只备份聊天记录',
      '导出成网页（HTML）',
      '导入 / 从备份恢复',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(find.textContaining('恢复是合并'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // 浅色入口保留：切浅色渲染不崩
    await pump(tester, const BackupPage(), dark: false);
    expect(find.text('完整备份（不含钥匙）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('敏感名单：点选已装应用+搜索+勾选保存，默认名单删不掉', (tester) async {
    String? saved;
    await pump(
        tester,
        SensitiveAppsPage(
          initial: 'com.example.old',
          loader: () async => const [
            InstalledAppInfo(name: '相册', packageName: 'com.example.photos'),
            InstalledAppInfo(name: '银行', packageName: 'com.example.bank'),
            InstalledAppInfo(name: '微信', packageName: 'com.tencent.mm'),
          ],
          saver: (list) async {
            saved = list;
            return true;
          },
        ));
    // 权限说明清楚：只列桌面应用、没申请全量权限
    expect(find.textContaining('没申请看全部应用的权限'), findsOneWidget);
    // 默认名单只读展示（微信在默认区，不进点选列表）
    expect(find.text('微信'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline_rounded), findsWidgets);
    // 以前选的、列表里没有的还留着
    expect(find.text('com.example.old'), findsOneWidget);
    expect(find.text('相册'), findsOneWidget);
    // 搜索过滤
    await tester.enterText(find.byType(TextField).first, '银行');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('银行'), findsWidgets); // 搜索框里也有一份
    expect(find.text('相册'), findsNothing);
    // 勾选银行并保存：新旧名单都在，默认项不进自定义名单
    await tester.tap(find.text('银行').last);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('保存名单'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(saved, isNotNull);
    expect(saved!.split(','),
        containsAll(['com.example.old', 'com.example.bank']));
    expect(saved, isNot(contains('com.tencent.mm')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('敏感名单：查不到应用不丢旧名单，给重试', (tester) async {
    await pump(
        tester,
        SensitiveAppsPage(
          initial: 'com.example.old',
          loader: () async => const [],
          saver: (_) async => true,
        ));
    expect(find.textContaining('以前选的还留着'), findsOneWidget);
    expect(find.text('再查一次'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('共用组件在设置子页真实出现（分组卡/列表行）', (tester) async {
    await pump(tester, const BackupPage());
    expect(find.byType(XiGroupCard), findsWidgets);
    expect(find.byType(XiListRow), findsWidgets);
    expect(find.byType(XiAuroraBackground), findsOneWidget);
  });
}
