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

  /// 写完回读验落盘；没存上回 false（离线列表可能不是最新，界面别假报）。
  static Future<bool> save(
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
      return await XiPaths.writeVerified(
          'sessions_cache.json', jsonEncode(all));
    } catch (_) {
      return false;
    }
  }

  /// 删除角色时清掉它的会话列表缓存，不留孤儿。验落盘回真假。
  static Future<bool> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('sessions_cache.json');
      if (!await f.exists()) return true;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || !j.containsKey(characterId)) return true;
      final all = Map<String, dynamic>.from(j)..remove(characterId);
      return await XiPaths.writeVerified(
          'sessions_cache.json', jsonEncode(all));
    } catch (_) {
      return false;
    }
  }
}
