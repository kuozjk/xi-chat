import 'dart:convert';
import '../xi_paths.dart';

/// 本机动态缓存：按角色隔离，离线/引擎未就绪时动态页先显示本机动态，不转圈不清空。
class MomentsCache {
  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    try {
      final f = XiPaths.file('moments_cache.json');
      if (!await f.exists()) return const [];
      final j = jsonDecode(await f.readAsString());
      final list = j is Map ? j[characterId] : null;
      if (list is! List) return const [];
      return list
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
      final f = XiPaths.file('moments_cache.json');
      Map<String, dynamic> all = {};
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) all = Map<String, dynamic>.from(j);
      }
      all[characterId] = items
          .map((e) => {
                'id': e['id'],
                'by': e['by'],
                'text': e['text'],
                'time': e['time'],
                'liked': e['liked'],
                'comments': e['comments'],
                'characterId': e['characterId'],
              })
          .toList();
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('moments_cache.json.tmp');
      await tmp.writeAsString(jsonEncode(all), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// 删除角色时清掉它的动态缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('moments_cache.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !j.containsKey(characterId)) return;
      final all = Map<String, dynamic>.from(j)..remove(characterId);
      final tmp = XiPaths.file('moments_cache.json.tmp');
      await tmp.writeAsString(jsonEncode(all), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
