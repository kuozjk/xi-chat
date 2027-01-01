import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../xi_paths.dart';

/// 本机会话缓存：离线/引擎未就绪时消息页先显示本机角色的会话，不转圈不清空。
///
/// 删除聊天也记在这里，是本机删除状态的单一来源：
/// - `__deletedByCharacter`：已删聊天的墓碑（永久保留）。列表、认领旧会话、
///   未读计数都查它，删掉的聊天不会因为引擎列表刷新/重启/重新绑定复活。
/// - `__pendingDeleteByCharacter`：还没同步到引擎的待删队列。离线删先记
///   这里并验落盘，连上引擎后补删，引擎确认后才清队列（墓碑不清）。
class SessionCache {
  static const _file = 'sessions_cache.json';
  static const _deletedKey = '__deletedByCharacter';
  static const _pendingKey = '__pendingDeleteByCharacter';

  /// 已删聊天 id 全集（各角色墓碑并集），界面监听它实时刷新列表。
  static final ValueNotifier<Set<String>> deletedIds =
      ValueNotifier<Set<String>>(const {});

  static String? _mirrorDir;

  static Map<String, dynamic> _readRoot() {
    try {
      final f = XiPaths.file(_file);
      if (!f.existsSync()) {
        _syncMirror(const {});
        return {};
      }
      final j = jsonDecode(f.readAsStringSync());
      final root =
          j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
      _syncMirror(root);
      return root;
    } catch (_) {
      return {};
    }
  }

  static Set<String> _idsOf(Map<String, dynamic> root, String key,
      [String? characterId]) {
    final by = root[key];
    if (by is! Map) return {};
    final out = <String>{};
    by.forEach((cid, list) {
      if (characterId != null && cid.toString() != characterId) return;
      if (list is List) {
        out.addAll(list.map((e) => e.toString()).where((e) => e.isNotEmpty));
      }
    });
    return out;
  }

  static void _syncMirror(Map<String, dynamic> root) {
    final dir = XiPaths.dir;
    final ids = _idsOf(root, _deletedKey);
    if (_mirrorDir == dir && setEquals(deletedIds.value, ids)) return;
    _mirrorDir = dir;
    deletedIds.value = Set<String>.unmodifiable(ids);
  }

  static void _ensureMirror() {
    if (_mirrorDir != XiPaths.dir) _readRoot();
  }

  /// 这个聊天是不是已经删了（墓碑查到即算，含还没补删到引擎的）。
  static bool isDeleted(String sessionId) {
    if (sessionId.isEmpty) return false;
    _ensureMirror();
    return deletedIds.value.contains(sessionId);
  }

  static Future<bool> _writeRoot(Map<String, dynamic> root) async {
    final ok = await XiPaths.writeVerified(_file, jsonEncode(root));
    if (ok) _syncMirror(root);
    return ok;
  }

  static Map<String, dynamic> _byMap(Map<String, dynamic> root, String key) {
    final by = root[key];
    return by is Map ? Map<String, dynamic>.from(by) : <String, dynamic>{};
  }

  static Future<List<Map<String, dynamic>>> load(String characterId) async {
    final root = _readRoot();
    final deleted = _idsOf(root, _deletedKey);
    final list = root[characterId];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => !deleted.contains((e['sessionId'] ?? '').toString()))
        .toList();
  }

  /// 写完回读验落盘；没存上回 false（离线列表可能不是最新，界面别假报）。
  /// 已删聊天不写回缓存：引擎列表刷新带回它也不能复活。
  static Future<bool> save(
      String characterId, List<Map<String, dynamic>> items) async {
    try {
      final root = _readRoot();
      final deleted = _idsOf(root, _deletedKey);
      root[characterId] = items
          .where((e) => !deleted.contains((e['sessionId'] ?? '').toString()))
          .map((e) => {
                'sessionId': e['sessionId'],
                'title': e['title'],
                'preview': e['preview'] ?? e['lastText'],
                'updatedAt': e['updatedAt'],
              })
          .toList();
      return await _writeRoot(root);
    } catch (_) {
      return false;
    }
  }

  /// 还没同步到引擎的待删聊天（按角色）。
  static Future<Set<String>> pendingDeletes(String characterId) async =>
      _idsOf(_readRoot(), _pendingKey, characterId);

  /// 全部角色的待删队列：连上引擎后一并补删，不等切到那个角色。
  static Future<Map<String, Set<String>>> allPendingDeletes() async {
    final root = _readRoot();
    final by = root[_pendingKey];
    if (by is! Map) return const {};
    return {
      for (final cid in by.keys.map((e) => e.toString()))
        if (_idsOf(root, _pendingKey, cid).isNotEmpty)
          cid: _idsOf(root, _pendingKey, cid),
    };
  }

  /// 本机先删：记墓碑 + 待删队列，并从各角色缓存列表里拿掉。
  /// 验落盘（读回来墓碑和队列都在）才回 true；没存上回 false，
  /// 上层不许假报已删、也不许继续清别的引用。
  static Future<bool> markDeleted(String characterId, String sessionId) async {
    if (sessionId.isEmpty) return false;
    try {
      final root = _readRoot();
      for (final key in [_deletedKey, _pendingKey]) {
        final by = _byMap(root, key);
        final ids = _idsOf(root, key, characterId)..add(sessionId);
        by[characterId] = ids.toList();
        root[key] = by;
      }
      // 缓存列表里立刻拿掉（不管挂在哪个角色名下），重进不复活。
      for (final cid in root.keys.toList()) {
        final list = root[cid];
        if (list is List) {
          root[cid] = list
              .where((e) =>
                  !(e is Map && (e['sessionId'] ?? '').toString() == sessionId))
              .toList();
        }
      }
      if (!await _writeRoot(root)) return false;
      final back = _readRoot();
      return _idsOf(back, _deletedKey, characterId).contains(sessionId) &&
          _idsOf(back, _pendingKey, characterId).contains(sessionId);
    } catch (_) {
      return false;
    }
  }

  /// 引擎已确认删掉：只清待删队列，墓碑永久保留防复活。验落盘回真假。
  static Future<bool> clearPendingDelete(
      String characterId, String sessionId) async {
    try {
      final root = _readRoot();
      if (!_idsOf(root, _pendingKey, characterId).contains(sessionId)) {
        return true;
      }
      final by = _byMap(root, _pendingKey);
      by[characterId] =
          (_idsOf(root, _pendingKey, characterId)..remove(sessionId)).toList();
      root[_pendingKey] = by;
      if (!await _writeRoot(root)) return false;
      return !_idsOf(_readRoot(), _pendingKey, characterId).contains(sessionId);
    } catch (_) {
      return false;
    }
  }

  /// 删除角色时清掉它的会话列表缓存，不留孤儿。验落盘回真假。
  /// 墓碑和待删队列保留：待删的还要补删到引擎，墓碑防旧聊天被重新认领。
  static Future<bool> removeCharacter(String characterId) async {
    try {
      final root = _readRoot();
      if (!root.containsKey(characterId)) return true;
      root.remove(characterId);
      return await _writeRoot(root);
    } catch (_) {
      return false;
    }
  }

  /// 测试隔离：清内存镜像（不动落盘文件，模拟重启靠它）。
  @visibleForTesting
  static void debugResetMirror() {
    _mirrorDir = null;
    deletedIds.value = const {};
  }
}
