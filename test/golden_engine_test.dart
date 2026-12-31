import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/pages/engine_page.dart';
import 'package:xi_chat/theme/tokens.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc','/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']) {
      final f = File(path); if (!await f.exists()) continue; has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final cand = [if (root != null) '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf', '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'];
    for (final path in cand) { final f=File(path); if(!await f.exists()) continue; final i=FontLoader('MaterialIcons'); i.addFont(f.readAsBytes().then((b)=>ByteData.sublistView(b))); await i.load(); break; }
  });
  testWidgets('引擎设置页', (tester) async {
    tester.view.physicalSize = const Size(390, 844); tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('xi/audio'), (call) async => call.method == 'getEngineStatus' ? '已就绪' : true);
    await tester.pumpWidget(MaterialApp(theme: xiTheme(true).copyWith(textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')), home: const EnginePage()));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('维护'), findsNothing);
    expect(find.text('重启引擎'), findsOneWidget);
    expect(find.text('查看日志'), findsNothing);
    expect(find.text('运行环境包'), findsOneWidget); // 单独入口：缺包时从这里选
    expect(find.text('启动'), findsOneWidget);
    expect(find.text('停止'), findsOneWidget);
    expect(find.textContaining('状态'), findsWidgets); // 真实状态时间，不再写“刚刚更新”
    expect(find.text('检测连接'), findsNothing);
    expect(find.text('导出诊断'), findsNothing);
    expect(find.text('复制连接令牌'), findsNothing);
    await expectGoldenFile(find.byType(EnginePage), 'goldens/engine-settings.png');
  });
}
