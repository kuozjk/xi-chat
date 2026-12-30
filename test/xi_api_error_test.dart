import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/xi_api.dart';
import 'package:xi_chat/character/character.dart';

void main() {
  group('XiApiException.fromStatus', () {
    test('401/403 是未登录', () {
      expect(XiApiException.fromStatus(401, null).kind, XiErrorKind.unauthorized);
      expect(XiApiException.fromStatus(403, null).kind, XiErrorKind.unauthorized);
    });
    test('404/502/503/504 是引擎未就绪', () {
      for (final c in [404, 502, 503, 504]) {
        expect(XiApiException.fromStatus(c, null).kind, XiErrorKind.notReady);
      }
    });
    test('402 余额不足说人话（BYOK）', () {
      expect(XiApiException.fromStatus(402, null).message, contains('余额不足'));
    });
    test('500 是服务端错误，保留服务端文案', () {
      final e = XiApiException.fromStatus(500, '模型没配置');
      expect(e.kind, XiErrorKind.server);
      expect(e.message, '模型没配置');
    });
  });

  group('XiApiException.fromError', () {
    test('超时映射成人话', () {
      final e = XiApiException.fromError(TimeoutException('x'));
      expect(e.kind, XiErrorKind.timeout);
      expect(e.message, contains('等太久'));
    });
    test('连接拒绝是引擎未就绪', () {
      final e = XiApiException.fromError(const SocketException('refused'));
      expect(e.kind, XiErrorKind.notReady);
    });
    test('已有分类不重复包装', () {
      const orig = XiApiException(XiErrorKind.server, '原样');
      expect(XiApiException.fromError(orig), same(orig));
    });
  });

  group('CharacterProfile 通用角色模型', () {
    test('模板可复制成独立角色，改副本不影响模板', () {
      final t = kCharacterTemplates.first;
      final p = CharacterProfile.fromTemplate(t);
      p.name = '改过的名字';
      expect(t.name, isNot('改过的名字'));
      expect(p.id, isNotEmpty);
      expect(p.templateId, t.id);
    });
    test('空白角色可从零创建', () {
      final p = CharacterProfile.blank(name: '阿蓝');
      expect(p.templateId, 'blank');
      expect(p.name, '阿蓝');
      expect(p.composedPersona(), contains('阿蓝'));
    });
    test('新字段往返保存，旧数据兼容', () {
      final p = CharacterProfile.blank()..avatarPath = '/tmp/a.png'..voiceId = 'v1';
      final q = CharacterProfile.fromJson(p.toJson());
      expect(q.id, p.id);
      expect(q.avatarPath, '/tmp/a.png');
      expect(q.voiceId, 'v1');
      final old = CharacterProfile.fromJson({'name': '旧角色'});
      expect(old.name, '旧角色');
      expect(old.avatarPath, '');
    });
  });
}

// 服务商抽象单独分组在文件末尾追加会破坏结构，见 model_provider_test.dart
