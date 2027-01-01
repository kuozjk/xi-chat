import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/backup/character_pack.dart';
import 'package:xi_chat/backup/xi_backup.dart';
import 'package:xi_chat/pages/about_page.dart';
import 'package:xi_chat/xi_paths.dart';

/// 发布阻断 C：更新双通道/热修复、备份聊天留档、导入上限对齐。
void main() {
  setUpAll(() {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_release_c').path;
  });

  group('更新判断', () {
    test('构建号参与比较：同版本涨构建号算新版', () {
      expect(isNewerVersion('0.5.0+209', '0.5.0+208'), isTrue);
      expect(isNewerVersion('0.5.0+208', '0.5.0+208'), isFalse);
      expect(isNewerVersion('v0.5.1', '0.5.0+208'), isTrue);
      // 默认当前版本带构建号，不再把同构建误判成新版
      expect(isNewerVersion(kAppVersionFull), isFalse);
    });

    test('ci-latest 兜底：只有测试包也给直链并标注测试包', () {
      final info = parseRelease({
        'tag_name': 'ci-latest',
        'name': 'XiCore 0.5.0+207 (abc1234)',
        'prerelease': true,
        'published_at': '2026-12-28T23:12:07Z',
        'assets': [
          {
            'name': 'app-debug.apk',
            'browser_download_url':
                'https://github.com/kuozjk/xi-chat/releases/download/ci-latest/app-debug.apk',
            'updated_at': '2027-01-01T04:24:04Z',
          }
        ],
      }, fromTestChannel: true);
      expect(info.version, '0.5.0+207');
      expect(info.url, contains('app-debug.apk'));
      expect(info.isTestPackage, isTrue);
      expect(info.packageLabel, '测试包');
      // 发布时间用资产更新时间，不用过期的发布时间
      expect(info.publishedAt, DateTime.parse('2027-01-01T04:24:04Z'));
    });

    test('正式发布优先选正式包', () {
      final info = parseRelease({
        'tag_name': 'v0.6.0',
        'name': 'XiCore 0.6.0',
        'prerelease': false,
        'published_at': '2027-02-01T00:00:00Z',
        'assets': [
          {
            'name': 'app-debug.apk',
            'browser_download_url': 'https://example.com/d.apk',
            'updated_at': '2027-02-01T00:00:00Z',
          },
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/r.apk',
            'updated_at': '2027-02-01T00:00:00Z',
          },
        ],
      }, fromTestChannel: false);
      expect(info.assetName, 'app-release.apk');
      expect(info.isTestPackage, isFalse);
      expect(
          judgeUpdate(info, current: '0.5.0+208'), UpdateVerdict.newerVersion);
    });

    test('同版本热修复：发布时间更新提醒一次，提醒过不再 nag', () {
      final info = parseRelease({
        'tag_name': 'v0.5.0',
        'name': 'XiCore 0.5.0+208',
        'prerelease': false,
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/r.apk',
            'updated_at': '2027-01-02T00:00:00Z',
          }
        ],
      }, fromTestChannel: false);
      expect(judgeUpdate(info, current: '0.5.0+208'),
          UpdateVerdict.possibleHotfix);
      expect(
          judgeUpdate(info,
              current: '0.5.0+208',
              seenPublishedAt: DateTime.parse('2027-01-02T00:00:00Z')),
          UpdateVerdict.upToDate);
      expect(
          judgeUpdate(info,
              current: '0.5.0+208',
              seenPublishedAt: DateTime.parse('2027-01-01T00:00:00Z')),
          UpdateVerdict.possibleHotfix);
    });

    test('正式发布旧版本不提醒降级；无包明说', () {
      final old = parseRelease({
        'tag_name': 'v0.4.0',
        'prerelease': false,
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/r.apk',
            'updated_at': '2027-01-02T00:00:00Z',
          }
        ],
      }, fromTestChannel: false);
      expect(judgeUpdate(old, current: '0.5.0+208'), UpdateVerdict.upToDate);
      final noPkg = parseRelease({
        'tag_name': 'v0.6.0',
        'prerelease': false,
        'assets': [],
      }, fromTestChannel: false);
      expect(judgeUpdate(noPkg, current: '0.5.0+208'), UpdateVerdict.noPackage);
    });
  });

  group('备份聊天留档与导入上限', () {
    test('聊天真存本机留档，重复恢复不重复存', () async {
      final backup = {
        'exportedAt': '2027-01-01T00:00:00Z',
        'data': {
          'chat': [
            {'role': 'user', 'text': '你好'},
            {'role': 'assistant', 'text': '在呢'},
            {'role': 'user', 'text': '  '},
          ],
        },
      };
      expect(XiBackup.chatCount(backup), 2);
      final r1 = await XiBackup.archiveChat(backup);
      expect(r1.count, 2);
      expect(r1.saved, isTrue);
      expect(r1.alreadyThere, isFalse);
      final dir = Directory('${XiPaths.dir}/chat-archive');
      final files = dir.listSync().whereType<File>().toList();
      expect(files.where((f) => f.path.endsWith('.json')).length, 1);
      expect(files.where((f) => f.path.endsWith('.txt')).length, 1);
      final txt =
          files.firstWhere((f) => f.path.endsWith('.txt')).readAsStringSync();
      expect(txt, contains('你好'));
      expect(txt, contains('引擎不支持把消息导回会话'));
      final r2 = await XiBackup.archiveChat(backup);
      expect(r2.alreadyThere, isTrue);
    });

    test('给引擎的恢复包只带记忆/动态/人设', () {
      final payload = XiBackup.engineRestorePayload({
        'data': {
          'chat': [
            {'role': 'user', 'text': 'x'}
          ],
          'local': {'characters': {}},
          'memories': [
            {'text': 'm'}
          ],
          'moments': [],
          'persona': {'name': '甲', 'text': '人设'},
        },
      });
      final data = payload['data'] as Map;
      expect(data.keys, containsAll(['memories', 'moments', 'persona']));
      expect(data.containsKey('chat'), isFalse);
      expect(data.containsKey('local'), isFalse);
    });

    test('超过旧 12MB 的完整备份能导入预览；超 28MB 明说上限', () {
      final bigText = '记' * (5 * 1024 * 1024);
      final backup = jsonEncode({
        'version': 2,
        'data': {
          'chat': [
            {'role': 'user', 'text': bigText}
          ],
          'memories': [
            {'text': 'm'}
          ],
          'local': {
            'characters': {
              'activeId': 'c1',
              'list': [
                {'id': 'c1', 'name': '甲', 'personaText': '人设'}
              ]
            },
            'localMemories': [],
          },
        },
      });
      final bytes = utf8.encode(backup);
      expect(bytes.length, greaterThan(12 * 1024 * 1024));
      final p = ImportParser.parse('backup.json', bytes);
      expect(p.canImport, isTrue);
      expect(p.isFullBackup, isTrue);

      final tooBig = List<int>.filled(CharacterPack.maxFileBytes + 1, 0x61);
      final p2 = ImportParser.parse('backup.json', tooBig);
      expect(p2.canImport, isFalse);
      expect(p2.unsupported, contains('28 MB'));
    });
  });
}
