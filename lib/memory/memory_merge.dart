/// 记忆条数的唯一口径（记忆页 / 我们的日子 / 我的 / 角色页共用）：
/// 本机记忆全数（同文两条也是两条，用户能逐条改删）；
/// 引擎/缓存那份按规范化文字去重——和本机同文的不重复数，
/// 自己内部同文的只数一条；空文字不算一条。
/// 以前各页各写一份：角色页只数本机、我们的日子把本机同文也并掉、
/// 空条目有的数有的不数，同一角色几处条数对不上。
String normalizeMemoryText(Object? t) =>
    (t ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' ');

/// 引擎记忆归属过滤：本角色的 + 无归属旧记忆（只归主角色）。
bool memoryBelongsTo(Map<String, dynamic> e,
    {required String characterId, required bool isMain}) {
  final owner = (e['characterId'] ?? '').toString();
  return owner == characterId || (owner.isEmpty && isMain);
}

List<Map<String, dynamic>> filterMemoryOwner(
        Iterable<Map<String, dynamic>> items,
        {required String characterId, required bool isMain}) =>
    items
        .where((e) =>
            memoryBelongsTo(e, characterId: characterId, isMain: isMain))
        .toList();

/// 本机 + 引擎/缓存合并成一份列表（计数就是它的 length）。
List<Map<String, dynamic>> mergeMemoryItems(
  List<Map<String, dynamic>> local,
  Iterable<Map<String, dynamic>> other,
) {
  final seen = local.map((e) => normalizeMemoryText(e['text'])).toSet();
  return [
    ...local,
    for (final e in other)
      if (normalizeMemoryText(e['text']).isNotEmpty &&
          seen.add(normalizeMemoryText(e['text'])))
        e,
  ];
}

/// 只数条数时用（我的页/角色页）：与 [mergeMemoryItems] 同口径。
int unifiedMemoryCount(
  Iterable<String> localTexts,
  Iterable<String> otherTexts,
) {
  final local = localTexts.toList();
  final seen = local.map(normalizeMemoryText).toSet();
  var n = local.length;
  for (final t in otherTexts) {
    final norm = normalizeMemoryText(t);
    if (norm.isNotEmpty && seen.add(norm)) n++;
  }
  return n;
}
