import '../character/character.dart';
import '../memory/local_memory.dart';
import '../theme/app_prefs.dart';

/// 完整备份的本机部分：多角色档案、本机记忆（按角色）、本机设置。
///
/// 边界（如实，不夸大）：
/// - 不含任何钥匙/密码/账号凭据：写文件前 [stripSecrets] 再扫一遍。
/// - 头像图片文件、聊天附件文件不进备份（只记路径/名字）。
/// - 恢复是合并：不删现有内容；权限类开关不跟着备份打开。
class XiBackup {
  /// 备份文件说明，写进文件也给界面文案对齐用。
  static const note = '含全部角色、本机记忆、设置、引擎记忆、动态和当前人设；'
      '当前会话聊天记录只做留档、不自动导入。'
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

  /// 文件里有没有引擎部分（旧版备份也算有）。
  static bool hasEnginePart(Map<String, dynamic> backup) {
    final data = backup['data'];
    if (data is! Map) return false;
    return data['memories'] is List ||
        data['moments'] is List ||
        data['persona'] is Map;
  }
}
