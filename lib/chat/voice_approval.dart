/// 语音审批指令解析：把转写文本判成引擎认的三种决定。
///
/// 返回 'once'（允许这一次）/ 'session'（同类事 30 分钟内都行）/
/// 'reject'（不许）；听不出明确决定回 null，调用方请用户重说，
/// 不许猜——猜错就是替用户点了允许。
///
/// 以前是 contains 链且拒绝分支里有个裸「不」排在最前：
/// 「不用问了，以后都允许」「不拒绝，允许」「可以不用再问」
/// 全被判成拒绝。现在先处理双重否定/「不用问」这类说法，
/// 裸「不」只在整句就是拒绝时才算。
String? parseVoiceApproval(String raw) {
  var text = raw.trim().toLowerCase();
  if (text.isEmpty) return null;

  // 英文说法（保留空格做词界判断，别让 "no" 命中 "note"）。
  final en = ' ${text.replaceAll(RegExp(r"[^a-z']+"), ' ')} ';
  if (en.contains(" don't ") ||
      en.contains(' do not ') ||
      en.contains(' reject ') ||
      en.contains(' deny ') ||
      en.contains(' never ')) {
    return 'reject';
  }
  if (en.contains(' always ') || en.contains(' every time ')) {
    return (en.contains(' allow ') || en.contains(' approve ') || en.contains(' yes '))
        ? 'session'
        : null;
  }
  if (en.contains(' allow ') ||
      en.contains(' approve ') ||
      en.contains(' yes ') ||
      en.contains(' ok ') ||
      en.contains(' okay ')) {
    return 'once';
  }
  if (en.contains(' no ') || en.contains(' nope ')) return 'reject';

  // 繁体转写偶发，先归一到简体关键词。
  const trad = {
    '允許': '允许',
    '拒絕': '拒绝',
    '這': '这',
    '麼': '么',
    '嗎': '吗',
    '別': '别',
    '問': '问',
    '總': '总',
    '類': '类',
    '鐘': '钟',
    '沒': '没',
    '問題': '问题',
    '確認': '确认',
    '通過': '通过',
    '準': '准',
    '對': '对',
    '說': '说',
  };
  trad.forEach((k, v) => text = text.replaceAll(k, v));
  // 去掉标点空白，剩下的就是说话内容本身。
  text = text.replaceAll(RegExp(r'[\s，。、！？；：,.!?;:…~～·\-—_「」『』""' "'" r'()（）]+'), '');
  if (text.isEmpty) return null;

  bool has(List<String> words) => words.any(text.contains);

  // 问句不是决定：「可以吗」「好不好」是反问，不能当允许。
  // 「这还用问吗」是反话，等于不用问、都行。
  if (text.contains('还用问')) return 'session';
  if (text.endsWith('吗') ||
      has(['好不好', '行不行', '可以不可以', '允不允许', '同不同意', '对不对', '是不是', '还是'])) {
    return null;
  }

  // 「以后也/都不行」类：带时间范围的拒绝，排在 session 之前，
  // 免得「以后都不行」被「以后」判成 session。
  if (has(['以后都不', '以后也不', '一直不', '总是不', '都不要', '都不允许', '都不同意', '都不行'])) {
    return 'reject';
  }
  // 「不要一直允许，只这一次」：限定范围的允许，不是 session。
  final onceOnly = has(['只这一次', '就这一次', '仅这一次', '只一次', '就一次', '这一次就行', '一次就行']);
  if (onceOnly && !has(['这一次也不', '这一次不'])) return 'once';

  // 「不用问了」类：拒绝的是「问」，不是这件事本身 = 同类都行。
  if (has(['不用问', '不要问', '别问', '不用再问', '不要再问', '别再问', '不许再问', '以后不用问'])) {
    return 'session';
  }
  // 同类/一段时间都行。
  if (has([
    '同类',
    '三十分钟',
    '30分钟',
    '这个聊天',
    '以后都',
    '一直都',
    '总是可以',
    '都可以',
    '都行',
    '都允许',
    '全部允许',
    '全都允许',
    '都批准',
    '一直允许',
    '总是允许',
    '以后允许',
    '以后可以',
    '长期允许',
  ])) {
    return 'session';
  }

  // 双重否定 = 允许：「不拒绝」「不是不行」。
  if (has(['不拒绝', '别拒绝', '不要拒绝', '不用拒绝', '不是不行', '不是不可以', '没说不行', '没说不许'])) {
    return 'once';
  }
  // 纠正口吻：「不不，允许」先否定的是上一句，不是这件事。
  // 至少两个「不」才算纠正，单个是「不可以/不允许」真拒绝。
  if (RegExp(r'^不{2,}(允许|可以|同意|批准)').hasMatch(text)) return 'once';

  // 明确拒绝。注意「不要」已排除「不要问/不要拒绝」两种情况。
  if (has([
    '不行',
    '不可以',
    '不能',
    '不要',
    '不许',
    '不允许',
    '不同意',
    '不批准',
    '不通过',
    '拒绝',
    '驳回',
    '别做',
    '别动',
    '先别',
    '停下',
    '算了',
    '不好',
    '不对',
    '没门',
    '休想',
  ])) {
    return 'reject';
  }
  // 整句就是「不/不不不」才是裸拒绝；句子里带个「不」不算。
  if (RegExp(r'^不+$').hasMatch(text)) return 'reject';

  // 只说「这一次」：在审批语境里就是允许这一次。
  if (text.contains('这一次')) return 'once';

  // 明确允许。「行/好」已被上面的「不行/不好」先拦掉。
  if (has([
    '允许',
    '同意',
    '批准',
    '可以',
    '没问题',
    '确认',
    '通过',
    '准了',
    '去吧',
    '做吧',
    '就这样',
    '当然',
    '好的',
    '好啊',
    '行啊',
    '行吧',
    '是的',
    '好',
    '行',
  ])) {
    return 'once';
  }
  // 「嗯/对」整句说才是答应，混在长句里只是语气词。
  if (RegExp(r'^(嗯+|对+|对的)$').hasMatch(text)) return 'once';
  return null;
}
