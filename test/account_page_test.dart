import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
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

  setUp(() {
    EngineStatus.I.reset();
    KeyStatus.I.debugReset();
    AccountPage.debugClearLastState();
  });
  tearDown(() {
    EngineStatus.I.reset();
    KeyStatus.I.debugReset();
    AccountPage.debugClearLastState();
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: xiTheme(true), home: page));
  }

  testWidgets('账号页：余额拆分、用量充值、钥匙打码管理', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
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

  AccountPage pageWith({
    required Future<void> Function(ModelConfig) engineDeleter,
    required Future<void> Function(ModelConfig) localSaver,
  }) =>
      AccountPage(
        initialData: const {
          'state': {'status': 'signed-out'}
        },
        initialConfig: ModelConfig(
            providerId: 'deepseek',
            baseUrl: 'https://api.deepseek.com',
            model: 'deepseek-flash',
            apiKey: 'sk-test12340be7',
            channelId: 'deepseek-official'),
        engineKeyDeleter: engineDeleter,
        localConfigSaver: localSaver,
      );

  testWidgets('删钥匙：引擎和本机都删完才报成功，界面变无钥匙', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var engineDeleted = false;
    ModelConfig? savedLocal;
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: pageWith(
        engineDeleter: (c) async => engineDeleted = true,
        localSaver: (c) async => savedLocal = c,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('删掉这把钥匙'));
    await tester.pumpAndSettle();
    expect(find.textContaining('本机和引擎里存的这把钥匙都会删掉'), findsOneWidget);
    await tester.tap(find.text('删掉'));
    await tester.pumpAndSettle();
    expect(engineDeleted, isTrue);
    expect(savedLocal?.apiKey, '');
    expect(find.text('删掉这把钥匙'), findsNothing);
    expect(find.textContaining('钥匙删掉了，本机和引擎里都没有了'), findsOneWidget);
  });

  testWidgets('删钥匙：引擎没删掉时本机保留并明说，不假报', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var localSaved = false;
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: pageWith(
        engineDeleter: (c) async => throw Exception('引擎还没连上'),
        localSaver: (c) async => localSaved = true,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('删掉这把钥匙'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删掉'));
    await tester.pumpAndSettle();
    expect(localSaved, isFalse);
    expect(find.text('删掉这把钥匙'), findsOneWidget);
    expect(find.textContaining('引擎里的钥匙没删掉'), findsOneWidget);
  });

  testWidgets('无缓存即时骨架：不假报没登录/没钥匙，确认后才定性', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    final account = Completer<Map<String, dynamic>>();
    final local = Completer<ModelConfig?>();
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () => account.future,
          localConfigLoader: () => local.future,
        ));
    await tester.pump();
    expect(find.text('正在确认账号状态…'), findsOneWidget);
    expect(find.text('钥匙状态确认中'), findsOneWidget);
    expect(find.textContaining('没登录'), findsNothing);
    expect(find.text('还没填钥匙'), findsNothing);
    local.complete(null);
    account.complete({
      'state': {'status': 'signed-out'}
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('没登录'), findsOneWidget);
    expect(find.text('钥匙还没确认到'), findsOneWidget); // 三态未知，不假报没填
  });

  testWidgets('stale 每代自动重试一次，手动重试真重试', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    var calls = 0;
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () async {
            calls++;
            if (calls < 3) throw Exception('接口报错');
            return {
              'state': {'status': 'signed-out'}
            };
          },
          localConfigLoader: () async => null,
        ));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(calls, 2, reason: '初次失败 + 本代自动重试一次，不无限锤');
    expect(find.textContaining('账号这会儿读不到'), findsOneWidget);
    await tester.tap(find.text('重试连接'));
    await tester.pump();
    await tester.pump();
    expect(calls, 3, reason: '手动重试不受每代一次限制，真再拉一次');
    expect(find.text('没登录'), findsOneWidget);
    expect(find.textContaining('账号这会儿读不到'), findsNothing);
  });

  testWidgets('引擎重连实时刷新：离线错误页连上自动变最新', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.offline, reason: '连不上');
    var calls = 0;
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () async {
            calls++;
            if (calls == 1) throw Exception('连不上引擎');
            return {
              'state': {'status': 'signed-in'},
              'profile': {
                'value': {'name': '测试用户'}
              },
            };
          },
          localConfigLoader: () async => null,
        ));
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
    expect(find.textContaining('账号这会儿读不到'), findsOneWidget);
    expect(find.text('离线 · 账号还没确认'), findsOneWidget);
    EngineStatus.I.reportConnected();
    await tester.pump();
    await tester.pump();
    expect(calls, 2, reason: '订阅 EngineStatus，重连边沿触发刷新');
    expect(find.text('已登录'), findsOneWidget);
    expect(find.text('测试用户'), findsOneWidget);
  });

  testWidgets('钥匙变化实时刷新：KeyStatus 通知后打码和同步状态更新', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    var cfg = ModelConfig(
        providerId: 'deepseek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-flash',
        apiKey: 'fake-key-1111');
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () async => {
            'state': {'status': 'signed-out'}
          },
          localConfigLoader: () async => cfg,
        ));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('fak…1111'), findsOneWidget);
    cfg = ModelConfig(
        providerId: 'deepseek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-flash',
        apiKey: 'fake-key-2222');
    KeyStatus.I.debugSet(KeyState.ok);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('fak…2222'), findsOneWidget);
    expect(find.textContaining('fak…1111'), findsNothing);
    expect(find.textContaining('已同步到引擎'), findsOneWidget);
  });

  testWidgets('重进即时显示上次状态并标对齐中，不转圈不假报最新', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () async => {
            'state': {'status': 'signed-in'},
            'profile': {
              'value': {'name': '测试用户'}
            },
          },
          localConfigLoader: () async => null,
        ));
    await tester.pump();
    await tester.pump();
    expect(find.text('测试用户'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final pending = Completer<Map<String, dynamic>>();
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () => pending.future,
          localConfigLoader: () async => null,
        ));
    await tester.pump();
    expect(find.text('测试用户'), findsOneWidget, reason: '上次状态即时显示');
    expect(find.textContaining('上次的状态，正在和引擎对齐'), findsOneWidget);
    expect(find.text('正在确认账号状态…'), findsNothing);
    pending.complete({
      'state': {'status': 'signed-out'}
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('测试用户'), findsNothing);
    expect(find.text('没登录'), findsOneWidget);
  });

  testWidgets('加载中手动重试排队补拉，不被吞掉', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    var calls = 0;
    final first = Completer<Map<String, dynamic>>();
    await pumpPage(
        tester,
        AccountPage(
          accountLoader: () {
            calls++;
            if (calls == 1) return first.future;
            return Future.value({
              'state': {'status': 'signed-out'}
            });
          },
          localConfigLoader: () async => null,
        ));
    await tester.pump();
    expect(calls, 1);
    await tester.tap(find.text('刷新中…'));
    await tester.pump();
    first.completeError(Exception('接口报错'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(calls, 2, reason: '在途时点的重试排队，在途失败后补拉');
    expect(find.text('没登录'), findsOneWidget);
  });
}
