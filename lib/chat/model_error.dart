/// 模型调用失败的人话分类：标题说清哪儿不行，说明说清为什么，
/// 动作按钮直达能修的地方。不把没钥匙、钥匙错、没额度混成一句。
typedef ModelErrorInfo = ({String title, String detail, String action});

ModelErrorInfo classifyModelError(String raw) {
  final s = raw.toLowerCase();

  bool has(List<String> words) => words.any(s.contains);

  // 没填钥匙和钥匙不对是两回事：前者去填，后者去改。
  if (has([
    'no api key',
    'missing api key',
    'api key not configured',
    'api key is required',
    'no key configured',
    '未配置钥匙',
    '没有钥匙',
    '还没填钥匙',
    '模型没配置',
    'no model configured',
    'model not configured',
  ])) {
    return (
      title: '还没填模型钥匙',
      detail: '引擎已经连上，但没有钥匙，模型没法回复。填好钥匙保存，再点重试就行。',
      action: '去填钥匙',
    );
  }
  if (has([
    'invalid api key',
    'incorrect api key',
    'invalid_api_key',
    'authentication',
    'unauthorized',
    '401',
    '钥匙不对',
    '钥匙过期',
  ])) {
    return (
      title: '钥匙不对或过期了',
      detail: '模型服务没认这把钥匙，所以没回复。检查是不是复制少了、填错了家，或钥匙已过期；改好保存再重试。',
      action: '去检查钥匙',
    );
  }
  if (has(['403', 'forbidden', 'permission denied', '无权限', '没有权限'])) {
    return (
      title: '这把钥匙没有用这个模型的权限',
      detail: '钥匙本身可能没错，但账号没开通当前模型。换一个已开通的模型，或去服务商那边开通后再试。',
      action: '去换模型',
    );
  }
  if (has([
    'model not found',
    'model_not_found',
    'unknown model',
    'invalid model',
    '模型不存在',
    '找不到模型',
  ])) {
    return (
      title: '当前模型不存在或已下线',
      detail: '服务商那边找不到现在选的模型。去模型页换一个能用的模型，再点重试。',
      action: '去换模型',
    );
  }
  if (has([
    'insufficient balance',
    'insufficient quota',
    'insufficient_quota',
    'quota exceeded',
    'billing',
    '402',
    '余额不足',
    '额度用完',
    '额度不足',
  ])) {
    return (
      title: '额度或余额不够了',
      detail: '这家的额度已经用完或余额不足，所以没回复。充值后重试，或换一家有额度的模型。',
      action: '去换模型',
    );
  }
  if (has(['429', 'rate limit', 'too many requests', '限流', '请求太频繁'])) {
    return (
      title: '请求太频繁，被限流了',
      detail: '钥匙和额度不一定有问题，是这会儿请求太密。等一会儿再重试，或换一家模型。',
      action: '去换模型',
    );
  }
  if (has([
    'transport failed',
    'socket',
    'connection',
    'timeout',
    'timed out',
    'failed to fetch',
    'network',
    'econnrefused',
    'unreachable',
    'dns',
  ])) {
    return (
      title: '连不上模型服务',
      detail: '这一步卡在网络：可能是没网、代理不通，或服务地址不对。先看网络，再检查模型页的服务地址。',
      action: '去检查模型',
    );
  }
  if (has([
    '500',
    '502',
    '503',
    '504',
    'overload',
    'internal server',
    'service unavailable',
  ])) {
    return (
      title: '模型服务那边暂时出错',
      detail: '不是你的钥匙问题，是服务商那边没处理好。等一会儿重试，或先换个模型。',
      action: '去换模型',
    );
  }
  if (s.contains('context') &&
      has(['length', 'long', 'window', 'too many tokens'])) {
    return (
      title: '这段对话太长了',
      // 旧消息删不掉（会话日志只追加），别给假选项：引导立即压缩/新对话。
      detail: '模型一次看不下这么多内容。先点「立即压缩」把旧对话收成摘要再发；'
          '还不行就开个新对话。长期记忆单独保存，不会丢。',
      action: '立即压缩',
    );
  }
  if (s.contains('content') &&
      has(['filter', 'policy', 'refus', 'safety', 'moderation'])) {
    return (
      title: '内容被模型拒绝了',
      detail: '模型的安全规则拦下了这次请求。换个说法再试，钥匙不用改。',
      action: '去换模型',
    );
  }
  return (
    title: '模型这次没回复成功',
    detail: '没能确认是钥匙、额度还是服务的问题。可以先重试；还不行就去模型页检查钥匙和当前模型。',
    action: '去检查模型',
  );
}

/// 全应用错误人话：先点名哪一层，再说下一步点哪修。
/// 原始异常只用于分类，不直接甩给普通用户。
String humanErrorText(Object error, {String layer = '引擎'}) {
  final raw = '$error';
  final s = raw.toLowerCase();
  bool has(List<String> words) => words.any(s.contains);
  if (has(['permission', '权限', 'denied', 'not allowed', '无障碍'])) {
    return '权限层没通过：先到系统设置或应用的「权限」页放行，再回来重试';
  }
  if (has([
    'api key',
    '钥匙',
    'unauthorized',
    'authentication',
    '401',
    '余额',
    '额度',
    'quota',
    'billing',
  ])) {
    final info = classifyModelError(raw);
    return '钥匙层：${info.title}。${info.detail}';
  }
  if (has([
    'socket',
    'connection',
    'timeout',
    'timed out',
    'network',
    'dns',
    'unreachable',
    '连不上',
    '超时',
  ])) {
    return '网络层连不上：先看手机网络和代理，再点重试；还不行去「本机引擎」看连接状态';
  }
  if (has(['file', '文件', 'no such', 'not found', '不存在', '打开失败'])) {
    return '文件层没打开：文件可能已被移动或删掉，重新选一个再试';
  }
  if (has(['save', '保存', 'write', '落盘', 'storage', '空间'])) {
    return '本机保存层没存上：先看手机剩余空间，再重新保存一次';
  }
  return switch (layer) {
    '钥匙' => '钥匙层没完成：去「模型」页检查钥匙和当前模型，再重试',
    '网络' => '网络层没完成：先看手机网络，再点重试',
    '权限' => '权限层没通过：去「权限」页或系统设置放行，再重试',
    '文件' => '文件层没完成：重新选文件再试，旧文件不会被改动',
    '保存' => '本机保存层没存上：重新保存一次，还不行看手机剩余空间',
    _ => '引擎层没完成：去「本机引擎」看状态，必要时重启引擎再重试',
  };
}
