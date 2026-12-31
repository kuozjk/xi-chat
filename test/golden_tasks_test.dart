// ignore_for_file: unnecessary_overrides
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/tasks_page.dart';
import 'package:xi_chat/tasks/tasks_cache.dart';
import 'package:xi_chat/widgets/tide.dart';
import 'package:xi_chat/xi_paths.dart';

class _RealHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = _RealHttpOverrides();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_tasks').path;
    await TasksCache.save([
      {
        'id': 'night',
        'title': '晚间复盘',
        'prompt': '陪我复盘今天学了什么，列出明天先做的一件事',
        'time': '21:30',
        'status': 'active'
      },
      {
        'id': 'morning',
        'title': '晨间提醒',
        'prompt': '提醒我吃早饭，看看今天的复习安排',
        'time': '7:30',
        'status': 'active'
      },
      {
        'id': 'morning',
        'title': '晨间提醒',
        'prompt': '重复的一份不该出现',
        'time': '07:30',
        'status': 'active'
      },
      {
        'id': 'paused',
        'title': '周末整理',
        'prompt': '整理这一周的错题',
        'time': '20:00',
        'status': 'paused'
      },
    ]);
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
      appBarTheme: base.appBarTheme.copyWith(
          titleTextStyle: base.appBarTheme.titleTextStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      chipTheme: base.chipTheme.copyWith(
          labelStyle:
              base.chipTheme.labelStyle?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle: base.dialogTheme.titleTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const TasksPage()));
      await Future.delayed(const Duration(milliseconds: 900));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('tasks offline shows cache, no spinner', (tester) async {
    await pump(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('离线 · 本机记录'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('共 3 个定时任务'), findsOneWidget);
    expect(find.text('晨间提醒'), findsOneWidget);
    expect(find.textContaining('重复的一份'), findsNothing);
    expect(find.textContaining('每天 07:30'), findsOneWidget);
    expect(find.textContaining('已暂停'), findsOneWidget);
    // 离线新建、跑一次、暂停/恢复、删除都压暗不可点
    expect(find.text('暂停'), findsWidgets);
    expect(find.text('恢复'), findsOneWidget);
    expect(find.text('删除'), findsWidgets);
    for (final b
        in tester.widgetList<TidePillButton>(find.byType(TidePillButton))) {
      if (const {'新建任务', '跑一次', '暂停', '恢复', '删除'}.contains(b.label)) {
        expect(b.onTap, isNull, reason: '离线「${b.label}」应禁用');
      }
    }
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/tasks-offline.png');
    // 点任务看详情子页，完整内容不在列表重复堆
    await tester.tap(find.text('晨间提醒'));
    await tester.pumpAndSettle();
    expect(find.text('每天 07:30'), findsOneWidget);
    expect(find.textContaining('提醒我吃早饭'), findsWidgets);
    expect(find.text('关闭'), findsOneWidget);
    // 详情里也有暂停/删除胶囊，离线同样禁用并说明
    expect(find.textContaining('连上才能暂停和删除'), findsWidgets);
    for (final b
        in tester.widgetList<TidePillButton>(find.byType(TidePillButton))) {
      if (const {'暂停', '恢复', '删除'}.contains(b.label)) {
        expect(b.onTap, isNull, reason: '离线详情「${b.label}」应禁用');
      }
    }
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/tasks-detail.png');
  });

  testWidgets('tasks online, create validation and run', (tester) async {
    HttpServer? server;
    var created = '';
    var ran = '';
    final edits = <String>[];
    final items = <Map<String, dynamic>>[
      {
        'id': 'morning',
        'title': '晨间提醒',
        'prompt': '提醒我吃早饭',
        'time': '07:30',
        'status': 'active',
        'active': true,
      },
    ];
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      XiApi.debugSetBaseForTest('http://127.0.0.1:${server!.port}');
      server!.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        final body = await utf8.decoder.bind(req).join();
        if (req.uri.path == '/api/tasks') {
          req.response.write(jsonEncode({'ok': true, 'items': items}));
        } else if (req.uri.path == '/api/task') {
          edits.add(body);
          final j = jsonDecode(body) as Map;
          final action = j['action'].toString();
          if (action == 'delete') {
            items.removeWhere((e) => e['id'] == j['id']);
          } else {
            for (final e in items.where((e) => e['id'] == j['id'])) {
              e['active'] = action == 'resume';
              e['status'] = action == 'resume' ? 'active' : 'paused';
            }
          }
          req.response.write(jsonEncode({'ok': true}));
        } else if (req.uri.path == '/api/task/new') {
          created = body;
          req.response.write(jsonEncode({'ok': true}));
        } else if (req.uri.path == '/api/task/run') {
          ran = body;
          req.response.write(jsonEncode({'ok': true}));
        } else {
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'ok': false, 'error': 'not found'}));
        }
        await req.response.close();
      });
    });
    addTearDown(() {
      XiApi.debugSetBaseForTest(null);
      server?.close(force: true);
    });

    // 真请求与假时钟交替推进：方法通道/弹窗动画在假区、HTTP 在真区，
    // 只等一边会卡住另一边。
    Future<void> settleReal() async {
      for (var i = 0; i < 4; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await pump(tester);
    expect(find.text('已连接'), findsOneWidget);
    await tester.tap(find.text('新建任务'));
    await tester.pumpAndSettle();
    expect(find.text('新建定时任务'), findsOneWidget);
    expect(find.text('名字'), findsOneWidget);
    expect(find.text('要做什么'), findsOneWidget);
    expect(find.text('每天几点'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/tasks-new.png');
    // 空着点建：先校验说人话，不发请求
    await tester.tap(find.text('建任务'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('先给任务起个名字'), findsOneWidget);
    expect(created, isEmpty);
    await tester.enterText(find.byType(TextField).at(0), '睡前提醒');
    await tester.enterText(find.byType(TextField).at(1), '提醒我早点休息');
    await tester.enterText(find.byType(TextField).at(2), '9:05');
    await tester.runAsync(() async {
      await tester.tap(find.text('建任务'));
      await Future.delayed(const Duration(milliseconds: 600));
    });
    await tester.pump(const Duration(milliseconds: 400));
    expect(created, contains('睡前提醒'));
    expect(created, contains('09:05'));
    // 跑一次真发请求
    await tester.runAsync(() async {
      await tester.tap(find.text('跑一次').first);
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(ran, contains('morning'));
    // 暂停：真发 POST /api/task pause，列表变已暂停并出现恢复
    await tester.runAsync(() => tester.tap(find.text('暂停')));
    await settleReal();
    expect(edits.join(), contains('"action":"pause"'));
    expect(edits.join(), contains('morning'));
    expect(find.textContaining('已暂停'), findsWidgets);
    expect(find.text('恢复'), findsOneWidget);
    // 恢复
    await tester.runAsync(() => tester.tap(find.text('恢复')));
    await settleReal();
    expect(edits.join(), contains('"action":"resume"'));
    expect(find.text('暂停'), findsOneWidget);
    // 删除先弹确认，点算了不发请求
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除「晨间提醒」？'), findsOneWidget);
    expect(find.text('确认删除'), findsOneWidget);
    await expectGoldenFile(
        find.byType(MaterialApp), 'goldens/tasks-delete-confirm.png');
    await tester.tap(find.text('算了'));
    await tester.pumpAndSettle();
    expect(edits.join(), isNot(contains('"action":"delete"')));
    expect(find.text('晨间提醒'), findsOneWidget);
    // 确认删除：真发请求，任务从列表消失
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(find.text('确认删除')));
    await settleReal();
    expect(edits.join(), contains('"action":"delete"'));
    expect(find.text('晨间提醒'), findsNothing);
    expect(find.text('还没有定时任务'), findsOneWidget);
    // 排队的提示条定时器走完，不留 pending timer
    await tester.pump(const Duration(seconds: 30));
  });
}
