import 'dart:convert';
import '../xi_paths.dart';

/// 本机会话缓存：离线/引擎未就绪时消息页先显示本机角色的会话，不转圈不清空。
class SessionCache {
  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    try {
      final f = XiPaths.file('sessions_cache.json');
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
      final f = XiPaths.file('sessions_cache.json');
      Map<String, dynamic> all = {};
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) all = Map<String, dynamic>.from(j);
      }
      all[characterId] = items
          .map((e) => {
                'sessionId': e['sessionId'],
                'title': e['title'],
                'preview': e['preview'] ?? e['lastText'],
                'updatedAt': e['updatedAt'],
              })
          .toList();
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('sessions_cache.json.tmp');
      await tmp.writeAsString(jsonEncode(all), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// 删除角色时清掉它的会话列表缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('sessions_cache.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !j.containsKey(characterId)) return;
      final all = Map<String, dynamic>.from(j)..remove(characterId);
      final tmp = XiPaths.file('sessions_cache.json.tmp');
      await tmp.writeAsString(jsonEncode(all), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
