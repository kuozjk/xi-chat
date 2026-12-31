import 'dart:convert';
import '../xi_paths.dart';

/// 本机插件/技能缓存：离线/引擎未就绪时插件页先显示上次的列表，不转圈不清空。
class PluginsCache {
  static Future<
      ({
        List<Map<String, dynamic>> plugins,
        List<Map<String, dynamic>> skills
      })> load() async {
    try {
      final f = XiPaths.file('plugins_cache.json');
      if (!await f.exists()) {
        return (
          plugins: const <Map<String, dynamic>>[],
          skills: const <Map<String, dynamic>>[]
        );
      }
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) {
        return (
          plugins: const <Map<String, dynamic>>[],
          skills: const <Map<String, dynamic>>[]
        );
      }
      List<Map<String, dynamic>> parse(dynamic v) => (v as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      return (plugins: parse(j['plugins']), skills: parse(j['skills']));
    } catch (_) {
      return (
        plugins: const <Map<String, dynamic>>[],
        skills: const <Map<String, dynamic>>[]
      );
    }
  }

  static Future<void> save({
    required List<Map<String, dynamic>> plugins,
    required List<Map<String, dynamic>> skills,
  }) async {
    try {
      final f = XiPaths.file('plugins_cache.json');
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('plugins_cache.json.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'plugins': plugins
              .take(300)
              .map((e) => {
                    'name': e['name'],
                    'enabled': e['enabled'] == true,
                    'installed': e['installed'] == true,
                    'removable': e['removable'] == true,
                    'official': e['official'] == true,
                    'version': e['version'],
                    'description': e['description'],
                    'author': e['author'],
                    'title': e['title'],
                    'category': e['category'],
                    'tags': e['tags'],
                    'rating': e['rating'],
                    'downloads': e['downloads'],
                    'license': e['license'],
                    'protectedCore': e['protectedCore'] == true,
                  })
              .toList(),
          'skills': skills
              .take(200)
              .map((e) => {
                    'name': e['name'],
                    'description': e['description'],
                    'whenToUse': e['whenToUse'],
                  })
              .toList(),
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
