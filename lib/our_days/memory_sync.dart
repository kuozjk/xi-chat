import '../api/xi_api.dart';
import '../memory/local_memory.dart';
import 'our_days_cache.dart';

/// 记忆页与「我们的日子」共用同一份数据、同一套改删逻辑：
/// 本机记忆先落盘并验读回；引擎同文/同 id 的那条同步删，
/// 离线删不掉就记待办（按 id 或按文字），连上后补删，期间不显示、不复活。
class MemorySync {
  static String norm(Object? t) => OurDaysCache.normalizeText(t);

  static bool _ownedBy(Map e, String cid, bool includeLegacy) {
    final owner = (e['characterId'] ?? '').toString();
    return owner == cid || (owner.isEmpty && includeLegacy);
  }

  /// 删引擎一条：先记待办，删成才清；离线回 false，待办留着补删。
  static Future<bool> deleteRemoteById(String cid, String id) async {
    if (id.isEmpty) return true;
    await OurDaysCache.setHidden(cid, id, true);
    try {
      await XiApi.I.memoryDelete(id);
      await OurDaysCache.setHidden(cid, id, false);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 删引擎里同文的条目（本机条在引擎里的副本）。
  /// 先按文字记待办：离线时任何一页都不会再显示它，连上后补删。
  static Future<bool> deleteRemoteMatching(
      String cid, String text, bool includeLegacy) async {
    final target = norm(text);
    if (target.isEmpty) return true;
    await OurDaysCache.setHiddenText(cid, target, true);
    try {
      final j = await XiApi.I.memory();
      var synced = true;
      for (final e in (j['items'] as List? ?? const [])) {
        if (e is Map &&
            _ownedBy(e, cid, includeLegacy) &&
            norm(e['text']) == target) {
          if (!await deleteRemoteById(cid, (e['id'] ?? '').toString())) {
            synced = false;
          }
        }
      }
      if (synced) await OurDaysCache.setHiddenText(cid, target, false);
      return synced;
    } catch (_) {
      return false;
    }
  }

  /// 连上引擎后补删离线待办，并把待办条目从远端列表里滤掉。
  /// 补删成功才清待办；没删成的继续藏着，不复活。
  static Future<List<Map<String, dynamic>>> flushPending(
      String cid, List<Map<String, dynamic>> remote, bool includeLegacy) async {
    var out = List<Map<String, dynamic>>.of(remote);
    final hiddenIds = await OurDaysCache.hiddenIds(cid);
    for (final id in hiddenIds) {
      try {
        await XiApi.I.memoryDelete(id);
        await OurDaysCache.setHidden(cid, id, false);
      } catch (_) {}
      out = out.where((e) => (e['id'] ?? '').toString() != id).toList();
    }
    final hiddenTexts = await OurDaysCache.hiddenTextsOf(cid);
    for (final text in hiddenTexts) {
      final matching = out
          .where((e) => _ownedBy(e, cid, includeLegacy) && norm(e['text']) == text)
          .toList();
      var synced = true;
      for (final e in matching) {
        if (!await deleteRemoteById(cid, (e['id'] ?? '').toString())) {
          synced = false;
        }
      }
      if (synced) await OurDaysCache.setHiddenText(cid, text, false);
      out = out.where((e) => norm(e['text']) != text).toList();
    }
    return out;
  }

  static Future<bool> _localHas(String cid, String text) async {
    await LocalMemoryStore.load();
    return LocalMemoryStore.forCharacter(cid)
        .any((e) => norm(e.text) == norm(text));
  }

  /// 改一条回忆/记忆：本机落盘验读回，引擎旧条同步删（离线记待办）。
  /// 回 (本机是否存好, 引擎是否已同步)。
  static Future<(bool, bool)> edit({
    required String cid,
    required Map<String, dynamic> item,
    required String newText,
    required bool includeLegacy,
  }) async {
    final oldText = (item['text'] ?? '').toString();
    await LocalMemoryStore.load();
    final local = LocalMemoryStore.forCharacter(cid);
    final byId = local.where((e) => e.id == (item['id'] ?? '').toString());
    final byText = local.where((e) => norm(e.text) == norm(oldText));
    if (byId.isNotEmpty) {
      await LocalMemoryStore.update(byId.first.id, newText);
      // 本机同文重复条一起清，旧文不残留复活。
      for (final dup in byText.where((e) => e.id != byId.first.id)) {
        await LocalMemoryStore.remove(dup.id);
      }
    } else if (byText.isNotEmpty) {
      await LocalMemoryStore.update(byText.first.id, newText);
      for (final dup in byText.skip(1)) {
        await LocalMemoryStore.remove(dup.id);
      }
    } else {
      await LocalMemoryStore.add(newText, characterId: cid);
    }
    // 用户明说要记这句：同文的旧待办作废，别把新记的藏起来。
    await OurDaysCache.setHiddenText(cid, newText, false);
    final localOk = await _localHas(cid, newText);
    var synced = true;
    if (norm(oldText) != norm(newText)) {
      synced = await deleteRemoteMatching(cid, oldText, includeLegacy);
      final itemId = (item['id'] ?? '').toString();
      final isLocalId = local.any((e) => e.id == itemId);
      if (!isLocalId && itemId.isNotEmpty) {
        if (!await deleteRemoteById(cid, itemId)) synced = false;
      }
    }
    return (localOk, synced);
  }

  /// 删一条回忆/记忆：本机同文条目全删并验读回，引擎同步删（离线记待办）。
  static Future<(bool, bool)> delete({
    required String cid,
    required Map<String, dynamic> item,
    required bool includeLegacy,
  }) async {
    final text = (item['text'] ?? '').toString();
    await LocalMemoryStore.load();
    final local = LocalMemoryStore.forCharacter(cid);
    for (final e in local.where((e) =>
        e.id == (item['id'] ?? '').toString() || norm(e.text) == norm(text))) {
      await LocalMemoryStore.remove(e.id);
    }
    final localOk = !await _localHas(cid, text);
    var synced = await deleteRemoteMatching(cid, text, includeLegacy);
    final itemId = (item['id'] ?? '').toString();
    if (!local.any((e) => e.id == itemId) && itemId.isNotEmpty) {
      if (!await deleteRemoteById(cid, itemId)) synced = false;
    }
    return (localOk, synced);
  }
}
