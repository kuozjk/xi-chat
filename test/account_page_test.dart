import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/theme/tokens.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  testWidgets('账号页：余额拆分、用量充值、钥匙打码管理', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true).copyWith(
          textTheme:
              xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: AccountPage(
        initialData: {
          'state': {
            'status': 'signed-in',
            'links': {
              'usageUrl': 'https://example.com/usage',
              'topUpUrl': 'https://example.com/topup'
            }
          },
          'profile': {
            'value': {'name': '测试用户', 'contact': '150******82'}
          },
          'balance': {
            'value': [
              {
                'currency': 'CNY',
                'topped_up_balance': '1.68',
                'granted_balance': '0.00'
              }
            ]
          }
        },
        initialConfig: ModelConfig(
            providerId: 'deepseek',
            baseUrl: 'https://api.deepseek.com',
            model: 'deepseek-flash',
            apiKey: 'sk-test12340be7'),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('账号'), findsWidgets);
    expect(find.text('充值余额'), findsOneWidget);
    expect(find.text('CNY 1.68'), findsOneWidget);
    expect(find.text('赠送余额'), findsOneWidget);
    expect(find.text('查看用量'), findsOneWidget);
    expect(find.text('去充值'), findsOneWidget);
    expect(find.textContaining('sk-…0be7'), findsOneWidget);
    expect(find.textContaining('sk-test12340be7'), findsNothing);
    expect(find.text('删掉这把钥匙'), findsOneWidget);
    if (Platform.environment['UPDATE_GOLDENS'] == '1') {
      await expectLater(
          find.byType(AccountPage),
          matchesGoldenFile(
              '../../goals/xi-chat/files/screenshots-account/account.png'));
    }
  });
}
