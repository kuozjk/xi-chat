// 应用内小尾巴回归：加载闸门排队/代次、钥匙同状态换钥匙通知、
// GET 短缓存 force/边沿失效、账号上次状态落盘恢复。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/pages/account_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  group('LoadGate', () {
    test('加载中又来刷新排队补拉，旧代作废，等待者拿到补拉结果', () async {
      final gate = LoadGate();
      final first = Completer<String>();
      var runs = 0;
      final a = gate.run((gen, force) async {
        runs++;
        final v = await first.future;
        return gate.isCurrent(gen) ? v : 'stale-discarded';
      });
      final b = gate.run((gen, force) async {
        runs++;
        return 'fresh';
      });
      first.complete('old');
      expect(await a, 'stale-discarded');
      expect(await b, 'fresh');
      expect(runs, 2);
    });

    test('排队多次合并成一次补拉，force 取或', () async {
      final gate = LoadGate();
      final first = Completer<void>();
      var runs = 0;
      var sawForce = false;
      final a = gate.run((gen, force) async {
        runs++;
        await first.future;
        return 1;
      });
      final b = gate.run((gen, force) async {
        runs++;
        sawForce = force;
        return 2;
      });
      final c = gate.run((gen, force) async {
        runs++;
        sawForce = force;
        return 3;
      }, force: true);
      first.complete();
      await a;
      expect(await b, 2);
      expect(await c, 2);
      expect(runs, 2);
      expect(sawForce, isTrue);
    });
  });

  group('KeyStatus 同状态换钥匙', () {
    setUp(() {
      KeyStatus.I.debugReset();
      EngineStatus.I.reset();
    });
    tearDown(() {
      KeyStatus.I.debugReset();
      EngineStatus.I.reset();
    });

    test('reportSaved 同状态也通知且版本+1', () {
      KeyStatus.I.debugSet(KeyState.ok);
      var notified = 0;
      void listener() => notified++;
      KeyStatus.I.addListener(listener);
      final rev = KeyStatus.I.revision;
      KeyStatus.I.reportSaved(pendingSync: false);
      KeyStatus.I.removeListener(listener);
      expect(notified, 1);
      expect(KeyStatus.I.revision, rev + 1);
      expect(KeyStatus.I.state, KeyState.ok);
    });

    test('refresh 发现钥匙指纹变了同状态也通知', () async {
      var key = 'sk-old';
      KeyStatus.I.debugLoader = () async => (
            ModelConfig(
                providerId: 'deepseek',
                baseUrl: 'https://api.deepseek.com',
                model: 'deepseek-flash',
                apiKey: key),
            false
          );
      await KeyStatus.I.refresh();
      expect(KeyStatus.I.state, KeyState.ok);
      var notified = 0;
      void listener() => notified++;
      KeyStatus.I.addListener(listener);
      key = 'sk-new';
      await KeyStatus.I.refresh();
      KeyStatus.I.removeListener(listener);
      expect(notified, greaterThan(0));
      expect(KeyStatus.I.state, KeyState.ok);
    });
  });

  group('GET 短缓存', () {
    HttpServer? server;
    final hits = <String, int>{};

    setUpAll(() {
      HttpOverrides.global = _RealHttpOverrides();
      XiPaths.dirOverride =
          Directory.systemTemp.createTempSync('xicore_tail').path;
    });
    setUp(() async {
      hits.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server!.listen((req) async {
        hits[req.uri.path] = (hits[req.uri.path] ?? 0) + 1;
        await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': true, 'n': hits[req.uri.path]}));
        await req.response.close();
      });
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
    });
    tearDown(() async {
      XiApi.debugSetBaseForTest(null);
      EngineStatus.I.reset();
      await server?.close(force: true);
    });

    test('force 绕短缓存真拉', () async {
      await XiApi.I.voice();
      await XiApi.I.voice();
      expect(hits['/api/voice'], 1);
      final j = await XiApi.I.voice(force: true);
      expect(hits['/api/voice'], 2);
      expect(j['n'], 2);
    });

    test('引擎连上边沿失效短缓存', () async {
      await XiApi.I.permission();
      await XiApi.I.permission();
      expect(hits['/api/permission'], 1);
      EngineStatus.I.debugSet(EngineConnection.offline);
      EngineStatus.I.debugSet(EngineConnection.connected);
      await XiApi.I.permission();
      expect(hits['/api/permission'], 2);
    });
  });

  testWidgets('账号上次状态落盘：重启即时显示标对齐中', (tester) async {
    final dir = Directory.systemTemp.createTempSync('xicore_account');
    XiPaths.dirOverride = dir.path;
    EngineStatus.I.reset();
    KeyStatus.I.debugReset();
    AccountPage.debugClearLastState();
    await tester.runAsync(() => XiPaths.writeVerified(
        'xi_account_last.json',
        jsonEncode({
          'base': XiApi.base,
          'data': {
            'state': {'status': 'signed-in'},
            'profile': {
              'value': {'name': '落盘用户', 'contact': '150******82'}
            },
            'balance': {
              'value': [
                {
                  'currency': 'CNY',
                  'topped_up_balance': '9.99',
                  'granted_balance': '0.00'
                }
              ]
            }
          }
        })));
    final pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: AccountPage(accountLoader: () => pending.future),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('落盘用户'), findsWidgets);
    expect(find.text('CNY 9.99'), findsOneWidget);
    pending.complete({
      'state': {'status': 'signed-out'}
    });
    await tester.pump(const Duration(milliseconds: 300));
    AccountPage.debugClearLastState();
  });
}
