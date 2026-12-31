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
}
