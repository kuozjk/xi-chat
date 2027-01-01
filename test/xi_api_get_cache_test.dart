// 请求层去重 + 短缓存：多页同时打开只真发一次，写完立刻失效。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  HttpServer? server;
  final hits = <String, int>{};
  var proactiveOn = false;
  var failMemory = false;

  setUpAll(() {
    HttpOverrides.global = _RealHttpOverrides();
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_get_cache').path;
  });

  setUp(() async {
    hits.clear();
    proactiveOn = false;
    failMemory = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server!.listen((req) async {
      final path = req.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      await utf8.decoder.bind(req).join();
      // 故意慢一点，让并发调用真重叠
      await Future<void>.delayed(const Duration(milliseconds: 60));
      req.response.headers.contentType = ContentType.json;
      if (path == '/api/memory' && failMemory) {
        req.response.statusCode = 500;
        req.response.write(jsonEncode({'ok': false, 'error': 'boom'}));
      } else if (path == '/api/proactive' && req.method == 'POST') {
        proactiveOn = true;
        req.response.write(jsonEncode({
          'ok': true,
          'proactive': {'on': true}
        }));
      } else if (path == '/api/proactive') {
        req.response.write(jsonEncode({
          'ok': true,
          'proactive': {'on': proactiveOn, 'n': hits[path]}
        }));
      } else {
        req.response.write(jsonEncode({'ok': true, 'n': hits[path]}));
      }
      await req.response.close();
    });
    XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
  });

  tearDown(() async {
    XiApi.debugSetBaseForTest(null);
    EngineStatus.I.reset();
    await server?.close(force: true);
  });

  test('并发同接口只发一次，返回值互不串扰', () async {
    final rs = await Future.wait([
      XiApi.I.proactive(),
      XiApi.I.proactive(),
      XiApi.I.proactive(),
    ]);
    expect(hits['/api/proactive'], 1);
    (rs[0]['proactive'] as Map)['on'] = true;
    expect((rs[1]['proactive'] as Map)['on'], isFalse);
  });

  test('3 秒内重复打开走短缓存，写请求后立刻失效拿新值', () async {
    final a = await XiApi.I.proactive();
    expect((a['proactive'] as Map)['on'], isFalse);
    final b = await XiApi.I.proactive();
    expect(hits['/api/proactive'], 1);
    expect((b['proactive'] as Map)['n'], 1);

    await XiApi.I.setProactive(true);
    final c = await XiApi.I.proactive();
    expect(hits['/api/proactive'], 3); // GET + POST + GET
    expect((c['proactive'] as Map)['on'], isTrue);
  });

  test('动态只去重不缓存：轮询每次都真拉', () async {
    await Future.wait([XiApi.I.moments(), XiApi.I.moments()]);
    expect(hits['/api/moments'], 1);
    await XiApi.I.moments();
    expect(hits['/api/moments'], 2);
  });

  test('失败不进缓存，下一次重试真发', () async {
    failMemory = true;
    await expectLater(XiApi.I.memory(), throwsA(isA<XiApiException>()));
    failMemory = false;
    final j = await XiApi.I.memory();
    expect(j['ok'], isTrue);
    expect(hits['/api/memory'], 2);
  });
}
