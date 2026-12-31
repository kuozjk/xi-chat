import 'dart:convert';
import '../xi_paths.dart';

/// 本机文件列表缓存：按目录存上次看到的列表，离线/引擎未就绪时文件页先显示，不转圈不清空。
class FilesCache {
  static Future<Map<String, List<Map<String, dynamic>>>> load() async {
    try {
      final f = XiPaths.file('files_cache.json');
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return {};
      final out = <String, List<Map<String, dynamic>>>{};
      j.forEach((k, v) {
        if (v is List) {
          out[k.toString()] = v
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  static Future<void> save(
      Map<String, List<Map<String, dynamic>>> listings) async {
    try {
      final f = XiPaths.file('files_cache.json');
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('files_cache.json.tmp');
      // 只留最近的若干目录，避免缓存无限长
      final entries = listings.entries.toList();
      final kept = entries.length > 20
          ? entries.sublist(entries.length - 20)
          : entries;
      await tmp.writeAsString(
        jsonEncode({
          for (final e in kept)
            e.key: e.value
                .take(200)
                .map((it) => {
                      'name': it['name'],
                      'path': it['path'],
                      'type': it['type'],
                      'size': it['size'],
                      'mtime': it['mtime'],
                    })
                .toList(),
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
