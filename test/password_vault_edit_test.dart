import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'dart:io';
import 'package:xi_chat/theme/tokens.dart';

// 演示假数据，不是真实密码
void main() {
  final items = <Map<String, dynamic>>[
    {'id': 'a', 'site': '邮箱', 'username': 'demo@example.com', 'note': '旧备注'},
  ];
  final calls = <String>[];

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'deviceSecure':
        case 'verifyDevice':
          return true;
        case 'vaultList':
          return items.map((e) => Map<String, dynamic>.from(e)).toList();
        case 'vaultAdd':
          final a = Map<String, dynamic>.from(call.arguments as Map);
          items.add({
            'id': 'new-${items.length}',
            'site': a['site'],
            'username': a['username'],
            'note': a['note'],
          });
          return true;
        case 'vaultUpdate':
          final a = Map<String, dynamic>.from(call.arguments as Map);
          final i = items.indexWhere((e) => e['id'] == a['id']);
          if (i < 0) throw PlatformException(code: 'vault_failed');
          items[i] = {
            'id': a['id'],
            'site': a['site'],
            'username': a['username'],
            'note': a['note'],
          };
          return true;
        case 'vaultReveal':
          return 'demo-only-123';
        default:
          return null;
      }
    });
  });

  Future<void> pumpVault(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: xiTheme(true), home: const PasswordVaultPage()));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('备注显示、编辑改名改备注、重进可读', (tester) async {
    await pumpVault(tester);
    expect(find.textContaining('备注：旧备注'), findsOneWidget);

    await tester.tap(find.text('邮箱'));
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('旧备注'), findsOneWidget);
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('改这条密码'), findsOneWidget);
    // 字段顺序：搜索框不在弹窗内；弹窗内 网站/账号/密码/备注
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '新邮箱');
    await tester.enterText(fields.at(4), '新备注：密保邮箱');
    await tester.tap(find.text('存起来'));
    await tester.pumpAndSettle();
    expect(calls, contains('vaultUpdate'));
    expect(find.text('新邮箱'), findsOneWidget);
    expect(find.textContaining('备注：新备注：密保邮箱'), findsOneWidget);
    expect(find.textContaining('改好了'), findsOneWidget);

    // 重进页面（重新挂载）备注还在
    await tester.pumpWidget(const SizedBox());
    await pumpVault(tester);
    expect(find.textContaining('备注：新备注：密保邮箱'), findsOneWidget);
  });

  testWidgets('新增带备注真保存并显示', (tester) async {
    await pumpVault(tester);
    await tester.tap(find.text('新增'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '演示站');
    await tester.enterText(fields.at(2), 'demo-user');
    await tester.enterText(fields.at(3), 'demo-only-123');
    await tester.enterText(fields.at(4), '注册邮箱是演示邮箱');
    await tester.tap(find.text('存起来'));
    await tester.pumpAndSettle();
    expect(calls, contains('vaultAdd'));
    expect(find.text('演示站'), findsOneWidget);
    expect(find.textContaining('备注：注册邮箱是演示邮箱'), findsOneWidget);
  });

  test('设置页密码本副标题不再说默认关打开后', () {
    final src = File('lib/pages/settings_page.dart').readAsStringSync();
    expect(src, isNot(contains('默认关；打开后可帮你记网站密码')));
    expect(src, contains('点进去先验证是你，密码只存本机'));
  });
}
