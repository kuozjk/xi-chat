import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的 screenshots-work-progress。
Future<void> shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-work-progress/$name.png'));
}

ThemeData testTheme() {
  final theme = xiTheme(true);
  return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
}

Map<String, dynamic> step(String desc,
        {bool done = false, bool ok = true, String summary = ''}) =>
    {
      'name': 'bash',
      'arg': 'description=$desc command=echo hi',
      'done': done,
      'ok': ok,
      'summary': summary,
    };

Widget wrap(List<Widget> cards) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: GlassRoot(
          child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(children: cards),
        ),
      )),
    );

void main() {
  setUpAll(() async {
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

  group('阶段判定', () {
    test('想办法→动手做→等你点头→收尾', () {
      expect(workStageIndex(active: true, stepCount: 0, waitingApproval: false),
          0);
      expect(workStageIndex(active: true, stepCount: 2, waitingApproval: false),
          1);
      expect(
          workStageIndex(active: true, stepCount: 2, waitingApproval: true), 2);
      expect(
          workStageIndex(active: false, stepCount: 2, waitingApproval: false),
          3);
    });
    test('步骤名字说人话', () {
      expect(workStepLabel(step('整理复习资料')), '整理复习资料');
      expect(workToolLabel('bash'), '想帮你跑个命令');
    });
  });

  testWidgets('阶段卡：进行中、等点头、完成、失败一张卡看全', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var approved = 0;
    await tester.pumpWidget(wrap([
      WorkProgressCard(
        steps: [
          step('找复习资料', done: true, summary: '找到 3 份'),
          step('整理成讲义'),
          step('检查一遍'),
        ],
        active: true,
        currentLabel: '整理成讲义',
        onTap: () {},
      ),
      WorkProgressCard(
        steps: [
          step('看文件', done: true),
          step('改文件'),
        ],
        active: true,
        waitingApproval: true,
        onTap: () {},
        approvalChild: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('想帮你改个文件',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                  child: TidePillButton(
                      label: '允许这一次', small: true, onTap: () => approved++)),
              const SizedBox(width: 8),
              Expanded(
                  child: TidePillButton(
                      label: '这个聊天里都行',
                      small: true,
                      primary: false,
                      onTap: () {})),
              TextButton(onPressed: () {}, child: const Text('不许')),
            ]),
          ],
        ),
      ),
      WorkProgressCard(
        steps: [
          step('找资料', done: true),
          step('写讲义', done: true, ok: false, summary: '没写成'),
        ],
        active: false,
        onTap: () {},
      ),
    ]));
    await tester.pump(const Duration(milliseconds: 300));

    // 进行中：第几步、每步状态、阶段都在
    expect(find.text('正在帮你处理'), findsOneWidget);
    expect(find.textContaining('第 2/3 步'), findsOneWidget);
    expect(find.text('正在做'), findsOneWidget);
    expect(find.text('完成'), findsWidgets);
    expect(find.text('想办法'), findsWidgets);
    expect(find.text('动手做'), findsWidgets);
    expect(find.text('收尾'), findsWidgets);
    // 等点头：审批嵌在卡里，按钮能点
    expect(find.text('等你点头再继续'), findsOneWidget);
    expect(find.text('等你点头'), findsWidgets);
    await tester.tap(find.text('允许这一次'));
    expect(approved, 1);
    // 失败如实写，不假报完成
    expect(find.text('处理完了，有 1 步没成'), findsOneWidget);
    expect(find.text('没成'), findsWidgets);
    await shot(tester, 'work-progress-cards');
  });

  testWidgets('阶段卡：整体失败和全完成', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap([
      WorkProgressCard(
        steps: [step('查资料', done: true), step('写东西')],
        active: false,
        turnFailed: true,
        failedHint: '看看网络，或点重试',
        onTap: () {},
      ),
      WorkProgressCard(
        steps: [step('查资料', done: true), step('写东西', done: true)],
        active: false,
        onTap: () {},
      ),
    ]));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('这一步没成'), findsOneWidget);
    expect(find.text('看看网络，或点重试'), findsOneWidget);
    expect(find.text('没跑完'), findsOneWidget);
    expect(find.text('处理完了'), findsOneWidget);
    await shot(tester, 'work-progress-failed-done');
  });

  group('步骤折叠：只露最新 3 步', () {
    test('隐藏步数口径', () {
      expect(toolStepsHiddenCount(0, expanded: false), 0);
      expect(toolStepsHiddenCount(3, expanded: false), 0);
      expect(toolStepsHiddenCount(7, expanded: false), 4);
      expect(toolStepsHiddenCount(7, expanded: true), 0);
    });

    List<Map<String, dynamic>> manySteps(int n, {bool allDone = false}) => [
          for (var i = 1; i <= n; i++) step('第$i件事', done: allDone || i < n),
        ];

    testWidgets('进行中 7 步：只露最新 3 步，点开看全部，再收起', (tester) async {
      await tester.pumpWidget(wrap([
        WorkProgressCard(
          key: const ValueKey('card'),
          steps: manySteps(7),
          active: true,
          onTap: () {},
        ),
      ]));
      await tester.pump(const Duration(milliseconds: 100));

      // 最新 3 步在，前面 4 步折起来，并写明总数。
      expect(find.text('第5件事'), findsOneWidget);
      expect(find.text('第6件事'), findsOneWidget);
      expect(find.text('第7件事'), findsOneWidget);
      expect(find.text('第1件事'), findsNothing);
      expect(find.text('第4件事'), findsNothing);
      expect(find.textContaining('前面还有 4 步'), findsOneWidget);
      expect(find.textContaining('共 7 步'), findsWidgets);

      // 点开看全部。
      await tester.tap(find.textContaining('前面还有 4 步'));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 1; i <= 7; i++) {
        expect(find.text('第$i件事'), findsOneWidget);
      }
      expect(find.textContaining('前面还有'), findsNothing);

      // 收起，回到最新 3 步。
      await tester.tap(find.textContaining('收起，只看最新 3 步'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第1件事'), findsNothing);
      expect(find.text('第7件事'), findsOneWidget);
      expect(find.textContaining('前面还有 4 步'), findsOneWidget);
    });

    testWidgets('完成态同样只留最新 3 步 + 总数，展开/收起可用', (tester) async {
      await tester.pumpWidget(wrap([
        WorkProgressCard(
          steps: manySteps(6, allDone: true),
          active: false,
          onTap: () {},
        ),
      ]));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('处理完了'), findsOneWidget);
      expect(find.textContaining('共 6 步'), findsWidgets);
      expect(find.text('第4件事'), findsOneWidget);
      expect(find.text('第6件事'), findsOneWidget);
      expect(find.text('第3件事'), findsNothing);
      expect(find.textContaining('前面还有 3 步'), findsOneWidget);

      await tester.tap(find.textContaining('前面还有 3 步'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第1件事'), findsOneWidget);

      await tester.tap(find.textContaining('收起，只看最新 3 步'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第1件事'), findsNothing);
      expect(find.text('第6件事'), findsOneWidget);
    });

    testWidgets('展开后这一轮做完，自动收回最新 3 步', (tester) async {
      Widget card(bool active) => wrap([
            WorkProgressCard(
              key: const ValueKey('card'),
              steps: manySteps(5, allDone: !active),
              active: active,
              onTap: () {},
            ),
          ]);
      await tester.pumpWidget(card(true));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.textContaining('前面还有 2 步'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('第1件事'), findsOneWidget);

      await tester.pumpWidget(card(false));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('处理完了'), findsOneWidget);
      expect(find.text('第1件事'), findsNothing);
      expect(find.text('第5件事'), findsOneWidget);
      expect(find.textContaining('前面还有 2 步'), findsOneWidget);
    });
  });
}
