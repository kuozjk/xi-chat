import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/context_status.dart';

// fix3 #20：真实用量带缓存命中，累计只报已记录的，不冒充全程总量。
void main() {
  test('真实用量行含缓存命中与已记录累计', () {
    final lines = contextStatusLines({
      'usage': {
        'source': 'real',
        'tokens': 2200,
        'input': 2000,
        'output': 200,
        'cacheRead': 1500,
        'cumulativeInput': 3000,
        'cumulativeOutput': 300,
      },
      'window': 10000,
      'tokenMode': 'balance',
      'available': true,
    });
    expect(lines.first, contains('上一轮真实用量'));
    expect(lines.first, contains('缓存命中 1500'));
    expect(lines[1], contains('已记录的累计真实用量'));
  });
}
