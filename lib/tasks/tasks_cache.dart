import 'dart:convert';
import '../xi_paths.dart';

/// 本机定时任务缓存：离线/引擎未就绪时任务页先显示上次的列表，不转圈不清空。
class TasksCache {
  static Future<List<Map<String, dynamic>>> load() async {
    try {
      final f = XiPaths.file('tasks_cache.json');
      if (!await f.exists()) return const [];
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return const [];
      return (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 写完回读验落盘，没存上回 false。
  static Future<bool> save(List<Map<String, dynamic>> items) async {
    try {
      return await XiPaths.writeVerified(
        'tasks_cache.json',
        jsonEncode({
          'items': items
              .take(300)
              .map((e) => {
                    'id': e['id'],
                    'title': e['title'],
                    'prompt': e['prompt'],
                    'time': e['time'],
                    'kind': e['kind'],
                    'status': e['status'],
                    'active': e['active'],
                    'scheduledAt': e['scheduledAt'],
                  })
                .toList(),
        }),
      );
    } catch (_) {
      return false;
    }
  }
}
