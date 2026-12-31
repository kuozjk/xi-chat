import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/cloud_sync_page.dart';
import 'package:xi_chat/sync/cloud_sync.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-cloud-sync。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(CloudSyncPage),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-cloud-sync/$name.png'));
}

void main() {
  setUpAll(() async {
    XiPaths.dirOverride = Directory.systemTemp.createTempSync().path;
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

  ThemeData theme() => xiTheme(true).copyWith(
      textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK'));

  CloudSyncConfig cfg() => CloudSyncConfig(
      enabled: true,
      url: 'https://dav.example.com/dav',
      username: 'me',
      password: 'app-pass');

  test('校验：非 https 地址拒绝，完整配置通过', () {
    final bad = cfg()..url = 'http://dav.example.com';
    expect(bad.validate().join(), contains('https'));
    expect(cfg().validate(), isEmpty);
    expect(cfg().fileUri.toString(),
        'https://dav.example.com/dav/XiCore/xicore-backup.json');
  });

  test('WebDAV 上传下载走真方法，账号密码只在请求头', () async {
    final calls = <String>[];
    List<int>? putBody;
    String? auth;
    Future<CloudResponse> fake(String method, Uri uri,
        Map<String, String> headers, List<int>? body) async {
      calls.add('$method $uri');
      auth = headers['authorization'];
      if (method == 'PUT') putBody = body;
      if (method == 'GET') {
        return CloudResponse(
            200,
            utf8.encode(jsonEncode({
              'exportedAt': '2026-12-31T00:00:00Z',
              'data': {
                'local': {
                  'characters': {'list': []},
                  'localMemories': []
                }
              }
            })));
      }
      return CloudResponse(method == 'MKCOL' ? 405 : 201, const []);
    }

    final dav = WebDavClient(cfg(), transport: fake);
    await dav.uploadBackup({'exportedAt': '2026-12-31T01:00:00Z', 'data': {}});
    final down = await dav.downloadBackup();
    expect(calls.first, contains('MKCOL'));
    expect(calls[1], contains('PUT'));
    expect(calls.last, contains('GET'));
    expect(utf8.decode(putBody!), isNot(contains('app-pass')));
    expect(auth, startsWith('Basic '));
    expect(cloudBackupSummary(down!), contains('角色 0 个'));
  });

  test('云端更新时上传抛冲突，不静默覆盖', () async {
    Future<CloudResponse> fake(String method, Uri uri,
        Map<String, String> headers, List<int>? body) async {
      return CloudResponse(
          200,
          utf8.encode(
              jsonEncode({'exportedAt': '2027-01-01T00:00:00Z', 'data': {}})));
    }

    final c = cfg()..lastSyncAt = DateTime.utc(2026, 12, 31);
    expect(() => cloudUpload(c, client: WebDavClient(c, transport: fake)),
        throwsA(isA<CloudConflictException>()));
  });

  testWidgets('云同步页：本地优先说明与开关', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('xi/audio'), (call) async => null);
    await tester.pumpWidget(MaterialApp(
      theme: theme(),
      home: CloudSyncPage(
          initial: CloudSyncConfig(
              enabled: true,
              url: 'https://dav.example.com/dav',
              username: 'me',
              password: 'app-pass',
              lastSyncAt: DateTime(2026, 12, 31, 13, 5),
              lastDirection: 'upload')),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('云同步（可选）'), findsOneWidget);
    expect(find.text('用你自己的网盘同步'), findsOneWidget);
    expect(find.text('数据先存本机；手动上传下载，不会自动同步'), findsOneWidget);
    expect(find.text('上传到网盘'), findsOneWidget);
    expect(find.text('从网盘恢复'), findsOneWidget);
    expect(find.textContaining('不含模型钥匙'), findsOneWidget);
    await _shot(tester, 'cloud-sync');
  });
}
