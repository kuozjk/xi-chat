import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/pages/model_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/tide.dart';

Widget app(Widget child) => MaterialApp(theme: xiTheme(false).copyWith(textTheme: xiTheme(false).textTheme.apply(fontFamily: 'NotoSansCJK')), home: child);

// 基准图未进仓库（二进制无法经连接器推送），CI 无图时跳过对比，本地有图照常对比
Future<void> expectGolden(Finder finder, String name) async {
  if (!File('test/goldens/$name').existsSync()) {
    markTestSkipped('golden 基准图未提交，跳过对比: $name');
    return;
  }
  await expectLater(finder, matchesGoldenFile('goldens/$name'));
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var hasCjk = false;
    for (final path in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc', '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']) {
      final file = File(path);
      if (!await file.exists()) continue;
      hasCjk = true;
      final bytes = await file.readAsBytes();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    if (hasCjk) await loader.load();
    // MaterialIcons 从 Flutter SDK 推导，找不到就跳过（云端/本地路径不同）
    final flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final candidates = <String>[
      if (flutterRoot != null) '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ];
    for (final path in candidates) {
      final file = File(path);
      if (!await file.exists()) continue;
      final icons = FontLoader('MaterialIcons');
      icons.addFont(file.readAsBytes().then((b) => ByteData.sublistView(b)));
      await icons.load();
      break;
    }
  });
  testWidgets('创建角色样板', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const WelcomePage()));
    await tester.pump(const Duration(milliseconds: 300));
    await expectGolden(find.byType(WelcomePage), 'create-character.png');
  });

  testWidgets('离线模型配置样板', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(const ModelPage()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
    await tester.pump(const Duration(seconds: 3));
    await expectGolden(find.byType(ModelPage), 'model-offline.png');
  });

  testWidgets('消息与聊天设计系统样板', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(Scaffold(
      appBar: AppBar(title: const Text('XiCore')),
      body: ListView(padding: const EdgeInsets.all(16), children: const [
        Text('消息', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
        SizedBox(height: 12),
        TideCard(child: ListTile(leading: CircleAvatar(child: Icon(Icons.person_outline)), title: Text('温柔陪伴'), subtitle: Text('在的，今天想聊点什么？'), trailing: Text('10:24'))),
        SizedBox(height: 24),
        Align(alignment: Alignment.centerLeft, child: TideCard(child: Text('早上好，今天有什么想先处理的事情吗？'))),
        SizedBox(height: 10),
        Align(alignment: Alignment.centerRight, child: TideCard(child: Text('先帮我梳理一下今天的安排。'))),
      ]),
      bottomNavigationBar: NavigationBar(destinations: const [
        NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: '消息'),
        NavigationDestination(icon: Icon(Icons.people_outline), label: '动态'),
        NavigationDestination(icon: Icon(Icons.person_outline), label: '我的'),
      ]),
    )));
    await tester.pump(const Duration(milliseconds: 300));
    await expectGolden(find.byType(Scaffold), 'messages-chat-sample.png');
  });
}
