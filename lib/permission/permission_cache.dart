import 'dart:convert';
import '../xi_paths.dart';

/// 本机权限缓存：离线/引擎未就绪时权限页先显示上次的档位和审批记录，不转圈不清空。
class PermissionCache {
  static Future<({String current, String defaultPreset, List<Map<String, dynamic>> log})>
      load() async {
    try {
      final f = XiPaths.file('permission_cache.json');
      if (!await f.exists()) {
        return (current: '', defaultPreset: '', log: const <Map<String, dynamic>>[]);
      }
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) {
        return (current: '', defaultPreset: '', log: const <Map<String, dynamic>>[]);
      }
      final log = (j['log'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      return (
        current: (j['current'] ?? '').toString(),
        defaultPreset: (j['defaultPreset'] ?? '').toString(),
        log: log,
      );
    } catch (_) {
      return (current: '', defaultPreset: '', log: const <Map<String, dynamic>>[]);
    }
  }

  static Future<void> save({
    required String current,
    required String defaultPreset,
    required List<Map<String, dynamic>> log,
  }) async {
    try {
      final f = XiPaths.file('permission_cache.json');
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('permission_cache.json.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'current': current,
          'defaultPreset': defaultPreset,
          'log': log.take(30).map((e) => {
                'toolName': e['toolName'],
                'decision': e['decision'],
                'at': e['at'],
                'auto': e['auto'] == true,
                'reason': e['reason'] ?? '',
                'displayReason': e['displayReason'] ?? '',
              }).toList(),
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }
}
