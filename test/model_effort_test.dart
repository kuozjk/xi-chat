import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/theme/tokens.dart';

void main() {
  test('思考等级不悄悄关', () {
    const choices = ['', 'low', 'medium', 'high', 'off'];
    expect(resolveEffort(choices: choices), '');
    expect(resolveEffort(choices: choices, saved: 'high'), 'high');
    expect(resolveEffort(choices: choices, saved: 'off'), 'off');
    expect(resolveEffort(choices: choices, saved: 'gone', modelDefault: 'medium'), 'medium');
    expect(resolveEffort(choices: choices, saved: 'gone'), '');
  });
  test('配置保存思考等级', () {
    final c = ModelConfig(providerId: 'deepseek', baseUrl: 'https://api.deepseek.com', model: 'm', reasoningEffort: 'high');
    expect(ModelConfig.fromJson(c.toJson()).reasoningEffort, 'high');
  });
  testWidgets('模型页汇总卡调等级、列表点进设置页只配钥匙', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: xiTheme(false), home: const ModelPage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pump(const Duration(seconds: 3));
    // 顶部汇总卡 + 服务列表状态
    expect(find.text('现在用的模型'), findsOneWidget);
    expect(find.text('思考等级'), findsOneWidget);
    expect(find.text('选一家配置'), findsOneWidget);
    expect(find.text('DeepSeek'), findsWidgets);
    expect(find.text('没确认到'), findsWidgets); // 三态：引擎没确认到不假报未配置
    // 点进通义千问单独设置页：只配钥匙，不设思考等级
    await tester.scrollUntilVisible(find.text('通义千问'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('通义千问'));
    await tester.pumpAndSettle();
    expect(find.text('配钥匙'), findsOneWidget);
    expect(find.text('Qwen4-Max'), findsWidgets);
    expect(find.text('你自己的钥匙'), findsOneWidget);
    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.textContaining('去拿钥匙'), findsOneWidget);
    expect(find.textContaining('思考等级不在这里调'), findsOneWidget);
    expect(find.text('高'), findsNothing);
    expect(find.text('很高'), findsNothing);
  });
}
