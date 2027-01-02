import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/media_gen_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的
/// screenshots-media-gen（渲染图，非真机）。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-media-gen/$name.png'));
}

Widget _app(Widget child) => MaterialApp(
      theme: xiTheme(true).copyWith(
          textTheme: xiTheme(true)
              .textTheme
              .apply(fontFamily: 'DejaVuSans', fontFamilyFallback: ['NotoSansCJK'])),
      home: child,
    );

void main() {
  late Directory dir;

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
    for (final name in ['DejaVuSans', 'sans-serif']) {
      final f = File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
      if (await f.exists()) {
        final l = FontLoader(name);
        l.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
        await l.load();
      }
    }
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

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_mediagen_');
    XiPaths.dirOverride = dir.path;
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('预置协议与引擎适配一一对应', () {
    expect(kImageGenPresets.map((p) => p.protocol).toSet(), {
      'openai-images',
      'dashscope-image',
      'gemini-image',
      'kling-image',
      'minimax-image',
      'vidu-image',
      'sensenova-image',
      'stepfun-image',
      'hunyuan-image',
    });
    expect(kVideoGenPresets.map((p) => p.protocol).toSet(), {
      'openai-videos',
      'dashscope-video',
      'ark-video',
      'siliconflow-video',
      'gemini-video',
      'kling-video',
      'minimax-video',
      'vidu-video',
      'pixverse-video',
      'zhipu-video',
      'hunyuan-video',
    });
    // 国内预置在前、其他服务垫底；除其他服务外地址模型都自动填好
    expect(kImageGenPresets.first.id, 'kling');
    expect(kVideoGenPresets.first.id, 'kling');
    for (final p in [...kImageGenPresets, ...kVideoGenPresets]) {
      if (p.id == 'custom') continue;
      expect(p.baseUrl, startsWith('https://'), reason: p.id);
      expect(p.model, isNotEmpty, reason: p.id);
    }
    expect(mediaDurationIgnored('hunyuan-video'), isTrue);
  });

  testWidgets('配置页：选一家自动填好，填钥匙保存', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? saved;
    await tester.pumpWidget(_app(MediaGenPage(
      loader: () async => {
        'image': {
          'provider': 'dashscope',
          'protocol': 'dashscope-image',
          'baseURL': 'https://dashscope.aliyuncs.com',
          'model': 'wanx2.1-t2i-turbo',
          'configured': true,
          'keyConfigured': true,
          'keyMasked': 'sk-…cret',
        },
        'video': saved == null
            ? {'configured': false}
            : {
                'provider': saved!['provider'],
                'protocol': saved!['protocol'],
                'baseURL': saved!['baseURL'],
                'model': saved!['model'],
                'configured': true,
                'keyConfigured': true,
                'keyMasked': 'sk-…key',
              },
      },
      saver: (body) async => saved = body,
    )));
    await tester.pumpAndSettle();

    expect(find.text('生图生视频'), findsOneWidget);
    expect(find.text('已配置'), findsOneWidget);
    expect(find.text('还没配置'), findsOneWidget);
    await _shot(tester, 'media-gen-page');

    // 已配置的万相：地址/模型藏在高级里，页面上只突出钥匙
    expect(find.text('https://dashscope.aliyuncs.com'), findsNothing);
    expect(find.text('去拿钥匙 ↗'), findsWidgets);

    // 滚到视频卡，选豆包 Seedance 自动填协议/地址/模型（藏高级里）
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.tap(find.text('豆包 Seedance'));
    await tester.pumpAndSettle();
    expect(find.text('https://ark.cn-beijing.volces.com/api/v3'), findsNothing);
    // 展开视频卡的高级设置，自动填好的地址/模型在里面
    await tester.ensureVisible(find.text('高级设置').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级设置').last);
    await tester.pumpAndSettle();
    expect(find.text('https://ark.cn-beijing.volces.com/api/v3'),
        findsOneWidget);
    expect(find.text('doubao-seedance-1-0-pro-250528'), findsOneWidget);
    await _shot(tester, 'media-gen-video');

    // 填钥匙保存：协议和钥匙一起发给引擎
    await tester.enterText(
        find.widgetWithText(TextField, '你的钥匙').last, 'sk-test-key');
    await tester.ensureVisible(find.text('保存').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();
    expect(saved?['kind'], 'video');
    expect(saved?['protocol'], 'ark-video');
    expect(saved?['apiKey'], 'sk-test-key');
    expect(find.text('生视频保存好了'), findsOneWidget);
  });

  testWidgets('没钥匙不算已配置；清除配置后状态真实变没配置', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var cleared = false;
    await tester.pumpWidget(_app(MediaGenPage(
      loader: () async => {
        'image': cleared
            ? {'configured': false, 'keyConfigured': false}
            : {
                'provider': 'openai',
                'protocol': 'openai-images',
                'baseURL': 'https://api.openai.com/v1',
                'model': 'gpt-image-1',
                'configured': true, // 旧引擎口径：有地址模型就算
                'keyConfigured': false, // 但没钥匙
              },
        'video': {'configured': false, 'keyConfigured': false},
      },
      saver: (body) async {},
      deleter: (kind) async => cleared = true,
    )));
    await tester.pumpAndSettle();
    expect(find.text('还差钥匙'), findsOneWidget);
    expect(find.text('已配置'), findsNothing);
    expect(find.text('清除配置'), findsOneWidget);

    await tester.tap(find.text('清除配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(cleared, isTrue);
    expect(find.text('还差钥匙'), findsNothing);
    expect(find.text('还没配置'), findsNWidgets(2));
    expect(find.textContaining('生图配置清除了，钥匙也删掉了'), findsOneWidget);
  });
}
