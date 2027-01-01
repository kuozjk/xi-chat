import 'dart:convert';
import '../xi_paths.dart';

/// 主动关心配置的本机缓存：聊天设置和关心页共用同一份。
///
/// 以前两页各存一份内存状态、进门都等 XiAutoLogin.ensure +
/// /api/proactive 两段串行请求才知道开没开，点开「主动找你」
/// 要干等。现在进门先上本机上次确认的配置（标 stale 后台对齐），
/// 引擎确认/保存成功后回写这里，两页看到的是同一份。
class ProactiveCache {
  static Future<Map<String, dynamic>?> load() async {
    try {
      final f = XiPaths.file('proactive_cache.json');
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return null;
      final cfg = j['proactive'];
      return cfg is Map ? Map<String, dynamic>.from(cfg) : null;
    } catch (_) {
      return null;
    }
  }

  /// 写完回读验落盘；没存上回 false（界面仍以引擎读回为准，
  /// 只是下次进门少一份即时缓存，不假报）。
  static Future<bool> save(Map<String, dynamic> cfg) async {
    try {
      return await XiPaths.writeVerified(
        'proactive_cache.json',
        jsonEncode({'proactive': cfg}),
      );
    } catch (_) {
      return false;
    }
  }
}
