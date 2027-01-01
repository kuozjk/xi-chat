import 'dart:convert';

import '../xi_paths.dart';

/// 聊天补强（本机侧）：离线排队、置顶、收藏、单条本机隐藏、链接防钓鱼。
/// 全部本机落盘、fail-open：存不上就如实回 false，不假报、不丢消息。

Map<String, dynamic> _readJsonMap(String name) {
  try {
    final f = XiPaths.file(name);
    if (!f.existsSync()) return {};
    final j = jsonDecode(f.readAsStringSync());
    return j is Map ? Map<String, dynamic>.from(j) : {};
  } catch (_) {
    return {};
  }
}

List<Map<String, dynamic>> _readJsonList(String name) {
  try {
    final f = XiPaths.file(name);
    if (!f.existsSync()) return [];
    final j = jsonDecode(f.readAsStringSync());
    return j is List
        ? j.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : [];
  } catch (_) {
    return [];
  }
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
    return XiPaths.writeVerifiedSync(_file, jsonEncode(items));
  }

  static bool remove(String id) {
    final items = all().where((e) => e['id'] != id).toList();
    return XiPaths.writeVerifiedSync(_file, jsonEncode(items));
  }

  static bool bumpTries(String id) {
    final items = all();
    for (final e in items) {
      if (e['id'] == id) e['tries'] = ((e['tries'] as num?)?.toInt() ?? 0) + 1;
    }
    return XiPaths.writeVerifiedSync(_file, jsonEncode(items));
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
    if (!XiPaths.writeVerifiedSync(_file, jsonEncode(next))) {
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
    return XiPaths.writeVerifiedSync(_file, jsonEncode(j));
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

  static List<String> extractUrls(String text) =>
      _urlRe.allMatches(text).map((m) => m.group(0)!).toSet().toList();

  /// 返回 (host, 风险提示列表)；提示为空 = 没看出明显问题（不等于保证安全）。
  static (String, List<String>) assess(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return ('', const ['链接格式不对']);
    final host = uri.host.toLowerCase();
    final warnings = <String>[];
    if (uri.scheme != 'https') warnings.add('不是 https，传输不加密');
    if (host.startsWith('xn--') || host.contains('.xn--')) {
      warnings.add('域名是编码过的（punycode），可能在仿冒真网站');
    }
    if (RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host)) {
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
