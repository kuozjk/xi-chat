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

  test('最多 6 条', () {
    final t = List.generate(12, (i) => '第$i句话很长很长很长很长很长。').join();
    expect(splitReply(t).length, lessThanOrEqualTo(6));
  });
}
