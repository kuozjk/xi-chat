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
  testWidgets('模型选择胶囊卡片一步填钥匙', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: xiTheme(false), home: const ModelPage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('选模型'), findsOneWidget);
    expect(find.text('DeepSeek'), findsWidgets);
    expect(find.text('DeepSeek V4.1 Flash'), findsWidgets);
    expect(find.textContaining('跟随默认（高）'), findsOneWidget);
    expect(find.text('接口地址'), findsNothing);
    await tester.tap(find.text('通义千问'));
    await tester.pump();
    expect(find.text('Qwen3.8-Max'), findsWidgets);
  });
}
