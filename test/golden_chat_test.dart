import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_chat').path;
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(
          Future.value(ByteData.sublistView(await f.readAsBytes())));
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
  testWidgets('chat offline status capsule', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final theme = xiTheme(true);
    await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(
            textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'),
            // M3 菜单项走 labelTextStyle，不给字体截图就是豆腐块
            popupMenuTheme: theme.popupMenuTheme.copyWith(
                labelTextStyle: const WidgetStatePropertyAll(
                    TextStyle(fontFamily: 'NotoSansCJK')))),
        home: const ChatPage()));
    await tester.pump(const Duration(milliseconds: 600));
    // 顶栏真实状态胶囊：未登录不假在线
    expect(find.textContaining('连'), findsWidgets); // 连接中/还没连上，未登录不假在线
    expect(find.text('在线'), findsNothing);
    expect(find.text('说点什么…'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/chat.png');
    // 右上菜单：日常只留权限/导出/刷新，高级项收进「高级功能」
    await tester.tap(find.byTooltip('更多'));
    await tester.pump(const Duration(milliseconds: 600)); // 轮询定时器在，pumpAndSettle 必超时
    for (final t in ['权限', '导出聊天记录', '刷新', '高级功能…']) {
      expect(find.text(t), findsOneWidget);
    }
    for (final t in ['先出方案', '自动目标', '上下文与压缩']) {
      expect(find.text(t), findsNothing);
    }
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/chat-menu.png');
    // 高级功能弹层：三项带说明都在
    await tester.pump(const Duration(milliseconds: 600)); // 等菜单动画到位
    await tester.tap(find.text('高级功能…'));
    for (var i = 0; i < 10; i++) { await tester.pump(const Duration(milliseconds: 100)); }
    for (final t in ['高级功能', '先出方案', '自动目标', '上下文与压缩']) {
      expect(find.text(t), findsOneWidget);
    }
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/chat-advanced-menu.png');
    await tester.tapAt(const Offset(20, 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    tester.takeException();
  });
}
