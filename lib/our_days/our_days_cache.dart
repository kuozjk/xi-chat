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
      final hiddenTexts = await hiddenTextsOf(characterId);
      return (byCharacter[characterId] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) =>
              !hidden.contains((e['id'] ?? '').toString()) &&
              !hiddenTexts.contains(normalizeText(e['text'])))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static String _syncCacheKey = '';
  static Object? _syncCacheJson;

  /// 同步版 [load]（角色页列表里直接数条数用，不等异步）。
  /// 按文件修改时间+大小缓存解析结果，列表重绘不反复读盘解析。
  static List<Map<String, dynamic>> loadSync(String characterId) {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return const [];
      final stat = f.statSync();
      final key = '${f.path}|${stat.modified.microsecondsSinceEpoch}|${stat.size}';
      final Object? j;
      if (key == _syncCacheKey) {
        j = _syncCacheJson;
      } else {
        j = jsonDecode(f.readAsStringSync());
        _syncCacheKey = key;
        _syncCacheJson = j;
      }
      if (j is! Map || j['byCharacter'] is! Map) return const [];
      Set<String> strs(Object? v) => (v as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toSet();
      final hidden = j['hiddenByCharacter'] is Map
          ? strs((j['hiddenByCharacter'] as Map)[characterId])
          : const <String>{};
      final hiddenTexts = j['hiddenTextsByCharacter'] is Map
          ? strs((j['hiddenTextsByCharacter'] as Map)[characterId])
              .map(normalizeText)
              .toSet()
          : const <String>{};
      return ((j['byCharacter'] as Map)[characterId] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) =>
              !hidden.contains((e['id'] ?? '').toString()) &&
              !hiddenTexts.contains(normalizeText(e['text'])))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> save(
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
      final hidden = await hiddenIds(characterId);
      final hiddenTexts = await hiddenTextsOf(characterId);
      byCharacter[characterId] = items
          .where((e) =>
              !hidden.contains((e['id'] ?? '').toString()) &&
              !hiddenTexts.contains(normalizeText(e['text'])))
          .take(1000) // 与引擎记忆列表上限一致，离线条数不缩水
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
      // 验落盘：读回来条数对得上才算存好。
      final back = await load(characterId);
      return back.length == (byCharacter[characterId] as List).length;
    } catch (_) {
      return false;
    }
  }

  static String normalizeText(Object? t) =>
      (t ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');

  /// 离线改/删本机记忆时，引擎里同文的那条还没删掉：按文字记待办，
  /// 连上后由记忆页/我们的日子补删，期间任何一页都不显示它，不复活。
  static Future<Set<String>> hiddenTextsOf(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return const {};
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map || j['hiddenTextsByCharacter'] is! Map) return const {};
      return ((j['hiddenTextsByCharacter'] as Map)[characterId] as List? ??
              const [])
          .map((e) => normalizeText(e))
          .where((e) => e.isNotEmpty)
          .toSet();
    } catch (_) {
      return const {};
    }
  }

  static Future<bool> setHiddenText(
      String characterId, String text, bool hidden) async {
    final norm = normalizeText(text);
    if (norm.isEmpty) return false;
    try {
      final f = XiPaths.file('our_days_cache.json');
      var root = <String, dynamic>{};
      if (f.existsSync()) {
        try {
          final old = jsonDecode(f.readAsStringSync());
          if (old is Map) root = Map<String, dynamic>.from(old);
        } catch (_) {}
      }
      final by = root['hiddenTextsByCharacter'] is Map
          ? Map<String, dynamic>.from(root['hiddenTextsByCharacter'] as Map)
          : <String, dynamic>{};
      final texts = ((by[characterId] as List?) ?? const [])
          .map((e) => normalizeText(e))
          .where((e) => e.isNotEmpty)
          .toSet();
      if (hidden) {
        texts.add(norm);
      } else {
        texts.remove(norm);
      }
      by[characterId] = texts.toList();
      root['hiddenTextsByCharacter'] = by;
      // 缓存里同文的也立刻拿掉，重进不复活。
      if (hidden && root['byCharacter'] is Map) {
        final byChar =
            Map<String, dynamic>.from(root['byCharacter'] as Map);
        final list = byChar[characterId];
        if (list is List) {
          byChar[characterId] = list
              .where((e) =>
                  !(e is Map && normalizeText(e['text']) == norm))
              .toList();
          root['byCharacter'] = byChar;
        }
      }
      f.parent.createSync(recursive: true);
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      tmp.writeAsStringSync(jsonEncode(root), flush: true);
      tmp.renameSync(f.path);
      final back = await hiddenTextsOf(characterId);
      return hidden ? back.contains(norm) : !back.contains(norm);
    } catch (_) {
      return false;
    }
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
  static Future<bool> setHidden(
      String characterId, String id, bool hidden) async {
    if (id.isEmpty) return false;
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
      final back = await hiddenIds(characterId);
      return hidden ? back.contains(id) : !back.contains(id);
    } catch (_) {
      return false;
    }
  }

  /// 删除角色时清掉它的「我们的日子」缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    try {
      final f = XiPaths.file('our_days_cache.json');
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return;
      final byCharacter = j['byCharacter'] is Map
          ? Map<String, dynamic>.from(j['byCharacter'] as Map)
          : <String, dynamic>{};
      final hadCache = byCharacter.remove(characterId) != null;
      var hadHidden = false;
      if (j['hiddenByCharacter'] is Map) {
        final hidden = Map<String, dynamic>.from(j['hiddenByCharacter'] as Map);
        hadHidden = hidden.remove(characterId) != null;
        j['hiddenByCharacter'] = hidden;
      }
      var hadHiddenTexts = false;
      if (j['hiddenTextsByCharacter'] is Map) {
        final hiddenTexts =
            Map<String, dynamic>.from(j['hiddenTextsByCharacter'] as Map);
        hadHiddenTexts = hiddenTexts.remove(characterId) != null;
        j['hiddenTextsByCharacter'] = hiddenTexts;
      }
      if (!hadCache && !hadHidden && !hadHiddenTexts) return;
      final tmp = XiPaths.file('our_days_cache.json.tmp');
      j['byCharacter'] = byCharacter;
      tmp.writeAsStringSync(jsonEncode(j), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
  }
}
