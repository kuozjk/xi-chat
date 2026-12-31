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

  static Future<void> save(List<Map<String, dynamic>> items) async {
    try {
      final f = XiPaths.file('tasks_cache.json');
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('tasks_cache.json.tmp');
      await tmp.writeAsString(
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
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
