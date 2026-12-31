import 'dart:convert';
import '../xi_paths.dart';

/// 本机「我们的日子」缓存：按角色存上次从引擎拉到的回忆，
/// 离线/引擎未就绪时先显示，不转圈不清空，也不串到别的角色。
class OurDaysCache {
  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!await f.exists()) return const [];
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return const [];
      final byCharacter = j['byCharacter'];
      if (byCharacter is! Map) return const [];
      return (byCharacter[characterId] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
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
      if (await f.exists()) {
        try {
          final old = jsonDecode(await f.readAsString());
          if (old is Map && old['byCharacter'] is Map) {
            byCharacter = Map<String, dynamic>.from(old['byCharacter'] as Map);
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
                'characterId': characterId,
              })
          .toList();
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      await tmp.writeAsString(jsonEncode({'byCharacter': byCharacter}),
          flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// 删除角色时清掉它的「我们的日子」缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['byCharacter'] is! Map) return;
      final byCharacter = Map<String, dynamic>.from(j['byCharacter'] as Map);
      if (byCharacter.remove(characterId) == null) return;
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      await tmp.writeAsString(jsonEncode({'byCharacter': byCharacter}),
          flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
