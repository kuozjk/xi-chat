// 上下文优化 + 聊天补强证据测试：记忆字数改前/改后、静态哈希稳定、
// 用量显示文案、离线排队/置顶/收藏/隐藏/链接防钓鱼/文件大小。
// 截图是电脑渲染（非真机），存 goals 目录标注。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/chat_extras.dart';
import 'package:xi_chat/chat/context_status.dart';
import 'package:xi_chat/chat/model_error.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

import 'golden_helper.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_ctx_');
    XiPaths.dirOverride = dir.path;
    await LocalMemoryStore.load();
    for (final e in LocalMemoryStore.items.toList()) {
      await LocalMemoryStore.remove(e.id);
    }
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('B 记忆减量：相关≤8+最近≤5、整块≤600字、单条截120（改前30条对照）', () async {
    // 40 条约 32 字的记忆（方案里的估算口径）
    for (var i = 0; i < 40; i++) {
      await LocalMemoryStore.add('第$i件事：哥喜欢在周末去河边散步，顺便买一杯热美式咖啡回来慢慢喝',
          characterId: 'c1');
    }
    await LocalMemoryStore.add('长'.padRight(300, '长'), characterId: 'c1');
    final text =
        LocalMemoryStore.promptText(characterId: 'c1', query: '周末散步喝什么咖啡');
    final lines = text.split('\n').where((l) => l.startsWith('- ')).length;
    // 改前算法模拟：恒定 30 条
    final oldChars = LocalMemoryStore.forCharacter('c1')
        .take(30)
        .fold<int>(0, (n, e) => n + e.text.length + 3);
    // ignore: avoid_print
    print('[evidence] memory prompt chars=${text.length} lines=$lines '
        'old30chars~$oldChars');
    expect(text.length, lessThanOrEqualTo(600));
    expect(lines, lessThanOrEqualTo(13));
    expect(oldChars, greaterThan(text.length));
    // 单条截断：300 字长记忆进来也只占 120+省略号
    final withLong = LocalMemoryStore.promptText(characterId: 'c1');
    expect(withLong.length, lessThanOrEqualTo(600));
    expect(withLong, contains('…'));
    // 稳定次序：同一输入逐字节一致
    expect(LocalMemoryStore.promptText(characterId: 'c1', query: '周末散步喝什么咖啡'),
        text);
  });

  test('A 静态段哈希稳定：动态变静态不变', () {
    final a = CharacterStore.personaHash('汐', '人设+称呼叫哥', '记忆一');
    final b = CharacterStore.personaHash('汐', '人设+称呼叫哥', '记忆二换了');
    final c = CharacterStore.personaHash('汐', '人设改了', '记忆一');
    expect(a, isNot(b)); // 整包哈希含动态，变了要重推
    expect(CharacterStore.personaHash('汐', '人设+称呼叫哥', ''),
        CharacterStore.personaHash('汐', '人设+称呼叫哥', ''));
    expect(a, isNot(c));
    // ignore: avoid_print
    print('[evidence] personaHash static-stable=$a dynamic-changed=$b');
  });

  test('D 用量文案：真实/估算/不知道分清，窗口探不到明说', () {
    final real = contextStatusLines({
      'available': true,
      'usage': {
        'source': 'real',
        'tokens': 6500,
        'input': 6000,
        'output': 500,
        'cumulativeInput': 60000,
        'cumulativeOutput': 5000,
      },
      'window': 10000,
      'tokenMode': 'save',
      'thresholdTokens': 5000,
      'thresholdPercent': 50,
      'lastCompact': {
        'at': 1767225600000,
        'auto': true,
        'ok': true,
        'compacted': true,
        'message': '压缩好了',
      },
    }).join('\n');
    expect(real, contains('真实用量'));
    expect(real, contains('窗口'));
    expect(real, contains('省额度'));
    expect(real, contains('自动触发'));
    final est = contextStatusLines({
      'available': true,
      'usage': {'source': 'estimate', 'tokens': 26000},
      'window': null,
      'tokenMode': 'balance',
      'thresholdTokens': 40000,
      'lastCompact': null,
    }).join('\n');
    expect(est, contains('估算'));
    expect(est, contains('上限不知道'));
    expect(est, contains('还没压过'));
    expect(contextStatusLines(null).single, contains('还没拉到'));
  });

  test('E 上下文满文案：不提删旧消息，引导立即压缩', () {
    final info = classifyModelError('context length exceeded: too many tokens');
    expect(info.detail, isNot(contains('删掉')));
    expect(info.detail, contains('立即压缩'));
    expect(info.action, '立即压缩');
  });

  test('聊天补强本机存储：离线排队/置顶/收藏/隐藏', () {
    expect(
        OutboxStore.add({
          'id': 'local-1',
          'localId': 'local-1',
          'sessionId': 's1',
          'text': '离线时打的话',
          'attachments': [],
          'tries': 0,
        }),
        isTrue);
    expect(OutboxStore.forSession('s1').single['text'], '离线时打的话');
    expect(OutboxStore.forSession('s2'), isEmpty);
    OutboxStore.bumpTries('local-1');
    expect(OutboxStore.forSession('s1').single['tries'], 1);
    expect(OutboxStore.remove('local-1'), isTrue);
    expect(OutboxStore.all(), isEmpty);

    expect(PinnedChats.toggle('s2'), isTrue);
    expect(PinnedChats.isPinned('s2'), isTrue);
    final sorted = PinnedChats.sortPinnedFirst([
      {'sessionId': 's1'},
      {'sessionId': 's2'},
      {'sessionId': 's3'},
    ], PinnedChats.all());
    expect(sorted.map((e) => e['sessionId']), ['s2', 's1', 's3']);
    PinnedChats.toggle('s2');
    expect(PinnedChats.isPinned('s2'), isFalse);

    expect(
        FavoriteMessages.toggle({
          'id': 'm1',
          'sessionId': 's1',
          'role': 'assistant',
          'text': '收藏这句',
          'time': 1,
          'savedAt': 2,
        }),
        isTrue);
    expect(FavoriteMessages.isFavorite('m1'), isTrue);
    expect(FavoriteMessages.all().single['text'], '收藏这句');

    expect(HiddenMessages.hide('s1', 'm9'), isTrue);
    expect(HiddenMessages.forSession('s1'), contains('m9'));
    expect(HiddenMessages.forSession('s2'), isEmpty);
  });

  test('链接防钓鱼 + 文件大小提前算', () {
    expect(LinkSafety.extractUrls('看 https://example.com/a 好'),
        ['https://example.com/a']);
    expect(LinkSafety.assess('https://example.com/a').$2, isEmpty);
    expect(LinkSafety.assess('http://1.2.3.4/login').$2.length,
        greaterThanOrEqualTo(2));
    expect(LinkSafety.assess('https://xn--80ak6aa92e.com/').$2,
        contains(predicate<String>((w) => w.contains('punycode'))));
    expect(LinkSafety.assess('https://t.cn/abc').$2,
        contains(predicate<String>((w) => w.contains('短链接'))));
    expect(LinkSafety.assess('https://example.com@evil.com/').$1, 'evil.com');
    expect(AttachmentSize.bytesFromBase64('aGVsbG8='), 5);
    expect(AttachmentSize.human(64 * 1024 * 1024), '64.0 MB');
  });

  testWidgets('渲染截图（电脑渲染非真机）：上下文用量 + 档位 + 收藏', (tester) async {
    tester.view.physicalSize = const Size(780, 1400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    // 渲染图要真字体，不然中文全是豆腐块（同 golden_chat 的做法）
    final loader = FontLoader('NotoSansCJK');
    var hasFont = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc',
    ]) {
      final f = File(path);
      if (!f.existsSync()) continue;
      hasFont = true;
      loader.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
    }
    if (hasFont) await loader.load();
    final theme = xiTheme(true);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK')),
      home: Scaffold(
        backgroundColor: const Color(0xFF0B1D2E),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('上下文与用量（渲染图，非真机）',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
                const SizedBox(height: 12),
                ContextStatusView(status: {
                  'available': true,
                  'usage': {
                    'source': 'real',
                    'tokens': 6500,
                    'input': 6000,
                    'output': 500,
                    'cumulativeInput': 60000,
                    'cumulativeOutput': 5000,
                  },
                  'window': 10000,
                  'tokenMode': 'balance',
                  'thresholdTokens': 6500,
                  'thresholdPercent': 65,
                  'lastCompact': {
                    'at': 1767225600000,
                    'auto': true,
                    'ok': true,
                    'compacted': true,
                    'message': '压缩好了：旧对话收成了摘要，长期记忆不会丢',
                  },
                }),
                const SizedBox(height: 8),
                TokenModeChips(value: 'balance', onChanged: (_) {}),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('真实用量'), findsWidgets);
    expect(find.text('省额度'), findsOneWidget);
    expect(find.text('效果优先'), findsOneWidget);
    await expectGoldenFile(find.byType(Scaffold),
        '../../goals/xi-chat/files/context-usage-render-20270101.png');
  });
}
