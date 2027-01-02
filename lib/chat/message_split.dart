/// 隐藏时间标记 [[time:...]] 是引擎喂给模型的上下文，任何位置
/// （开头/中间/引用/排队预览里被模型复述）都不许露给用户。
/// 流式生成到一半的残缺标记（还没闭合）也一并藏掉。
final _timeMarkerRe = RegExp(r'\[\[time:[^\]]*\]\]\s*');
final _timeMarkerPartialRe = RegExp(r'\[\[time:[^\]]*$');

String stripHiddenTimeMarkers(String text) {
  if (!text.contains('[[time:')) return text;
  return text
      .replaceAll(_timeMarkerRe, '')
      .replaceAll(_timeMarkerPartialRe, '');
}

/// 把一条长回复按句子拆成几条“像真人聊天”的气泡。
/// 规则：含 Markdown 结构（代码块/列表/标题/引用/表格/粗体/行内代码/链接）不拆，保证格式完整；
/// 纯文字按句号/问号/叹号/换行拆句，合并成约 12–30 字一条；最多 6 条。
final _sentenceRe = RegExp(r'[^。！？!?\n]+[。！？!?]*');
final _mdInlineRe = RegExp(r'\*\*|__|`|\[[^\]]+\]\([^)]+\)');
final _mdListRe = RegExp(r'^([-*+]|\d+[.)])\s+');

/// 分条结果缓存：拉历史/重连/一轮结束都会把最近 100 条回复重新分条，
/// 文本没变就别再跑正则切句。LRU 上限 256 条，满了只淘汰最旧一条，
/// 不整表清空（整表清会让打开长聊时反复全量重算）。返回的列表只读使用。
final _splitCache = <String, List<String>>{};

List<String> splitReply(String text) {
  final hit = _splitCache.remove(text);
  if (hit != null) {
    _splitCache[text] = hit; // 刷新 LRU 顺序
    return hit;
  }
  final out = _splitReplyUncached(text);
  if (_splitCache.length >= 256) _splitCache.remove(_splitCache.keys.first);
  _splitCache[text] = out;
  return out;
}

List<String> _splitReplyUncached(String text) {
  final t = text.trim();
  if (t.isEmpty) return const [];
  if (_hasMarkdown(t)) return [t];
  final sentences = <String>[];
  for (final m in _sentenceRe.allMatches(t)) {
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
    } else if (cur.length < 12 ||
        (cur.length + s.length <= 30 && cur.length < 22)) {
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

bool _hasMarkdown(String t) {
  if (t.contains('```')) return true;
  // 纯文字快路：没有标记字符就不跑正则（绝大多数回复走这里）
  if ((t.contains('*') ||
          t.contains('_') ||
          t.contains('`') ||
          t.contains('[')) &&
      _mdInlineRe.hasMatch(t)) {
    return true;
  }
  for (final raw in t.split('\n')) {
    final s = raw.trim();
    if (s.startsWith('#') ||
        s.startsWith('>') ||
        s.startsWith('|') ||
        _mdListRe.hasMatch(s)) {
      return true;
    }
  }
  return false;
}

/// 一条回复当前该拆成几段、已经显示几段。
class ReplyParts {
  const ReplyParts(this.parts, this.shown);
  final List<String> parts;
  final int shown;
}

/// 分条显示的时序（修「先整段闪现、消失、再一段段重发」）：
/// - 分条开 + 还在流式生成（live）：整段先扣住不显示（shown=0），
///   只显示「正在输入」，绝不先把整段露出来；
/// - 分条开 + 回复落盘（final）：从 0 开始逐段显示；
///   拆不出多段（短句/带格式）就整段一次显示；
/// - 分条关：流式和落盘都整段显示，和以前一样；
/// - 整段已经露过（比如中途才打开分条）就直接全显示，不消失重发；
/// - 重复收到落盘事件时保持已显示段数，不从头再来。
ReplyParts replyPartsFor({
  required bool splitOn,
  required bool live,
  required String text,
  int? previousShown,
  int? previousPartCount,
}) {
  if (!splitOn) return ReplyParts(<String>[text], 1);
  final parts = splitReply(text);
  if (parts.isEmpty) return ReplyParts(<String>[text], 1);
  if (live) return ReplyParts(parts, 0);
  if (parts.length == 1) return ReplyParts(parts, 1);
  if (previousShown == null) return ReplyParts(parts, 0);
  if (previousPartCount == 1 && previousShown >= 1) {
    return ReplyParts(parts, parts.length);
  }
  return ReplyParts(parts, previousShown.clamp(0, parts.length));
}

/// 重新拉历史时，一条回复该保留显示几段：
/// - 之前显示到哪就接着哪（逐段显示中途重拉不消失、不重发）；
/// - 整段已经露过就全显示；
/// - 历史里第一次出现、又是刚到的新回复：从 0 逐段显示；
/// - 打开聊天第一次拉历史：全部直接显示，不逐段重播旧记录。
int carryShownOnReload({
  required bool splitOn,
  required int newPartCount,
  int? oldShown,
  int? oldPartCount,
  bool isNewArrival = false,
}) {
  if (newPartCount <= 1) return newPartCount;
  if (oldShown == null) {
    return (splitOn && isNewArrival) ? 0 : newPartCount;
  }
  if (oldPartCount == 1 && oldShown >= 1) return newPartCount;
  return oldShown.clamp(0, newPartCount);
}
