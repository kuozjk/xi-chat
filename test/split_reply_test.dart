import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/message_split.dart';

void main() {
  test('空文本返回空', () {
    expect(splitReply('   '), isEmpty);
  });

  test('短句不拆', () {
    expect(splitReply('你好呀'), ['你好呀']);
  });

  test('长句会拆成多条，拼回原文不变', () {
    const t = '今天天气很好，我们出去玩吧！你想去哪里呀？要不去公园吧，我带你去吃好吃的。然后再去河边走走，晚上一起看星星。';
    final r = splitReply(t);
    expect(r.length, greaterThan(1));
    expect(r.join(), t);
  });

  test('带代码块不拆', () {
    const t = '看这个：\n```\nprint("hi");\n```\n好了。';
    expect(splitReply(t), [t]);
  });

  _revealTimingTests();

  test('最多 6 条', () {
    final t = List.generate(12, (i) => '第$i句话很长很长很长很长很长。').join();
    expect(splitReply(t).length, lessThanOrEqualTo(6));
  });
}

void _revealTimingTests() {
  group('分条时序：不整段闪现、不消失重发', () {
    const t = '今天天气很好，我们出去玩吧！你想去哪里呀？要不去公园吧，我带你去吃好吃的。然后再去河边走走，晚上一起看星星。';

    test('分条开：流式生成中整段扣住，一段都不露', () {
      final r = replyPartsFor(splitOn: true, live: true, text: t);
      expect(r.parts.length, greaterThan(1));
      expect(r.shown, 0);
    });

    test('分条开：落盘后从 0 开始逐段显示', () {
      final live = replyPartsFor(splitOn: true, live: true, text: t);
      final fin = replyPartsFor(
          splitOn: true,
          live: false,
          text: t,
          previousShown: live.shown,
          previousPartCount: live.parts.length);
      expect(fin.shown, 0);
      expect(fin.parts, live.parts);
    });

    test('分条开：没流式、直接落盘也从 0 逐段显示', () {
      final fin = replyPartsFor(splitOn: true, live: false, text: t);
      expect(fin.shown, 0);
    });

    test('分条开：短句拆不出多段，落盘整段一次', () {
      final fin = replyPartsFor(splitOn: true, live: false, text: '好呀');
      expect(fin.parts, ['好呀']);
      expect(fin.shown, 1);
    });

    test('分条关：流式和落盘都整段一次', () {
      expect(replyPartsFor(splitOn: false, live: true, text: t).shown, 1);
      final fin = replyPartsFor(splitOn: false, live: false, text: t);
      expect(fin.parts, [t]);
      expect(fin.shown, 1);
    });

    test('整段已经露过：直接全显示，不消失重发', () {
      final fin = replyPartsFor(
          splitOn: true,
          live: false,
          text: t,
          previousShown: 1,
          previousPartCount: 1);
      expect(fin.shown, fin.parts.length);
    });

    test('重复落盘事件：保持已显示段数，不从头来', () {
      final fin = replyPartsFor(
          splitOn: true,
          live: false,
          text: t,
          previousShown: 2,
          previousPartCount: 4);
      expect(fin.shown, 2);
    });

    test('重拉历史：逐段显示到哪接着哪', () {
      expect(
          carryShownOnReload(
              splitOn: true, newPartCount: 4, oldShown: 2, oldPartCount: 4),
          2);
      // 流式扣住时重拉到落盘版：仍从 0 逐段，不整段跳出来
      expect(
          carryShownOnReload(
              splitOn: true, newPartCount: 4, oldShown: 0, oldPartCount: 3),
          0);
      // 已全部显示：保持全部
      expect(
          carryShownOnReload(
              splitOn: true, newPartCount: 4, oldShown: 4, oldPartCount: 4),
          4);
    });

    test('重拉历史：刚到的新回复逐段，第一次打开不重播旧记录', () {
      expect(
          carryShownOnReload(
              splitOn: true, newPartCount: 4, isNewArrival: true),
          0);
      expect(carryShownOnReload(splitOn: true, newPartCount: 4), 4);
      expect(
          carryShownOnReload(
              splitOn: false, newPartCount: 4, isNewArrival: true),
          4);
    });
  });
}
