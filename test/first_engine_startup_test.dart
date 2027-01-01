import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_bootstrap.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/main.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/pages/splash_page.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

import 'golden_helper.dart';

void main() {
  final effects = <String>[];
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      if (call.method == 'playEffect') {
        effects.add((call.arguments as Map)['name'] as String);
        return true;
      }
      return null;
    });
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_first_startup').path;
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
  });

  setUp(() {
    effects.clear();
    EngineStatus.I.reset();
    for (final name in [
      EngineBootstrap.readyOnceFile,
      EngineBootstrap.welcomeSeenFile,
      'engine-status.txt',
    ]) {
      final f = XiPaths.file(name);
      if (f.existsSync()) f.deleteSync();
    }
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'));
  }

  test('首屏路由：只首次等引擎，之后直达', () async {
    expect(
      EngineBootstrap.routeFor(welcomeSeen: false, engineReadyOnce: false),
      InitialRoute.firstEngineStartup,
    );
    expect(
      EngineBootstrap.routeFor(welcomeSeen: false, engineReadyOnce: true),
      InitialRoute.welcome,
    );
    expect(
      EngineBootstrap.routeFor(welcomeSeen: true, engineReadyOnce: false),
      InitialRoute.home,
    );
    expect(
      EngineBootstrap.routeFor(welcomeSeen: true, engineReadyOnce: true),
      InitialRoute.home,
    );

    // 老用户已完成欢迎引导但没有新标记：直接首页并补标记，不再看准备页。
    XiPaths.file(EngineBootstrap.welcomeSeenFile).writeAsStringSync('1');
    expect(await EngineBootstrap.resolveInitialRoute(), InitialRoute.home);
    expect(XiPaths.file(EngineBootstrap.readyOnceFile).existsSync(), isTrue);
  });

  test('引擎插件同步清单包含全部 lib 文件，漏一个登录接口就没了', () {
    // routes.js/index.js 引用的每个 ./x.js 都必须在 EngineService
    // 启动同步清单里、且 assets 里有原件；漏了 media-gen.js 时整个
    // 网关插件加载失败，界面卡在「已就绪 · 连接确认」。
    final service =
        File('android/app/src/main/kotlin/cn/xiaoxi/chat/EngineService.kt')
            .readAsStringSync();
    final libDir = Directory('engine/xiaoxi-unify/lib');
    for (final f in libDir.listSync().whereType<File>()) {
      final name = f.path.split('/').last;
      if (!name.endsWith('.js')) continue;
      expect(service, contains('"$name"'),
          reason: '$name 不在 EngineService 同步清单里');
      expect(
          File('android/app/src/main/assets/engine/xiaoxi-unify/lib/$name')
              .existsSync(),
          isTrue,
          reason: 'assets 里缺 $name');
    }
  });

  testWidgets('首次启动等真实状态，不按秒数放行', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    XiPaths.file('engine-status.txt').writeAsStringSync(
        '正在启动引擎，等待就绪…\n${DateTime.now().millisecondsSinceEpoch}');

    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        home: const SplashPage(),
      ));
      // 超过旧版 1.5 秒放行线：没真连上就还停在准备界面。
      await Future<void>.delayed(const Duration(milliseconds: 1800));
    });
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SplashPage), findsOneWidget);
    expect(find.text('正在启动引擎，等待就绪…'), findsOneWidget);
    expect(find.text('准备环境'), findsOneWidget);
    expect(find.text('铺设环境'), findsOneWidget);
    expect(find.text('启动引擎'), findsOneWidget);
    expect(find.text('连接确认'), findsOneWidget);
    expect(find.textContaining('只等这一次，之后打开直接进'), findsOneWidget);
    expect(find.text('点一下跳过'), findsNothing);
    await expectGoldenFile(
      find.byType(MaterialApp),
      '../../goals/xi-chat/files/screenshots-first-startup/first-engine-startup.png',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('引擎真连上才落标记并进入', (tester) async {
    EngineStatus.I.debugSet(EngineConnection.connected);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        home: const SplashPage(),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 300));

    expect(XiPaths.file(EngineBootstrap.readyOnceFile).existsSync(), isTrue);
    // 启动叮当：真就绪时播一次 start 音效。
    expect(effects, ['start']);
    expect(find.byType(SplashPage), findsNothing);
    expect(find.byType(WelcomePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('之后打开直接首页，不闪准备界面', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(const XiApp(initialRoute: InitialRoute.home));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(SplashPage), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('等待秒数逐秒流动，不等步骤完成才跳', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 不写状态文件：步骤一直停在第一步，秒数也必须自己走。
    int secondsShown() {
      final t = tester.widget<Text>(find.textContaining('已等待')).data!;
      final m = RegExp(r'已等待 (\d+):(\d+)').firstMatch(t)!;
      return int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
    }

    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme(),
        home: const SplashPage(),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 1300));
    });
    await tester.pump();
    final first = secondsShown();
    expect(first, greaterThanOrEqualTo(1));

    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1300)));
    await tester.pump();
    expect(secondsShown(), greaterThan(first));
    expect(find.byType(SplashPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
