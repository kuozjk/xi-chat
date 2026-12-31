import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 内置浏览器查资料：搜索、打开网页、提取正文。
/// 只走 http/https；提取不到就如实报错，不编造页面内容。

class WebSearchResult {
  final String title;
  final String url;
  final String snippet;
  const WebSearchResult(
      {required this.title, required this.url, this.snippet = ''});

  String get host {
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return url;
    }
  }
}

class WebPageText {
  final String title;
  final String url;
  final String text;
  const WebPageText({required this.title, required this.url, required this.text});

  /// 发给角色看的引用文本：带出处，正文截断，不冒充全文。
  String toShareText({int maxChars = 4000}) {
    final body = text.trim();
    final cut = body.length > maxChars ? '${body.substring(0, maxChars)}…' : body;
    return '帮我看看这个网页：\n《$title》\n$url\n\n$cut';
  }
}

/// 输入是网址还是搜索词：带域名/协议的按网址，其余按搜索。
/// 返回 null 表示空输入。
Uri? normalizeWebInput(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) {
    final u = Uri.tryParse(s);
    return (u != null && u.host.isNotEmpty) ? u : null;
  }
  // 像 example.com/path 这样没空格、带点的，按网址补 https
  if (!s.contains(RegExp(r'\s')) &&
      RegExp(r'^[\w-]+(\.[\w-]+)+([/?#].*)?$').hasMatch(s)) {
    return Uri.tryParse('https://$s');
  }
  return null; // 搜索词
}

bool isSearchInput(String raw) =>
    raw.trim().isNotEmpty && normalizeWebInput(raw) == null;

Uri searchUri(String query) => Uri.https(
    'html.duckduckgo.com', '/html/', {'q': query.trim()});

String _decodeEntities(String s) {
  var out = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
  out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
    final n = int.tryParse(m.group(1) ?? '');
    return (n != null && n > 0 && n < 0x110000)
        ? String.fromCharCode(n)
        : '';
  });
  out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    final n = int.tryParse(m.group(1) ?? '', radix: 16);
    return (n != null && n > 0 && n < 0x110000)
        ? String.fromCharCode(n)
        : '';
  });
  return out;
}

String stripHtml(String html) {
  var s = html;
  s = s.replaceAll(
      RegExp(r'<(script|style|noscript|svg|iframe)[\s\S]*?</\1>',
          caseSensitive: false),
      ' ');
  s = s.replaceAll(
      RegExp(r'</(p|div|li|h[1-6]|tr|section|article|br)>',
          caseSensitive: false),
      '\n');
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = _decodeEntities(s);
  final lines = s
      .split('\n')
      .map((e) => e.replaceAll(RegExp(r'[ \t\u3000]+'), ' ').trim())
      .where((e) => e.isNotEmpty)
      .toList();
  // 去掉相邻重复行（导航/页脚常见）
  final out = <String>[];
  for (final l in lines) {
    if (out.isEmpty || out.last != l) out.add(l);
  }
  return out.join('\n');
}

String extractTitle(String html, String fallbackUrl) {
  final m = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false)
      .firstMatch(html);
  final t = m == null ? '' : stripHtml(m.group(1) ?? '').trim();
  if (t.isNotEmpty) return t.length > 120 ? t.substring(0, 120) : t;
  try {
    return Uri.parse(fallbackUrl).host;
  } catch (_) {
    return fallbackUrl;
  }
}

/// 从网页 HTML 提取可读正文。优先 article/main，太短就用全文。
WebPageText extractReadable(String html, String url) {
  String? pick(String tag) {
    final m = RegExp('<$tag[\\s>][\\s\\S]*?</$tag>', caseSensitive: false)
        .firstMatch(html);
    return m?.group(0);
  }

  var body = '';
  for (final tag in ['article', 'main']) {
    final part = pick(tag);
    if (part != null) {
      final t = stripHtml(part);
      if (t.length > body.length) body = t;
    }
  }
  if (body.length < 200) {
    final full = stripHtml(html);
    if (full.length > body.length) body = full;
  }
  // 正文太长截断并说明，避免一次塞爆上下文
  const maxChars = 20000;
  if (body.length > maxChars) body = '${body.substring(0, maxChars)}\n…（太长，只提取了前面部分）';
  return WebPageText(title: extractTitle(html, url), url: url, text: body);
}

/// 解析 DuckDuckGo html 搜索结果。解析不到返回空，不编造。
List<WebSearchResult> parseSearchResults(String html) {
  final out = <WebSearchResult>[];
  final linkRe = RegExp(
      r'<a[^>]+class="[^"]*result__a[^"]*"[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>',
      caseSensitive: false);
  final snippetRe = RegExp(
      r'class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</a>',
      caseSensitive: false);
  final snippets =
      snippetRe.allMatches(html).map((m) => stripHtml(m.group(1) ?? '')).toList();
  var i = 0;
  for (final m in linkRe.allMatches(html)) {
    var href = _decodeEntities(m.group(1) ?? '');
    final title = stripHtml(m.group(2) ?? '').trim();
    // DDG 跳转链接 //duckduckgo.com/l/?uddg=<encoded>
    final uddg = RegExp(r'[?&]uddg=([^&]+)').firstMatch(href);
    if (uddg != null) {
      try {
        href = Uri.decodeComponent(uddg.group(1) ?? '');
      } catch (_) {}
    } else if (href.startsWith('//')) {
      href = 'https:$href';
    }
    final u = Uri.tryParse(href);
    if (title.isEmpty || u == null || !u.hasScheme || u.host.isEmpty) {
      i++;
      continue;
    }
    if (u.host.contains('duckduckgo.com')) {
      i++;
      continue;
    }
    out.add(WebSearchResult(
      title: title,
      url: href,
      snippet: i < snippets.length ? snippets[i] : '',
    ));
    i++;
    if (out.length >= 20) break;
  }
  return out;
}

class WebReader {
  static const _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36 XiCore';

  static Future<String> fetchHtml(Uri uri,
      {Duration timeout = const Duration(seconds: 20)}) async {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const FormatException('只能打开 http/https 网页');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set(HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,text/plain;q=0.8');
      req.followRedirects = true;
      req.maxRedirects = 5;
      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 400) {
        await res.drain<void>();
        throw HttpException('网页返回 ${res.statusCode}，打不开');
      }
      final bytes = <int>[];
      await for (final chunk in res.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > 3 * 1024 * 1024) break; // 只取前 3MB 提取正文
      }
      try {
        return utf8.decode(bytes);
      } catch (_) {
        return latin1.decode(bytes, allowInvalid: true);
      }
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<WebSearchResult>> search(String query) async {
    final html = await fetchHtml(searchUri(query));
    final results = parseSearchResults(html);
    if (results.isEmpty) {
      throw const FormatException('没搜到结果，换个说法试试');
    }
    return results;
  }

  static Future<WebPageText> read(Uri uri) async {
    final html = await fetchHtml(uri);
    final page = extractReadable(html, uri.toString());
    if (page.text.trim().length < 20) {
      throw const FormatException('这个网页没提取到正文，可能要登录或全是图片');
    }
    return page;
  }
}
