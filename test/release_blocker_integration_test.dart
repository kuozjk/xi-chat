import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/local_model_store.dart';
import 'package:xi_chat/api/secure_config_error.dart';
import 'package:xi_chat/app_version.dart';
import 'package:xi_chat/chat/chat_extras.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/picker/xi_picker.dart';
import 'package:xi_chat/sync/cloud_sync.dart';
import 'package:xi_chat/xi_paths.dart';

/// 发布阻断整合收尾的跨批待办：
/// openFile 原生（源码核对）、picker 错误透传、30MB 口径统一、
/// 加密配置读坏显给用户、云恢复接聊天留档+精简包、版本三处一致。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('xi/audio');

  void mock(Future<Object?> Function(MethodCall) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, handler);
  }

  tearDown(() => mock((_) async => null));

  test('picker：文件过大透传人话错误，取消仍是 null', () async {
    mock((call) async => throw PlatformException(
        code: 'too_large', message: '文件超过 30MB，选个小一点的'));
    await expectLater(
        XiPicker.pick('file'),
        throwsA(isA<XiPickerException>()
            .having((e) => e.message, 'message', contains('30MB'))));
    mock((_) async => null);
    expect(await XiPicker.pick('file'), isNull);
  });

  test('附件上限与选择器统一 30MB', () {
    expect(AttachmentSize.pickerLimitBytes, 30 * 1024 * 1024);
  });

  test('加密配置读坏：模型/云同步 load 抛人话错，不静默回空', () async {
    mock((call) async => throw PlatformException(
        code: 'secure_config', message: '加密配置损坏，已保留原文件和备份，钥匙没有被清掉'));
    await expectLater(
        LocalModelStore.load(),
        throwsA(isA<SecureConfigException>()
            .having((e) => e.message, 'message', contains('模型钥匙'))
            .having((e) => e.message, 'message', contains('重新填'))));
    await expectLater(
        CloudSyncStore.load(),
        throwsA(isA<SecureConfigException>()
            .having((e) => e.message, 'message', contains('云同步账号'))));
  });

  test('云恢复：聊天存留档、引擎只收精简包、文案明说', () async {
    XiPaths.dirOverride = Directory.systemTemp.createTempSync().path;
    mock((_) async => true); // secureConfigSet 存同步记录
    Map<String, dynamic>? payload;
    final backup = <String, dynamic>{
      'exportedAt': '2027-01-01T00:00:00Z',
      'data': {
        'memories': [
          {'text': '记得喝水'}
        ],
        'moments': [
          {'text': '动态一条'}
        ],
        'persona': {'name': '汐'},
        'chat': [
          {'role': 'user', 'text': '你好'},
          {'role': 'assistant', 'text': '在呢'},
        ],
        'local': {
          'characters': {'list': []},
          'localMemories': [],
        },
      },
    };
    final msg = await cloudDownloadRestore(
      CloudSyncConfig(enabled: true),
      backup,
      ensureLogin: () async {},
      engineRestore: (p) async {
        payload = p;
        return {
          'restored': {'memories': 1, 'moments': 1, 'persona': true}
        };
      },
    );
    // 精简包：只有引擎认的三部分，聊天/本机部分不发
    final data = payload!['data'] as Map;
    expect(data.keys.toSet(), {'memories', 'moments', 'persona'});
    // 聊天真落盘留档
    final archives = Directory('${XiPaths.dir}/chat-archive')
        .listSync()
        .whereType<File>()
        .toList();
    expect(archives.where((f) => f.path.endsWith('.json')), hasLength(1));
    expect(msg, contains('聊天 2 条已存成本机留档'));
    expect(msg, contains('不能变回可继续聊的聊天'));
    expect(cloudBackupSummary(backup), contains('聊天 2 条'));
  });

  test('版本三处一致：pubspec / app_version / about kAppBuild', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)', multiLine: true)
        .firstMatch(pubspec);
    expect(m, isNotNull);
    expect(kAppVersion, m!.group(1));
    expect(kAppBuild, int.parse(m.group(2)!));
    expect(kAppVersionFull, '${m.group(1)}+${m.group(2)}');
  });

  test('MainActivity 有 openFile：FileProvider + ACTION_VIEW + 读权限 + 无应用文案', () {
    final kt =
        File('android/app/src/main/kotlin/cn/xiaoxi/chat/MainActivity.kt')
            .readAsStringSync();
    final i = kt.indexOf('"openFile"');
    expect(i, greaterThan(0));
    final body = kt.substring(i, i + 2600);
    expect(body, contains('FileProvider.getUriForFile'));
    expect(body, contains('ACTION_VIEW'));
    expect(body, contains('FLAG_GRANT_READ_URI_PERMISSION'));
    expect(body, contains('ActivityNotFoundException'));
    expect(body, contains('没找到能打开它的应用'));
  });
}
