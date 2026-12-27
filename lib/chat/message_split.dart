/// 把一条长回复按句子拆成几条“像真人聊天”的气泡。
/// 规则：按句号/问号/叹号/换行拆句，合并成约 12–30 字一条；
/// 含代码块的不拆；最多 6 条（多出来的并进最后一条）。
List<String> splitReply(String text) {
  final t = text.trim();
  if (t.isEmpty) return const [];
  if (t.contains('```')) return [t];
  final re = RegExp(r'[^。！？!?\n]+[。！？!?]*');
  final sentences = <String>[];
  for (final m in re.allMatches(t)) {
    final s = m.group(0)!.trim();
    if (s.isNotEmpty) sentences.add(s);
  }
  if (sentences.isEmpty) return [t];
  if (sentences.length == 1) return [t];
  final out = <String>[];
  var cur = '';
  for (final s in sentences) {
    if (cur.isEmpty) {
      cur = s;
    } else if (cur.length < 12 || (cur.length + s.length <= 30 && cur.length < 22)) {
      cur += s;
    } else {
      out.add(cur);
      cur = s;
    }
  }
  if (cur.isNotEmpty) out.add(cur);
  if (out.length > 6) {
    final head = out.sublist(0, 5);
    head.add(out.sublist(5).join());
    return head;
  }
  return out;
}
