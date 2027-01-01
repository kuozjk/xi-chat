// 回归 C 组：模型未知不报未配置 / 记忆条数同口径 /
// 动态长文折叠明示可展开 / 小字号窄屏不挤压溢出。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/model_provider.dart';
import 'package:xi_chat/main.dart';
import 'package:xi_chat/memory/memory_merge.dart';
import 'package:xi_chat/moments/moment_text.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/tide.dart';

void main() {
  test('模型未知/未确认不显示未配置，确认真没有才显示', () {
    final unknown = resolveModelConfigState(
        configured: false, pendingSync: false, summaryKnown: false);
    expect(unknown, ModelConfigState.unknown);
    expect(modelConfigStateLabel(unknown), '没确认到');
    expect(
        resolveModelConfigState(
            configured: false, pendingSync: false, summaryKnown: true),
        ModelConfigState.unconfigured);
    expect(
        modelConfigStateLabel(resolveModelConfigState(
            configured: false, pendingSync: false, summaryKnown: true)),
        '未配置');
    // 已配置/待同步不被未知盖掉
    expect(
        resolveModelConfigState(
            configured: true, pendingSync: false, summaryKnown: false),
        ModelConfigState.configured);
    expect(
        resolveModelConfigState(
            configured: false, pendingSync: true, summaryKnown: false),
        ModelConfigState.pendingSync);
  });

  test('记忆条数同口径：本机全数、引擎去重、空条目不数', () {
    final local = [
      {'text': '喜欢咖啡'},
      {'text': '喜欢咖啡'}, // 本机同文两条是两条
      {'text': '考试在三月'},
    ];
    final remote = [
      {'text': '喜欢咖啡'}, // 与本机同文不重复
      {'text': ' 考试在三月 '},
      {'text': '住在宿舍'},
      {'text': '住在宿舍'}, // 引擎内部同文只数一条
      {'text': '  '}, // 空不算
      {'text': ''},
    ];
    expect(mergeMemoryItems(local, remote).length, 4);
    expect(
        unifiedMemoryCount(local.map((e) => e['text']!),
            remote.map((e) => e['text']!)),
        4);
    // 归属过滤：无归属旧记忆只归主角色
    final items = [
      {'text': 'a', 'characterId': 'c1'},
      {'text': 'b', 'characterId': ''},
      {'text': 'c', 'characterId': 'c2'},
    ];
    expect(
        filterMemoryOwner(items, characterId: 'c1', isMain: true).length, 2);
    expect(
        filterMemoryOwner(items, characterId: 'c1', isMain: false).length, 1);
  });

  test('动态长文折叠预览明示截断，短文不折', () {
    expect(momentNeedsExpand('今天天气不错'), isFalse);
    final long = '这是一条很长的动态。' * 40;
    expect(momentNeedsExpand(long), isTrue);
    final preview = momentPreview(long);
    expect(preview.length, lessThan(long.length));
    expect(preview.endsWith('…'), isTrue);
    final manyLines = List.filled(10, '一行').join('\n');
    expect(momentNeedsExpand(manyLines), isTrue);
    expect(momentPreview(manyLines).endsWith('…'), isTrue);
  });

  test('小字号有效倍率保底，不叠没', () {
    expect(xiEffectiveTextScale(system: 0.85, app: 0.9, bigMode: false), 0.9);
    expect(xiEffectiveTextScale(system: 0.7, app: 1.0, bigMode: false), 0.9);
    expect(xiEffectiveTextScale(system: 1.0, app: 1.0, bigMode: false), 1.0);
  });

  Widget app(Widget child, {double scale = 0.85}) => MaterialApp(
        theme: xiTheme(true),
        builder: (context, c) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: c!,
        ),
        home: Scaffold(body: child),
      );

  testWidgets('动态长文先折叠，点展开全文看全、再收起', (tester) async {
    final long = '${'前半段内容。' * 30}结尾在这里';
    await tester.pumpWidget(app(
        SingleChildScrollView(child: MomentText(long, fontSize: 15))));
    expect(find.textContaining('展开全文'), findsOneWidget);
    expect(find.textContaining('结尾在这里'), findsNothing);
    await tester.tap(find.textContaining('展开全文'));
    await tester.pump();
    expect(find.textContaining('结尾在这里'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);
    await tester.tap(find.text('收起'));
    await tester.pump();
    expect(find.textContaining('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('小字号窄屏：列表行/胶囊/按钮不挤压溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(
      ListView(children: [
        const TideListTile(
          leading: TideIconCircle(child: Icon(Icons.diamond_outlined)),
          title: '一家名字很长的模型服务',
          subtitle: '还没确认到 · 引擎连上后这里会显示真的状态，点进去也能填钥匙',
          trailing: TideCapsuleTag('没确认到', small: true),
        ),
        const TideListTile(
          leading: TideIconCircle(child: Icon(Icons.psychology_outlined)),
          title: '记忆',
          subtitle: '共 162 条 · 自己记的 100 · 我让记的 62',
          trailingText: '162 条（本机）',
        ),
        Row(children: [
          const TideCapsuleTag('确认中 · 本机记忆', filled: true),
          const SizedBox(width: 8),
          Expanded(
              child: Text('当前角色 · 一个名字很长很长的角色',
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        TidePillButton(label: '展开全文（共 500 字）', small: true, onTap: () {}),
        TidePillButton(label: '重试同步', onTap: () {}),
      ]),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.text('没确认到'), findsOneWidget);
  });
}
