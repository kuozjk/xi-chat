import 'dart:convert';

import '../character/character.dart';
import '../xi_paths.dart';
import '../memory/local_memory.dart';
import '../theme/app_prefs.dart';

/// 完整备份的本机部分：多角色档案、本机记忆（按角色）、本机设置。
///
/// 边界（如实，不夸大）：
/// - 不含任何钥匙/密码/账号凭据：写文件前 [stripSecrets] 再扫一遍。
/// - 头像图片文件、聊天附件文件不进备份（只记路径/名字）。
/// - 聊天记录：引擎没有「把消息导回会话」的接口（/api/import 501），
///   恢复时真存成本机留档文件并报条数，但不能变回可继续聊的会话，
///   界面必须明说，不许假报「聊天已恢复」。
/// - 恢复是合并：不删现有内容；权限类开关不跟着备份打开。
class XiBackup {
  /// 备份文件说明，写进文件也给界面文案对齐用。
  static const note = '含全部角色、本机记忆、设置、引擎记忆、动态和当前人设；'
      '当前会话聊天记录恢复时存成本机留档（引擎不支持导回会话，'
      '不能变回可继续聊的聊天）。'
      '不含钥匙、密码本、账号凭据、头像和附件文件。'
      '恢复是合并，不删现有内容；手机操控等权限开关不会跟着备份打开。';

  static Map<String, dynamic> localPart() => {
        'characters': {
          'activeId': CharacterStore.I.activeId,
          'mainId': CharacterStore.I.mainId,
          'list': CharacterStore.I.characters.map((c) => c.toJson()).toList(),
        },
        'localMemories': LocalMemoryStore.items.map((e) => e.toJson()).toList(),
        'settings': AppPrefs.I.exportSettings(),
      };

  /// 把本机部分并进引擎备份（或引擎离线时单独成文件）。
  static Map<String, dynamic> compose(Map<String, dynamic>? engineBackup) {
    final base = engineBackup == null
        ? <String, dynamic>{
            'ok': true,
            'app': 'xi-chat',
            'exportedAt': DateTime.now().toUtc().toIso8601String(),
            'data': <String, dynamic>{},
          }
        : Map<String, dynamic>.from(engineBackup);
    final data = base['data'] is Map
        ? Map<String, dynamic>.from(base['data'] as Map)
        : <String, dynamic>{};
    data['local'] = localPart();
    base['data'] = data;
    base['version'] = 2;
    base['note'] = note;
    base['engineIncluded'] = engineBackup != null;
    return stripSecrets(base) as Map<String, dynamic>;
  }

  /// 递归去掉钥匙类字段，防引擎数据里混进凭据被写进备份文件。
  static dynamic stripSecrets(dynamic v) {
    if (v is Map) {
      final out = <String, dynamic>{};
      for (final e in v.entries) {
        final k = e.key.toString();
        if (RegExp(
                r'(api[-_]?key|secret|password|passwd|token|cookie|credential)',
                caseSensitive: false)
            .hasMatch(k)) {
          continue;
        }
        out[k] = stripSecrets(e.value);
      }
      return out;
    }
    if (v is List) return v.map(stripSecrets).toList();
    return v;
  }

  /// 恢复本机部分，返回各计数；没有本机部分（旧版备份）返回 null。
  static Future<
      ({
        int charactersAdded,
        int charactersUpdated,
        int memories,
        bool settings,
        String activeName,
        List<String> characterNames
      })?> restoreLocal(Map<String, dynamic> backup) async {
    final data = backup['data'];
    if (data is! Map) return null;
    final local = data['local'];
    if (local is! Map) return null;
    var added = 0, updated = 0, memories = 0;
    var characterNames = <String>[];
    var settings = false;
    final chars = local['characters'];
    if (chars is Map && chars['list'] is List) {
      final incoming = (chars['list'] as List)
          .whereType<Map>()
          .map((e) => CharacterProfile.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final r = await CharacterStore.I.mergeBackup(
          incoming, (chars['activeId'] ?? '').toString(),
          backupMainId: (chars['mainId'] ?? '').toString());
      added = r.$1;
      updated = r.$2;
      characterNames = incoming.map((c) => c.name).toList();
    }
    final mems = local['localMemories'];
    if (mems is List) {
      memories = await LocalMemoryStore.mergeBackup(mems
          .whereType<Map>()
          .map((e) => LocalMemoryItem.fromJson(Map<String, dynamic>.from(e)))
          .toList());
    }
    final st = local['settings'];
    if (st is Map) {
      await AppPrefs.I.importSettings(Map<String, dynamic>.from(st));
      settings = true;
    }
    return (
      charactersAdded: added,
      charactersUpdated: updated,
      memories: memories,
      settings: settings,
      activeName: CharacterStore.I.profile.name,
      characterNames: characterNames
    );
  }

  /// 备份里的聊天消息（当前会话留档部分），没有返回空表。
  static List<Map<String, dynamic>> chatMessages(Map<String, dynamic> backup) {
    final data = backup['data'];
    if (data is! Map) return const [];
    final chat = data['chat'];
    if (chat is! List) return const [];
    return chat
        .whereType<Map>()
        .map((e) =>
            stripSecrets(Map<String, dynamic>.from(e)) as Map<String, dynamic>)
        .where((e) => (e['text'] ?? '').toString().trim().isNotEmpty)
        .toList();
  }

  static int chatCount(Map<String, dynamic> backup) =>
      chatMessages(backup).length;

  /// 把备份里的聊天真存成本机留档（JSON + 可读文本各一份，验落盘）。
  /// 同一份聊天重复恢复不重复存。返回条数与是否已在本机。
  /// 这是降级恢复：引擎没有导回会话的接口，留档不能继续聊，
  /// 调用方文案必须明说。
  static Future<({int count, bool saved, bool alreadyThere})> archiveChat(
      Map<String, dynamic> backup) async {
    final msgs = chatMessages(backup);
    if (msgs.isEmpty) return (count: 0, saved: false, alreadyThere: false);
    final body = jsonEncode({
      'archivedAt': DateTime.now().toUtc().toIso8601String(),
      'exportedAt': backup['exportedAt'],
      'note': '聊天留档：引擎不支持把消息导回会话，这里只是本机保存的记录。',
      'chat': msgs,
    });
    // 内容指纹做文件名：同一份备份重复恢复只留一份。
    var hash = 0x811c9dc5;
    for (final b in utf8.encode(jsonEncode(msgs))) {
      hash = ((hash ^ b) * 0x01000193) & 0xffffffff;
    }
    final name = 'chat-archive/chat-${hash.toRadixString(16)}.json';
    final f = XiPaths.file(name);
    if (await f.exists()) {
      return (count: msgs.length, saved: true, alreadyThere: true);
    }
    final ok = await XiPaths.writeVerified(name, body);
    if (ok) {
      final text = StringBuffer('聊天留档（共 ${msgs.length} 条）\n'
          '引擎不支持把消息导回会话，这份只是本机保存的记录。\n\n');
      for (final m in msgs) {
        final who = (m['role'] ?? '').toString() == 'user' ? '我' : '角色';
        text.writeln('$who：${(m['text'] ?? '').toString()}');
      }
      await XiPaths.writeVerified(
          name.replaceAll('.json', '.txt'), text.toString());
    }
    return (count: msgs.length, saved: ok, alreadyThere: false);
  }

  /// 发给引擎恢复的精简包：引擎只认记忆/动态/人设，
  /// 聊天留档和本机部分不发（也避免大备份撞引擎 16MB 上限）。
  static Map<String, dynamic> engineRestorePayload(
      Map<String, dynamic> backup) {
    final data = backup['data'] is Map
        ? Map<String, dynamic>.from(backup['data'] as Map)
        : <String, dynamic>{};
    return {
      'data': {
        if (data['memories'] is List) 'memories': data['memories'],
        if (data['moments'] is List) 'moments': data['moments'],
        if (data['persona'] is Map) 'persona': data['persona'],
      },
    };
  }

  /// 文件里有没有引擎部分（旧版备份也算有）。
  static bool hasEnginePart(Map<String, dynamic> backup) {
    final data = backup['data'];
    if (data is! Map) return false;
    return data['memories'] is List ||
        data['moments'] is List ||
        data['persona'] is Map;
  }
}
