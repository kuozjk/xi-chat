import 'dart:convert';
import '../xi_paths.dart';

/// 本机动态缓存：按角色隔离，离线/引擎未就绪时动态页先显示本机动态，不转圈不清空。
/// 附件元数据一并存，离线重进不只剩文字；离线删掉的动态记成待办
/// （hiddenByCharacter），离线改动态/删评论记成待办操作
/// （pendingOpsByCharacter），连上引擎后补同步，刷新不会复活旧内容。
class MomentsCache {
  static Map<String, dynamic> _readRoot() {
    try {
      final f = XiPaths.file('moments_cache.json');
      if (!f.existsSync()) return {};
      final j = jsonDecode(f.readAsStringSync());
      return j is Map ? Map<String, dynamic>.from(j) : {};
    } catch (_) {
      return {};
    }
  }

  static Future<bool> _writeRoot(Map<String, dynamic> root) async {
    try {
      final f = XiPaths.file('moments_cache.json');
      await f.parent.create(recursive: true);
      final tmp = XiPaths.file('moments_cache.json.tmp');
      await tmp.writeAsString(jsonEncode(root), flush: true);
      await tmp.rename(f.path);
      // 验落盘：读回来能解析才算存好，不假报。
      final back = jsonDecode(await f.readAsString());
      return back is Map;
    } catch (_) {
      return false;
    }
  }

  static Set<String> _hiddenOf(Map<String, dynamic> root, String characterId) {
    final by = root['__hiddenByCharacter'];
    if (by is! Map) return {};
    return ((by[characterId] as List?) ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  /// 离线删掉、还没同步到引擎的动态 id（按角色隔离）。
  static Future<Set<String>> pendingDeletes(String characterId) async =>
      _hiddenOf(_readRoot(), characterId);

  /// hidden=true 记待删（本机先藏）；false 表示引擎已确认删掉，清待办。
  static Future<bool> setPendingDelete(
      String characterId, String id, bool hidden) async {
    if (id.isEmpty) return false;
    final root = _readRoot();
    final by = root['__hiddenByCharacter'] is Map
        ? Map<String, dynamic>.from(root['__hiddenByCharacter'] as Map)
        : <String, dynamic>{};
    final ids = _hiddenOf(root, characterId);
    if (hidden) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    by[characterId] = ids.toList();
    root['__hiddenByCharacter'] = by;
    // 本机缓存里也立刻拿掉，重进不复活。
    final list = root[characterId];
    if (hidden && list is List) {
      root[characterId] = list
          .where((e) => !(e is Map && (e['id'] ?? '').toString() == id))
          .toList();
    }
    final ok = await _writeRoot(root);
    if (!ok) return false;
    final back = await pendingDeletes(characterId);
    return hidden ? back.contains(id) : !back.contains(id);
  }

  // ---------- 离线待办：改动态 / 删评论 ----------
  static List<Map<String, dynamic>> _opsOf(
      Map<String, dynamic> root, String characterId) {
    final by = root['__pendingOpsByCharacter'];
    if (by is! Map) return const [];
    return ((by[characterId] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static String opKey(Map<String, dynamic> op) =>
      '${op['type']}|${op['id']}|${op['commentId'] ?? ''}|${op['commentTime'] ?? ''}|${op['commentText'] ?? ''}';

  /// 还没同步到引擎的离线操作（按角色隔离）。
  static Future<List<Map<String, dynamic>>> pendingOps(
          String characterId) async =>
      _opsOf(_readRoot(), characterId);

  static Future<bool> _writeOps(
      String characterId, List<Map<String, dynamic>> ops) async {
    final root = _readRoot();
    final by = root['__pendingOpsByCharacter'] is Map
        ? Map<String, dynamic>.from(root['__pendingOpsByCharacter'] as Map)
        : <String, dynamic>{};
    by[characterId] = ops;
    root['__pendingOpsByCharacter'] = by;
    if (!await _writeRoot(root)) return false;
    final back = await pendingOps(characterId);
    return back.length == ops.length &&
        back.map(opKey).toSet().containsAll(ops.map(opKey));
  }

  /// 离线改动态：记待办（同一条只留最新一次），验落盘才回 true。
  static Future<bool> setPendingEdit(
      String characterId, String id, String text) async {
    if (id.isEmpty) return false;
    final ops = (await pendingOps(characterId))
        .where((o) => !(o['type'] == 'edit' && o['id'] == id))
        .toList()
      ..add({'type': 'edit', 'id': id, 'text': text});
    return _writeOps(characterId, ops);
  }

  /// 离线删评论：记待办，验落盘才回 true。
  static Future<bool> addPendingCommentDelete(String characterId, String id,
      {String commentId = '', int? commentTime, String commentText = ''}) async {
    if (id.isEmpty) return false;
    final op = <String, dynamic>{
      'type': 'commentDelete',
      'id': id,
      'commentId': commentId,
      'commentTime': commentTime,
      'commentText': commentText,
    };
    final ops = await pendingOps(characterId);
    if (ops.any((o) => opKey(o) == opKey(op))) return true;
    return _writeOps(characterId, [...ops, op]);
  }

  /// 引擎确认同步完一条待办后清掉它。
  static Future<bool> clearPendingOp(
      String characterId, Map<String, dynamic> op) async {
    final ops = (await pendingOps(characterId))
        .where((o) => opKey(o) != opKey(op))
        .toList();
    return _writeOps(characterId, ops);
  }

  /// 把待办套到一份动态列表上（本机先显示改后/删后的样子，
  /// 引擎那份还没同步时刷新也不会把旧内容顶回来）。
  static Future<List<Map<String, dynamic>>> applyPendingOps(
      String characterId, List<Map<String, dynamic>> items) async {
    final ops = await pendingOps(characterId);
    if (ops.isEmpty) return items;
    var out = items.map((e) => Map<String, dynamic>.from(e)).toList();
    for (final op in ops) {
      final id = (op['id'] ?? '').toString();
      if (op['type'] == 'edit') {
        out = [
          for (final e in out)
            if ((e['id'] ?? '').toString() == id)
              {...e, 'text': (op['text'] ?? '').toString()}
            else
              e,
        ];
      } else if (op['type'] == 'commentDelete') {
        out = [
          for (final e in out)
            if ((e['id'] ?? '').toString() == id)
              {
                ...e,
                'comments': ((e['comments'] as List?) ?? const [])
                    .whereType<Map>()
                    .where((c) => !_commentMatches(c, op))
                    .toList(),
              }
            else
              e,
        ];
      }
    }
    return out;
  }

  static bool _commentMatches(Map c, Map<String, dynamic> op) {
    final cid = (op['commentId'] ?? '').toString();
    if (cid.isNotEmpty && (c['id'] ?? '').toString() == cid) return true;
    final time = (op['commentTime'] as num?)?.toInt();
    return time != null &&
        (c['time'] as num?)?.toInt() == time &&
        (c['text'] ?? '').toString() ==
            (op['commentText'] ?? '').toString();
  }

  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    final root = _readRoot();
    final hidden = _hiddenOf(root, characterId);
    final list = root[characterId];
    if (list is! List) return const [];
    final items = list
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => !hidden.contains((e['id'] ?? '').toString()))
        .toList();
    return applyPendingOps(characterId, items);
  }

  static Future<bool> save(
      String characterId, List<Map<String, dynamic>> items0) async {
    final root = _readRoot();
    final hidden = _hiddenOf(root, characterId);
    final items = await applyPendingOps(characterId, items0);
    root[characterId] = items
        .where((e) => !hidden.contains((e['id'] ?? '').toString()))
        .map((e) => {
              'id': e['id'],
              'by': e['by'],
              'text': e['text'],
              'time': e['time'],
              'liked': e['liked'],
              'comments': e['comments'],
              'characterId': e['characterId'],
              // 附件元数据（id/名字/类型）一并存，离线重进还能看图听语音；
              // 真文件在引擎那边，离线点开拉不到时界面会如实报错。
              if (e['attachments'] is List &&
                  (e['attachments'] as List).isNotEmpty)
                'attachments': e['attachments'],
              if (e['editedAt'] != null) 'editedAt': e['editedAt'],
            })
        .toList();
    final ok = await _writeRoot(root);
    if (!ok) return false;
    final back = await load(characterId);
    return back.length == (root[characterId] as List).length;
  }

  /// 删除角色时清掉它的动态缓存，不留孤儿。
  static Future<void> removeCharacter(String characterId) async {
    final root = _readRoot();
    var changed = root.remove(characterId) != null;
    final by = root['__hiddenByCharacter'];
    if (by is Map && by.containsKey(characterId)) {
      root['__hiddenByCharacter'] = Map<String, dynamic>.from(by)
        ..remove(characterId);
      changed = true;
    }
    final ops = root['__pendingOpsByCharacter'];
    if (ops is Map && ops.containsKey(characterId)) {
      root['__pendingOpsByCharacter'] = Map<String, dynamic>.from(ops)
        ..remove(characterId);
      changed = true;
    }
    if (changed) await _writeRoot(root);
  }
}
