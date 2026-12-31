import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/app_version.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/widgets/tide_x_badge.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_about').path;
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

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
    );
  }

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false, theme: theme(), home: page));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('about badge + version capsule, no duplicate sections',
      (tester) async {
    await pump(tester, const AboutPage());
    expect(find.byType(TideXBadge), findsOneWidget);
    expect(find.text('XiCore'), findsOneWidget);
    expect(find.text('版本 $kAppVersion'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('检查'), findsOneWidget);
    expect(find.text('隐私说明'), findsOneWidget);
    expect(find.text('开源许可'), findsOneWidget);
    // 旧三段裸排版已合并：不再有独立「关于本应用」「开源协议」段
    expect(find.text('关于本应用'), findsNothing);
    expect(find.text('开源协议'), findsNothing);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/about.png'));
  });

  testWidgets('update dialog capsules + actions', (tester) async {
    await pump(
        tester,
        Builder(
          builder: (context) => GlassRoot(
              child: Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showUpdateDialog(context,
                    tag: 'v0.6.0', url: 'https://example.com/x.apk'),
                child: const Text('打开'),
              ),
            ),
          )),
        ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text(kAppVersion), findsOneWidget);
    expect(find.text('v0.6.0'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/about-update.png'));
  });

  testWidgets('license subpage list + detail dialog', (tester) async {
    await pump(
        tester,
        const XiLicensePage(entries: [
          (title: 'flutter', body: 'BSD 3-Clause License\n\n示例许可全文。'),
          (title: 'http', body: 'BSD 3-Clause License\n\n示例许可全文。'),
        ]));
    expect(find.textContaining('用到的开源组件'), findsOneWidget);
    expect(find.text('flutter'), findsOneWidget);
    expect(find.text('http'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/about-license.png'));
    await tester.tap(find.text('flutter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('示例许可全文'), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/about-license-detail.png'));
  });
}
