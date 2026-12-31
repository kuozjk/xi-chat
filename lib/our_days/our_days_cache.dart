import 'dart:convert';
import '../xi_paths.dart';

/// 本机「我们的日子」缓存：按角色存上次从引擎拉到的回忆，
/// 离线/引擎未就绪时先显示，不转圈不清空，也不串到别的角色。
class OurDaysCache {
  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return const [];
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return const [];
      final byCharacter = j['byCharacter'];
      if (byCharacter is! Map) return const [];
      final hidden = await hiddenIds(characterId);
      return (byCharacter[characterId] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => !hidden.contains((e['id'] ?? '').toString()))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(
      String characterId, List<Map<String, dynamic>> items) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      var byCharacter = <String, dynamic>{};
      var root = <String, dynamic>{};
      if (f.existsSync()) {
        try {
          final old = jsonDecode(f.readAsStringSync());
          if (old is Map) {
            root = Map<String, dynamic>.from(old);
            if (old['byCharacter'] is Map) {
              byCharacter =
                  Map<String, dynamic>.from(old['byCharacter'] as Map);
            }
          }
        } catch (_) {}
      }
      byCharacter[characterId] = items
          .take(500)
          .map((e) => {
                'id': e['id'],
                'text': e['text'],
                'at': e['at'],
                'category': e['category'],
                'tags': e['tags'],
                'importance': e['importance'],
                'characterId': characterId,
              })
          .toList();
      f.parent.createSync(recursive: true);
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      root['byCharacter'] = byCharacter;
      tmp.writeAsStringSync(jsonEncode(root), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  static Future<Set<String>> hiddenIds(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return const {};
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map || j['hiddenByCharacter'] is! Map) return const {};
      return ((j['hiddenByCharacter'] as Map)[characterId] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  /// 离线删引擎记忆：先在本机藏起来，连上后由记忆页补删引擎，
  /// 不会一刷新又复活。hidden=false 表示引擎已确认删掉，清掉待办。
  static Future<void> setHidden(
      String characterId, String id, bool hidden) async {
    if (id.isEmpty) return;
    try {
      final f = XiPaths.file('our_days_cache.json');
      var root = <String, dynamic>{};
      if (f.existsSync()) {
        try {
          final old = jsonDecode(f.readAsStringSync());
          if (old is Map) root = Map<String, dynamic>.from(old);
        } catch (_) {}
      }
      final by = root['hiddenByCharacter'] is Map
          ? Map<String, dynamic>.from(root['hiddenByCharacter'] as Map)
          : <String, dynamic>{};
      final ids = ((by[characterId] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet();
      if (hidden) {
        ids.add(id);
      } else {
        ids.remove(id);
      }
      by[characterId] = ids.toList();
      root['hiddenByCharacter'] = by;
      f.parent.createSync(recursive: true);
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      tmp.writeAsStringSync(jsonEncode(root), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  /// 删除角色时清掉它的「我们的日子」缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map || j['byCharacter'] is! Map) return;
      final byCharacter = Map<String, dynamic>.from(j['byCharacter'] as Map);
      final hadCache = byCharacter.remove(characterId) != null;
      var hadHidden = false;
      if (j['hiddenByCharacter'] is Map) {
        final hidden = Map<String, dynamic>.from(j['hiddenByCharacter'] as Map);
        hadHidden = hidden.remove(characterId) != null;
        j['hiddenByCharacter'] = hidden;
      }
      if (!hadCache && !hadHidden) return;
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      j['byCharacter'] = byCharacter;
      tmp.writeAsStringSync(jsonEncode(j), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }
}
