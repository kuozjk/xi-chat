import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/voice_approval.dart';

/// 语音审批解析回归：以前拒绝分支有个裸「不」排在最前，
/// 「不用问了，以后都允许」这类话全被判成拒绝。
void main() {
  group('允许这一次', () {
    for (final s in [
      '允许',
      '允许这一次',
      '可以',
      '同意',
      '批准',
      '没问题',
      '好的',
      '行',
      '嗯',
      '对',
      '确认',
      '这一次',
      '只这一次',
      '不要一直允许，只这一次',
      // 双重否定不是拒绝
      '不拒绝',
      '不拒绝，允许他',
      '不是不行',
      '不不，允许',
      '允許這一次',
      'yes',
      'allow',
      'ok',
    ]) {
      test(s, () => expect(parseVoiceApproval(s), 'once'));
    }
  });

  group('同类事都行', () {
    for (final s in [
      '同类事三十分钟内都行',
      '同类都行',
      '都行',
      '都可以',
      '这个聊天里都行',
      '以后都允许',
      '一直允许',
      // 「不用问」拒绝的是问，不是这件事
      '不用问了',
      '不用问了，以后都允许',
      '可以不用再问',
      '不要问了，都行',
      '这还用问吗',
      'always allow',
    ]) {
      test(s, () => expect(parseVoiceApproval(s), 'session'));
    }
  });

  group('不许', () {
    for (final s in [
      '不许',
      '不行',
      '不可以',
      '不要',
      '不允许',
      '不同意',
      '拒绝',
      '算了',
      '不好',
      '不',
      '不不不',
      '嗯，不行',
      // 带时间范围的拒绝不能被「以后」判成 session
      '以后都不行',
      '以后也不要',
      '这一次也不行',
      'no',
      "don't allow",
      'reject',
    ]) {
      test(s, () => expect(parseVoiceApproval(s), 'reject'));
    }
  });

  group('听不出明确决定不猜', () {
    for (final s in ['', '   ', '可以吗', '允许吗', '好不好', '行不行', '等一下', '嗯……想想']) {
      test('「$s」', () => expect(parseVoiceApproval(s), isNull));
    }
  });
}
