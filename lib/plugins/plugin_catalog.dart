import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 线上插件目录：npm（keywords:dsh-plugin）+ GitHub（topic:dsh-plugin）。
/// 数据全部来自公开接口实时返回，不内置、不编造；拿不到就返回空并说明。
class PluginCatalog {
  static Future<List<Map<String, dynamic>>> Function(String query)?
      debugFetcher;

  static Future<List<Map<String, dynamic>>> search(String query) async {
    if (debugFetcher != null) return debugFetcher!(query);
    final results = await Future.wait([
      _npm(query).catchError((_) => <Map<String, dynamic>>[]),
      _github(query).catchError((_) => <Map<String, dynamic>>[]),
    ]);
    return merge(results[0], results[1]);
  }

  static Future<dynamic> _getJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.userAgentHeader, 'XiCore');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}', uri: uri);
      }
      return jsonDecode(body);
    } finally {
      client.close(force: true);
    }
  }

  static String categoryOf(String text) {
    final t = text.toLowerCase();
    bool has(List<String> words) => words.any(t.contains);
    if (has(['memory', '记忆', 'context', '上下文'])) return '记忆与上下文';
    if (has(['model', '模型', 'provider', '渠道', 'llm'])) return '模型与渠道';
    if (has(
        ['voice', 'tts', 'asr', '语音', 'image', 'video', '图片', '视频', 'media'])) {
      return '媒体与语音';
    }
    if (has(['search', '搜索', 'browser', '浏览器', 'web', '联网', 'mcp'])) {
      return '联网与工具';
    }
    if (has(['wechat', '微信', 'qq', 'telegram', '飞书', 'message', '消息'])) {
      return '消息与桥接';
    }
    if (has(['token', 'usage', '用量', '费用', 'quota', '余额', 'cost'])) {
      return '用量与费用';
    }
    if (has(
        ['dev', '开发', 'code', '代码', 'git', 'terminal', '终端', 'file', '文件'])) {
      return '开发与系统';
    }
    return '其他';
  }

  static Future<List<Map<String, dynamic>>> _npm(String query) async {
    final q = query.trim();
    final text = q.isEmpty ? 'keywords:dsh-plugin' : '$q keywords:dsh-plugin';
    final uri = Uri.https('registry.npmjs.org', '/-/v1/search', {
      'text': text,
      'size': '40',
    });
    final j = await _getJson(uri);
    final objects = (j['objects'] as List? ?? const []).whereType<Map>();
    final items = <Map<String, dynamic>>[];
    for (final o in objects) {
      final pkg = o['package'];
      if (pkg is! Map) continue;
      final name = (pkg['name'] ?? '').toString();
      if (name.isEmpty) continue;
      final keywords =
          (pkg['keywords'] as List? ?? const []).map((e) => '$e').toList();
      final desc = (pkg['description'] ?? '').toString();
      final links = pkg['links'] is Map ? pkg['links'] as Map : const {};
      items.add({
        'name': name,
        'title': name,
        'version': (pkg['version'] ?? '').toString(),
        'description': desc,
        'author': ((pkg['publisher'] as Map?)?['username'] ?? '').toString(),
        'category': categoryOf('$name $desc ${keywords.join(' ')}'),
        'tags': keywords.take(4).toList(),
        // npm 没有用户评分，不拿搜索质量分冒充评分
        'source': 'npm',
        'repository': (links['repository'] ?? '').toString(),
        'homepage': (links['homepage'] ?? links['npm'] ?? '').toString(),
        'installSpec': '$name@${pkg['version']}',
        'installed': false,
        'enabled': false,
        'official': false,
        'removable': false,
      });
    }
    // 近 30 天下载量（npm 官方统计接口），失败就不显示，不编造
    await Future.wait(items.take(24).map((item) async {
      try {
        final name = item['name'].toString();
        final d = await _getJson(
            Uri.https('api.npmjs.org', '/downloads/point/last-month/$name'));
        if (d is Map && d['downloads'] is num) {
          item['downloads'] = (d['downloads'] as num).toInt();
        }
      } catch (_) {}
    }));
    return items;
  }

  static Future<List<Map<String, dynamic>>> _github(String query) async {
    final q = query.trim();
    final text = q.isEmpty ? 'topic:dsh-plugin' : '$q topic:dsh-plugin';
    final uri = Uri.https('api.github.com', '/search/repositories', {
      'q': text,
      'sort': 'stars',
      'order': 'desc',
      'per_page': '30',
    });
    final j = await _getJson(uri);
    final repos = (j['items'] as List? ?? const []).whereType<Map>();
    return [
      for (final r in repos)
        if ((r['full_name'] ?? '').toString().isNotEmpty)
          {
            'name': (r['name'] ?? '').toString(),
            'title': (r['name'] ?? '').toString(),
            'version': '',
            'description': (r['description'] ?? '').toString(),
            'author': ((r['owner'] as Map?)?['login'] ?? '').toString(),
            'category': categoryOf(
                '${r['name']} ${r['description'] ?? ''} ${(r['topics'] as List? ?? const []).join(' ')}'),
            'tags': (r['topics'] as List? ?? const [])
                .map((e) => '$e')
                .where((e) => e != 'dsh-plugin')
                .take(4)
                .toList(),
            'stars': r['stargazers_count'],
            'source': 'GitHub',
            'repository': (r['html_url'] ?? '').toString(),
            'homepage': (r['homepage'] ?? '').toString(),
            'license': ((r['license'] as Map?)?['spdx_id'] ?? '').toString(),
            'installSpec': 'github:${r['full_name']}',
            'installed': false,
            'enabled': false,
            'official': false,
            'removable': false,
          },
    ];
  }

  static String _repoKey(String url) => url
      .toLowerCase()
      .replaceFirst('https://github.com/', '')
      .replaceFirst('http://github.com/', '')
      .replaceFirst('git+', '')
      .replaceFirst(RegExp(r'\.git$'), '')
      .replaceAll(RegExp(r'/$'), '');

  /// npm 为主（可直接安装），GitHub 同仓库条目合并星标；GitHub 独有条目保留。
  static List<Map<String, dynamic>> merge(
      List<Map<String, dynamic>> npm, List<Map<String, dynamic>> github) {
    final byRepo = <String, Map<String, dynamic>>{};
    final byName = <String, Map<String, dynamic>>{};
    for (final item in npm) {
      byName[item['name'].toString().toLowerCase()] = item;
      final repo = _repoKey((item['repository'] ?? '').toString());
      if (repo.isNotEmpty) byRepo[repo] = item;
    }
    final out = [...npm];
    for (final g in github) {
      final repo = _repoKey((g['repository'] ?? '').toString());
      final hit = byRepo[repo] ?? byName[g['name'].toString().toLowerCase()];
      if (hit != null) {
        hit['stars'] = g['stars'];
        if ((hit['license'] ?? '').toString().isEmpty) {
          hit['license'] = g['license'];
        }
        hit['source'] = 'npm · GitHub';
      } else {
        out.add(g);
      }
    }
    return out;
  }

  /// 常见英文标签 → 中文（市场里不再满屏英文标签）。
  static const _tagZh = {
    'memory': '记忆', 'context': '上下文', 'voice': '语音', 'tts': '朗读',
    'asr': '识别', 'image': '图片', 'video': '视频', 'search': '搜索',
    'browser': '浏览器', 'web': '联网', 'tool': '工具', 'tools': '工具',
    'mcp': 'MCP 工具', 'chat': '聊天', 'message': '消息', 'wechat': '微信',
    'telegram': 'Telegram', 'model': '模型', 'provider': '渠道',
    'llm': '大模型', 'token': '用量', 'usage': '用量', 'cost': '费用',
    'quota': '额度', 'file': '文件', 'files': '文件', 'code': '代码',
    'git': 'Git', 'terminal': '终端', 'dev': '开发', 'plugin': '插件',
    'agent': '智能体', 'ai': 'AI', 'automation': '自动化',
    'notification': '通知', 'schedule': '定时', 'task': '任务',
    'reminder': '提醒', 'weather': '天气', 'music': '音乐',
    'translation': '翻译', 'translate': '翻译', 'summary': '摘要',
    'knowledge': '知识库', 'database': '数据库', 'api': '接口',
  };

  static String tagZh(String tag) =>
      _tagZh[tag.trim().toLowerCase()] ?? tag;

  /// 中文说明：线上目录的简介大多是英文。原文已有中文就用原文；
  /// 否则按名称/简介/标签里的关键词拼一句中文用途说明，
  /// 明说这是按关键词整理的，不冒充作者原文（原文在详情里保留）。
  static String chineseSummary(Map<String, dynamic> p) {
    final desc = (p['description'] ?? '').toString().trim();
    if (RegExp(r'[\u4e00-\u9fff]').hasMatch(desc)) return desc;
    final hay =
        '${p['name'] ?? ''} $desc ${((p['tags'] as List?) ?? const []).join(' ')}'
            .toLowerCase();
    const topics = <(List<String>, String)>[
      (['memory', 'remember', 'recall'], '给角色加长期记忆，聊过的事能想起来'),
      (['context', 'compress', 'summar'], '压缩和整理聊天上下文，长聊不丢重点'),
      (['voice', 'tts', 'speech', 'speak'], '语音朗读相关，让角色开口说话'),
      (['asr', 'transcri', 'recogn'], '语音识别相关，把说的话转成文字'),
      (['image', 'picture', 'draw', 'photo'], '图片生成或处理相关'),
      (['video'], '视频生成或处理相关'),
      (['search', 'browser', 'web', 'browse', 'fetch'], '联网搜索/看网页相关'),
      (['wechat', 'telegram', 'qq', 'message', 'bridge'], '把消息接到其他聊天软件'),
      (['model', 'provider', 'llm', 'openai', 'claude', 'deepseek'], '模型渠道相关，接更多模型服务'),
      (['token', 'usage', 'cost', 'quota', 'billing'], '统计用量和费用，额度心里有数'),
      (['file', 'document', 'pdf', 'office'], '文件读写和文档处理相关'),
      (['code', 'git', 'terminal', 'shell', 'dev'], '开发工具相关，写代码跑命令'),
      (['schedule', 'cron', 'reminder', 'task'], '定时任务和提醒相关'),
      (['weather'], '查天气相关'),
      (['music', 'song'], '音乐相关'),
      (['translat'], '翻译相关'),
      (['knowledge', 'rag', 'database', 'note'], '知识库/笔记检索相关'),
      (['mcp', 'tool'], '给角色加可调用的工具'),
      (['persona', 'character', 'roleplay'], '角色人设相关'),
      (['emotion', 'mood'], '情绪状态相关'),
    ];
    for (final (words, zh) in topics) {
      if (words.any(hay.contains)) return zh;
    }
    final cat = (p['category'] ?? '').toString().trim();
    return cat.isEmpty || cat == '其他'
        ? '作者没写中文介绍，装之前先看详情里的原文'
        : '$cat类插件，作者没写中文介绍，装之前先看详情里的原文';
  }
}
