import 'dart:convert';
import 'dart:io';
import '../xi_paths.dart';

class LocalMemoryItem {
  final String id;
  final String characterId;
  final String text;
  final int createdAt;
  final int updatedAt;
  const LocalMemoryItem({required this.id, required this.characterId, required this.text, required this.createdAt, required this.updatedAt});
  Map<String, dynamic> toJson() => {'id': id, 'characterId': characterId, 'text': text, 'createdAt': createdAt, 'updatedAt': updatedAt};
  factory LocalMemoryItem.fromJson(Map<String, dynamic> j) => LocalMemoryItem(
      id: (j['id'] ?? '').toString(), characterId: (j['characterId'] ?? '').toString(), text: (j['text'] ?? '').toString(),
      createdAt: (j['createdAt'] as num?)?.toInt() ?? 0, updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0);
}

/// 本机优先记忆：引擎未连接也能记，重启不丢；按角色隔离。
class LocalMemoryStore {
  static List<LocalMemoryItem> _items = [];
  static List<LocalMemoryItem> get items => List.unmodifiable(_items);
  static File get _file => XiPaths.file('local_memories.json');

  static Future<void> load() async {
    try {
      final f = _file;
      if (!await f.exists()) { _items = []; return; }
      final j = jsonDecode(await f.readAsString());
      _items = (j is List ? j : const [])
          .whereType<Map>()
          .map((e) => LocalMemoryItem.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.id.isNotEmpty && e.text.isNotEmpty)
          .toList();
    } catch (_) { _items = []; }
  }

  static Future<void> _save() async {
    final f = _file;
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(_items.map((e) => e.toJson()).toList()));
    await tmp.rename(f.path);
  }

  static List<LocalMemoryItem> forCharacter(String characterId) =>
      _items.where((e) => e.characterId == characterId).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  static Future<LocalMemoryItem> add(String text, {String? characterId}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final item = LocalMemoryItem(
      id: 'mem-$now-${_items.length}', characterId: characterId ?? 'default',
      text: text.trim(), createdAt: now, updatedAt: now);
    _items = [item, ..._items];
    await _save();
    return item;
  }

  static Future<void> update(String id, String text) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _items = [
      for (final e in _items)
        if (e.id == id)
          LocalMemoryItem(id: e.id, characterId: e.characterId, text: text.trim(), createdAt: e.createdAt, updatedAt: now)
        else
          e,
    ];
    await _save();
  }

  static Future<void> remove(String id) async {
    _items = _items.where((e) => e.id != id).toList();
    await _save();
  }

  static List<LocalMemoryItem> recall(String query, {String? characterId, int limit = 8}) {
    final all = forCharacter(characterId ?? 'default');
    final q = query.toLowerCase();
    int score(LocalMemoryItem e) {
      var n = 0;
      for (final token in q.split(RegExp(r'[\s，。！？、,.!?]+')).where((t) => t.length >= 2)) {
        if (e.text.toLowerCase().contains(token)) n += token.length;
      }
      return n;
    }
    final ranked = [...all]..sort((a, b) {
        final d = score(b).compareTo(score(a));
        return d != 0 ? d : b.updatedAt.compareTo(a.updatedAt);
      });
    final hits = q.trim().isEmpty ? ranked : ranked.where((e) => score(e) > 0).toList();
    return hits.take(limit).toList();
  }

  static String promptText({String? characterId}) {
    final list = forCharacter(characterId ?? 'default').take(30);
    if (list.isEmpty) return '';
    return '\n\n你记得的关于用户的事（自然地用，不要逐条念）：\n${list.map((e) => '- ${e.text}').join('\n')}';
  }
}
