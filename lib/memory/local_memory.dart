import 'dart:convert';
import 'dart:io';
import '../xi_paths.dart';

class LocalMemoryItem {
  final String id;
  final String characterId;
  final String text;
  final int createdAt;
  final int updatedAt;
  const LocalMemoryItem(
      {required this.id,
      required this.characterId,
      required this.text,
      required this.createdAt,
      required this.updatedAt});
  Map<String, dynamic> toJson() => {
        'id': id,
        'characterId': characterId,
        'text': text,
        'createdAt': createdAt,
        'updatedAt': updatedAt
      };
  factory LocalMemoryItem.fromJson(Map<String, dynamic> j) => LocalMemoryItem(
      id: (j['id'] ?? '').toString(),
      characterId: (j['characterId'] ?? '').toString(),
      text: (j['text'] ?? '').toString(),
      createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0);
}

/// 本机优先记忆：引擎未连接也能记，重启不丢；按角色隔离。
class LocalMemoryStore {
  static List<LocalMemoryItem> _items = [];
  static List<LocalMemoryItem> get items => List.unmodifiable(_items);
  static File get _file => XiPaths.file('local_memories.json');

  static Future<void> load() async {
    try {
      final f = _file;
      if (!f.existsSync()) {
        _items = [];
        return;
      }
      final j = jsonDecode(f.readAsStringSync());
      _items = (j is List ? j : const [])
          .whereType<Map>()
          .map((e) => LocalMemoryItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.text.isNotEmpty)
          .toList();
    } catch (_) {
      _items = [];
    }
  }

  /// 小文件同步落盘 + 回读验：点了保存立刻真存好，不等异步队列；
  /// 没存上回 false，调用方不许假报记住了。
  static bool _save() => XiPaths.writeVerifiedSync(
      'local_memories.json',
      jsonEncode(_items.map((e) => e.toJson()).toList()));

  static void _saveOrThrow(List<LocalMemoryItem> before) {
    if (!_save()) {
      _items = before; // 没落盘就退回旧的，界面和文件一致
      throw StateError('没存上，再试一次');
    }
  }

  static List<LocalMemoryItem> forCharacter(String characterId) =>
      _items.where((e) => e.characterId == characterId).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  static Future<LocalMemoryItem> add(String text, {String? characterId}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final item = LocalMemoryItem(
        id: 'mem-$now-${_items.length}',
        characterId: characterId ?? 'default',
        text: text.trim(),
        createdAt: now,
        updatedAt: now);
    final before = _items;
    _items = [item, ..._items];
    _saveOrThrow(before);
    return item;
  }

  static Future<void> update(String id, String text) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = _items;
    _items = [
      for (final e in _items)
        if (e.id == id)
          LocalMemoryItem(
              id: e.id,
              characterId: e.characterId,
              text: text.trim(),
              createdAt: e.createdAt,
              updatedAt: now)
        else
          e,
    ];
    _saveOrThrow(before);
  }

  static Future<void> remove(String id) async {
    final before = _items;
    _items = _items.where((e) => e.id != id).toList();
    _saveOrThrow(before);
  }

  /// 复制角色时把记忆一起复制到新角色：新 id、独立增删，互不影响。
  static Future<int> copyForCharacter(String fromId, String toId) async {
    final src = forCharacter(fromId);
    if (src.isEmpty || fromId == toId) return 0;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final copies = [
      for (var i = 0; i < src.length; i++)
        LocalMemoryItem(
            id: 'mem-copy-$stamp-$i',
            characterId: toId,
            text: src[i].text,
            createdAt: src[i].createdAt,
            updatedAt: src[i].updatedAt),
    ];
    final before = _items;
    _items = [...copies, ..._items];
    _saveOrThrow(before);
    return copies.length;
  }

  /// 删除角色时清掉它的本机记忆，不留孤儿（其他角色不受影响）。
  static Future<int> removeForCharacter(String characterId) async {
    final before = _items.length;
    _items = _items.where((e) => e.characterId != characterId).toList();
    final removed = before - _items.length;
    if (removed > 0 && !_save()) {
      throw StateError('没存上，再试一次');
    }
    return removed;
  }

  /// 从备份合并本机记忆：按 id 去重（同 id 以更新时间新的为准），
  /// 无 id 的按 角色+文字 去重。不删现有。返回新增/更新条数。
  static Future<int> mergeBackup(List<LocalMemoryItem> incoming) async {
    var changed = 0;
    final byId = {for (final e in _items) e.id: e};
    final seenText = {
      for (final e in _items) '${e.characterId}|${e.text.trim()}'
    };
    for (final inc in incoming) {
      if (inc.text.trim().isEmpty) continue;
      final old = inc.id.isEmpty ? null : byId[inc.id];
      if (old != null) {
        if (inc.updatedAt > old.updatedAt) {
          _items = [
            for (final e in _items)
              if (e.id == inc.id) inc else e
          ];
          byId[inc.id] = inc;
          changed++;
        }
        continue;
      }
      final key = '${inc.characterId}|${inc.text.trim()}';
      if (!seenText.add(key)) continue;
      final item = inc.id.isEmpty
          ? LocalMemoryItem(
              id: 'mem-restore-${DateTime.now().microsecondsSinceEpoch}-$changed',
              characterId: inc.characterId,
              text: inc.text.trim(),
              createdAt: inc.createdAt,
              updatedAt: inc.updatedAt)
          : inc;
      _items = [item, ..._items];
      byId[item.id] = item;
      changed++;
    }
    if (changed > 0 && !_save()) {
      throw StateError('没存上，再试一次');
    }
    return changed;
  }

  /// 与问题相关的记忆召回：中文按二元组切分（「喜欢喝什么咖啡」能命中
  /// 「喜欢喝热美式」），英文/数字按词；只返回真相关的，不凑数。
  static List<LocalMemoryItem> recall(String query,
      {String? characterId, int limit = 8}) {
    final all = forCharacter(characterId ?? 'default');
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return all.take(limit).toList();
    final tokens = <String>{};
    for (final w in q.split(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'))) {
      if (w.isEmpty) continue;
      if (RegExp(r'^[a-z0-9]+$').hasMatch(w)) {
        if (w.length >= 2) tokens.add(w);
      } else {
        // 中文串：二元组 + 整串（整串命中权重更高，见 score）
        for (var i = 0; i + 2 <= w.length; i++) {
          tokens.add(w.substring(i, i + 2));
        }
        if (w.length >= 3) tokens.add(w);
      }
    }
    if (tokens.isEmpty) return const [];
    int score(LocalMemoryItem e) {
      final t = e.text.toLowerCase();
      var n = 0;
      for (final token in tokens) {
        if (t.contains(token)) n += token.length >= 3 ? token.length * 2 : 2;
      }
      return n;
    }

    final ranked = all.where((e) => score(e) > 0).toList()
      ..sort((a, b) {
        final d = score(b).compareTo(score(a));
        return d != 0 ? d : b.updatedAt.compareTo(a.updatedAt);
      });
    return ranked.take(limit).toList();
  }

  /// 注入人设的记忆文本。带 [query]（本轮用户的话）时先放召回的相关记忆
  /// （哪怕是很久以前记的、不在最近 30 条里），再补最近的，合计有上限；
  /// 不带 query 时放最近 30 条。
  static String promptText({String? characterId, String query = ''}) {
    final cid = characterId ?? 'default';
    final recent = forCharacter(cid);
    if (recent.isEmpty) return '';
    final picked = <LocalMemoryItem>[];
    final seen = <String>{};
    if (query.trim().isNotEmpty) {
      for (final e in recall(query, characterId: cid, limit: 12)) {
        if (seen.add(e.id)) picked.add(e);
      }
    }
    for (final e in recent) {
      if (picked.length >= 30) break;
      if (seen.add(e.id)) picked.add(e);
    }
    if (picked.isEmpty) return '';
    return '\n\n你记得的关于用户的事（自然地用，不要逐条念）：\n${picked.map((e) => '- ${e.text}').join('\n')}';
  }
}
