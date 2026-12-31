import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/pages/media_gen_page.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/theme/tokens.dart';

// 渲染截图（非真机）：UPDATE_GOLDENS=1 时写到
// goals/xi-chat/files/screenshots-fake-fix-20261231/
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-fake-fix-20261231/$name.png'));
}

Widget _app(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xiTheme(true).copyWith(
          textTheme:
              xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK'),
          appBarTheme: xiTheme(true).appBarTheme.copyWith(
              titleTextStyle: xiTheme(true)
                  .appBarTheme
                  .titleTextStyle
                  ?.copyWith(fontFamily: 'NotoSansCJK'))),
      home: child,
    );

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      switch (call.method) {
        case 'deviceSecure':
        case 'verifyDevice':
          return true;
        case 'vaultList':
          return [
            {
              'id': 'a',
              'site': '邮箱',
              'username': 'demo@example.com',
              'note': '注册邮箱，密保问题是演示'
            },
            {'id': 'b', 'site': '学习网站', 'username': 'student01', 'note': ''},
          ];
        case 'vaultReveal':
          return 'demo-only-123';
        default:
          return null;
      }
    });
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      final f = File(
          '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (await f.exists()) {
        final i = FontLoader('MaterialIcons');
        i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
        await i.load();
      }
    }
  });

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('截图 account-delete-key：删完无钥匙', (tester) async {
    size(tester);
    await tester.pumpWidget(_app(AccountPage(
      initialData: const {
        'state': {'status': 'signed-out'}
      },
      initialConfig: ModelConfig(
          providerId: 'deepseek',
          baseUrl: 'https://api.deepseek.com',
          model: 'deepseek-flash',
          apiKey: 'sk-demo12340be7',
          channelId: 'deepseek-official'),
      engineKeyDeleter: (c) async {},
      localConfigSaver: (c) async {},
    )));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('删掉这把钥匙'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删掉'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('钥匙删掉了'), findsOneWidget);
    await _shot(tester, 'account-delete-key');
  });

  testWidgets('截图 media-gen-config：还差钥匙+清除配置', (tester) async {
    size(tester);
    await tester.pumpWidget(_app(MediaGenPage(
      loader: () async => {
        'image': {
          'provider': 'openai',
          'protocol': 'openai-images',
          'baseURL': 'https://api.openai.com/v1',
          'model': 'gpt-image-1',
          'configured': false,
          'keyConfigured': false,
        },
        'video': {'configured': false, 'keyConfigured': false},
      },
      saver: (body) async {},
      deleter: (kind) async {},
    )));
    await tester.pumpAndSettle();
    expect(find.text('还差钥匙'), findsOneWidget);
    expect(find.text('清除配置'), findsOneWidget);
    await _shot(tester, 'media-gen-config');
  });

  testWidgets('截图 password-vault：备注+编辑入口', (tester) async {
    size(tester);
    await tester.pumpWidget(_app(const PasswordVaultPage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('备注：注册邮箱'), findsOneWidget);
    await tester.tap(find.text('邮箱'));
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    await _shot(tester, 'password-vault');
  });
}
