import 'dart:convert';
import 'dart:io';

import '../xi_paths.dart';

/// 聊天补强（本机侧）：离线排队、置顶、收藏、单条本机隐藏、链接防钓鱼。
/// 全部本机落盘、fail-open：存不上就如实回 false，不假报、不丢消息。

/// 本机 JSON 读缓存：这些文件以前每次读都同步读盘+解码，而调用点在
/// 气泡 build（排队标签）、拉历史（隐藏名单）、加载更早消息里，
/// 等于滚动/流式每帧在 UI 线程读文件。按路径+修改时间+大小校验，
/// 没变就用上次解码结果（返回副本，调用方改副本不污染缓存）；
/// 本文件内的写统一走 _writeJson 主动失效，外部改文件靠 mtime/大小发现。
final _jsonCache = <String, ({DateTime modified, int size, Object? value})>{};

Object? _readJsonCached(String name) {
  try {
    final f = XiPaths.file(name);
    final st = f.statSync();
    if (st.type == FileSystemEntityType.notFound) {
      _jsonCache.remove(f.path);
      return null;
    }
    final hit = _jsonCache[f.path];
    if (hit != null && hit.modified == st.modified && hit.size == st.size) {
      return hit.value;
    }
    final j = jsonDecode(f.readAsStringSync());
    if (_jsonCache.length >= 32) _jsonCache.clear();
    _jsonCache[f.path] = (modified: st.modified, size: st.size, value: j);
    return j;
  } catch (_) {
    return null;
  }
}

bool _writeJson(String name, String content) {
  _jsonCache.remove(XiPaths.file(name).path);
  return XiPaths.writeVerifiedSync(name, content);
}

Map<String, dynamic> _readJsonMap(String name) {
  final j = _readJsonCached(name);
  return j is Map ? Map<String, dynamic>.from(j) : {};
}

List<Map<String, dynamic>> _readJsonList(String name) {
  final j = _readJsonCached(name);
  return j is List
      ? j.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : [];
}

/// 离线排队：发送失败（没连上/超时）的消息落盘排队，连上自动发。
/// id 同时作 clientMsgId 重发，引擎若按 id 去重就不会重复；
/// 附件只存已上传的附件 id（上传失败的附件不在这里假装排队）。
class OutboxStore {
  static const _file = 'chat_outbox.json';

  static List<Map<String, dynamic>> all() => _readJsonList(_file);

  static List<Map<String, dynamic>> forSession(String sessionId) =>
      all().where((e) => e['sessionId'] == sessionId).toList();

  static bool add(Map<String, dynamic> item) {
    final items = all();
    if (items.any((e) => e['id'] == item['id'])) return true;
    items.add(item);
    return _writeJson(_file, jsonEncode(items));
  }

  static bool remove(String id) {
    final items = all().where((e) => e['id'] != id).toList();
    return _writeJson(_file, jsonEncode(items));
  }

  static bool bumpTries(String id) {
    final items = all();
    for (final e in items) {
      if (e['id'] == id) e['tries'] = ((e['tries'] as num?)?.toInt() ?? 0) + 1;
    }
    return _writeJson(_file, jsonEncode(items));
  }
}

/// 并行聊天本机记录：副会话回复不在主会话历史里，靠这里在重进/
/// 刷新/后台被杀后把气泡找回来。只存本机，不进角色包。
class ParallelChatStore {
  static const _file = 'chat_parallel.json';

  static List<Map<String, dynamic>> all() => _readJsonList(_file);

  static List<Map<String, dynamic>> forSession(String sessionId) => all()
      .where((e) => (e['mainSessionId'] ?? '').toString() == sessionId)
      .toList()
    ..sort((a, b) => ((a['createdAt'] as num?) ?? 0)
        .compareTo((b['createdAt'] as num?) ?? 0));

  static bool upsert(Map<String, dynamic> item) {
    final id = (item['id'] ?? '').toString();
    if (id.isEmpty) return false;
    final items = all();
    final i = items.indexWhere((e) => (e['id'] ?? '').toString() == id);
    if (i >= 0) {
      items[i] = {...items[i], ...item};
    } else {
      items.add(item);
    }
    items.sort((a, b) => ((a['createdAt'] as num?) ?? 0)
        .compareTo((b['createdAt'] as num?) ?? 0));
    final kept =
        items.length <= 100 ? items : items.sublist(items.length - 100);
    return _writeJson(_file, jsonEncode(kept));
  }
}

/// 置顶聊天（本机）：置顶的排在聊天列表最前。
class PinnedChats {
  static const _file = 'chat_pinned.json';

  static Set<String> all() => _readJsonList(_file)
      .map((e) => (e['sessionId'] ?? '').toString())
      .where((e) => e.isNotEmpty)
      .toSet();

  static bool isPinned(String sessionId) => all().contains(sessionId);

  static bool toggle(String sessionId) {
    final set = all();
    if (!set.remove(sessionId)) set.add(sessionId);
    return XiPaths.writeVerifiedSync(
        _file,
        jsonEncode([
          for (final id in set) {'sessionId': id}
        ]));
  }

  /// 置顶优先、其余保持原顺序（稳定排序）。
  static List<Map<String, dynamic>> sortPinnedFirst(
      List<Map<String, dynamic>> items, Set<String> pinned) {
    final top = <Map<String, dynamic>>[];
    final rest = <Map<String, dynamic>>[];
    for (final item in items) {
      (pinned.contains(item['sessionId'].toString()) ? top : rest).add(item);
    }
    return [...top, ...rest];
  }
}

/// 收藏消息（本机）：存文字快照，原文被压缩/删聊天也不丢收藏。
class FavoriteMessages {
  static const _file = 'chat_favorites.json';

  static List<Map<String, dynamic>> all() => _readJsonList(_file)
    ..sort((a, b) =>
        ((b['savedAt'] as num?) ?? 0).compareTo((a['savedAt'] as num?) ?? 0));

  static bool isFavorite(String messageId) =>
      all().any((e) => e['id'] == messageId);

  /// 返回 true=现在是收藏，false=已取消；存不上抛错由调用方如实提示。
  static bool toggle(Map<String, dynamic> item) {
    final items = all();
    final exists = items.any((e) => e['id'] == item['id']);
    final next = exists
        ? items.where((e) => e['id'] != item['id']).toList()
        : [item, ...items];
    if (!_writeJson(_file, jsonEncode(next))) {
      throw StateError('没存上，再试一次');
    }
    return !exists;
  }

  static bool remove(String id) => XiPaths.writeVerifiedSync(
      _file, jsonEncode(all().where((e) => e['id'] != id).toList()));
}

/// 删除单条：引擎会话日志只追加、真删不掉，所以是「只在本机隐藏」，
/// 界面必须明说，不假装引擎里也删了。
class HiddenMessages {
  static const _file = 'chat_hidden_messages.json';

  static Set<String> forSession(String sessionId) {
    final j = _readJsonMap(_file);
    final list = j[sessionId];
    return list is List ? list.map((e) => e.toString()).toSet() : {};
  }

  static bool hide(String sessionId, String messageId) {
    final j = _readJsonMap(_file);
    final set = forSession(sessionId)..add(messageId);
    j[sessionId] = set.toList();
    return _writeJson(_file, jsonEncode(j));
  }
}

/// 链接防钓鱼：只做本机识别和提示，不自动打开、不联网抓预览
/// （抓预览等于替用户先访问一遍可疑链接）。
class LinkSafety {
  static final _urlRe =
      RegExp(r'https?://[^\s<>"，。；：、）】」』]+', caseSensitive: false);
  static const _shorteners = {
    't.cn',
    'bit.ly',
    'tinyurl.com',
    'dwz.cn',
    'suo.im',
    'url.cn',
    'rebrand.ly',
    'is.gd',
    'cutt.ly',
  };

  static final _ipRe = RegExp(r'^\d+\.\d+\.\d+\.\d+$');

  /// assess 结果缓存：同一链接在气泡每次重建时都会被问好几次，
  /// Uri 解析+正则别重复跑。LRU 上限 128。
  static final _assessCache = <String, (String, List<String>)>{};

  static List<String> extractUrls(String text) {
    // 没链接的普通气泡快路：不跑正则扫全文
    if (!text.contains('://')) return const [];
    return _urlRe.allMatches(text).map((m) => m.group(0)!).toSet().toList();
  }

  /// 返回 (host, 风险提示列表)；提示为空 = 没看出明显问题（不等于保证安全）。
  static (String, List<String>) assess(String url) {
    final hit = _assessCache.remove(url);
    if (hit != null) {
      _assessCache[url] = hit;
      return hit;
    }
    final out = _assessUncached(url);
    if (_assessCache.length >= 128) {
      _assessCache.remove(_assessCache.keys.first);
    }
    _assessCache[url] = out;
    return out;
  }

  static (String, List<String>) _assessUncached(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return ('', const ['链接格式不对']);
    final host = uri.host.toLowerCase();
    final warnings = <String>[];
    if (uri.scheme != 'https') warnings.add('不是 https，传输不加密');
    if (host.startsWith('xn--') || host.contains('.xn--')) {
      warnings.add('域名是编码过的（punycode），可能在仿冒真网站');
    }
    if (_ipRe.hasMatch(host)) {
      warnings.add('直接用 IP 地址，没有正常域名');
    }
    if (uri.userInfo.isNotEmpty) {
      warnings.add('链接里藏了 @，@ 后面才是真去向');
    }
    if (_shorteners.contains(host)) {
      warnings.add('短链接，看不出最后跳到哪');
    }
    if (host.split('.').length >= 5) {
      warnings.add('子域名层级很多，留意真正的主域名');
    }
    return (host, warnings);
  }
}

/// 文件大小人话 + 发送前提前提示口径：与原生文件选择器统一 30MB
/// （MainActivity XI_PICK_MAX_BYTES）。以前这里写引擎 64MB，用户
/// 实际先被选择器 30MB 拦下、提示口径对不上。
class AttachmentSize {
  static const pickerLimitBytes = 30 * 1024 * 1024;
  static const warnBytes = 10 * 1024 * 1024;

  static String human(num bytes) {
    final b = bytes.toDouble();
    if (b < 1024) return '${b.toInt()} B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// base64 长度估原始字节（上传前就能算，不用等传完被拒）。
  static int bytesFromBase64(String b64) {
    final s = b64.trim();
    if (s.isEmpty) return 0;
    final pad = s.endsWith('==') ? 2 : (s.endsWith('=') ? 1 : 0);
    return (s.length * 3 ~/ 4) - pad;
  }
}
