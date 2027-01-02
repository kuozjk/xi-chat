import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../chat/session_cache.dart';
import '../theme/app_prefs.dart';
import '../xi_paths.dart';

/// 本地通知（系统通知栏），走 xi/audio 通道。
///
/// 未读按聊天（sessionId）分别计：每个聊天行显示自己的未读数，
/// 底栏红点是各聊天未读之和。点进某个聊天只清它自己的未读，
/// 总数随之扣减；计数落盘（xi_unread.json），重启后不清零也不复活。
///
/// 同一条消息只提醒一次：消息页和聊天页各有一条 SSE 连接，
/// 同一事件两边都收到；SSE 断线重连还会把最近消息重放一遍。
/// 以前未读去重只在内存里（重启就忘、攒够 500 条还整表清空），
/// 系统通知更是完全不去重、原生每条换新 id，同一条能叠好几条。
/// 现在「已提醒」集合落盘（xi_notify_seen.json），未读和系统通知
/// 各用一个命名空间认领同一消息 id；原生通知 id 也由消息 id
/// 稳定派生，就算漏过 Dart 去重也只是原地更新、不叠新条。
class XiNotify {
  static const _ch = MethodChannel('xi/audio');
  static const _unreadFile = 'xi_unread.json';
  static const _seenFile = 'xi_notify_seen.json';

  /// 已提醒集合上限：只淘汰最旧的，不再整表清空（清空等于全忘，
  /// 重放的老消息会整批再提醒一遍）。
  static const _seenCap = 1000;

  /// 聊天页是否在前台（在聊天页里不重复弹通知/横幅）。
  static bool _chatPageOpen = false;
  static bool get chatOpen => _chatPageOpen;

  /// 正在打开看的聊天 id（会话还没解析出来时为空串）。
  static String _openChatId = '';
  static String get openChatId => _openChatId;

  /// 每个聊天的未读数（只存 >0 的）。
  static final ValueNotifier<Map<String, int>> unreadByChat =
      ValueNotifier<Map<String, int>>(const {});

  /// 总未读 = 各聊天之和（底栏红点读这个）。
  static final ValueNotifier<int> unread = ValueNotifier<int>(0);

  static Future<void>? _loadFuture;

  /// 已提醒过的键（插入序，淘汰时从最旧的开始），落盘持久化。
  /// 键形如 `unread:<消息id>` / `show:msg:<消息id>` / `show:alert:<审批id>`。
  static final List<String> _seenOrder = <String>[];
  static final Set<String> _seen = <String>{};

  /// 落盘串行链：并发认领时写文件排队，不互相踩临时文件。
  static Future<void> _writeChain =
      Zone.root.run(() => Future<void>.value());

  static int unreadFor(String chatId) => unreadByChat.value[chatId] ?? 0;

  /// 启动时把落盘的未读和已提醒集合读回来。重复调用只读一次。
  static Future<void> loadUnread() => _loadFuture ??= _load();

  static Future<void> _load() async {
    try {
      final f = XiPaths.file(_unreadFile);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) {
          final map = <String, int>{};
          j.forEach((k, v) {
            final n = v is num ? v.toInt() : int.tryParse('$v') ?? 0;
            if (k.toString().isNotEmpty && n > 0) map[k.toString()] = n;
          });
          _publish(map);
        }
      }
    } catch (_) {
      // 文件坏了就从 0 开始，不让坏文件把未读功能拖死。
    }
    try {
      final f = XiPaths.file(_seenFile);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is List) {
          for (final e in j) {
            final key = e.toString();
            if (key.isNotEmpty && _seen.add(key)) _seenOrder.add(key);
          }
          _trimSeen();
        }
      }
    } catch (_) {
      // 已提醒集合读坏了就从空开始：最多老消息再提醒一次，
      // 不能因为它坏了就把未读/通知全拖死。
    }
  }

  static void _publish(Map<String, int> map) {
    unreadByChat.value = Map<String, int>.unmodifiable(map);
    unread.value = map.values.fold(0, (a, b) => a + b);
  }

  static void _trimSeen() {
    while (_seenOrder.length > _seenCap) {
      _seen.remove(_seenOrder.removeAt(0));
    }
  }

  static Future<void> _persistUnread() {
    final data = jsonEncode(unreadByChat.value);
    return _enqueueWrite(() => XiPaths.writeVerified(_unreadFile, data));
  }

  static bool _seenWriteQueued = false;

  static Future<void> _persistSeen() {
    // 重放一口气认领上百条时合并成一次写：快照在真正写的那一刻
    // 才取，排队期间新认领的都包含在内；写的过程中又来认领，
    // 标志已清，会再排一次，不丢。
    if (_seenWriteQueued) return _writeChain;
    _seenWriteQueued = true;
    return _enqueueWrite(() {
      _seenWriteQueued = false;
      return XiPaths.writeVerified(_seenFile, jsonEncode(_seenOrder));
    });
  }

  static Future<void> _enqueueWrite(Future<bool> Function() write) {
    return Zone.root.run(() => _enqueueWriteRoot(write));
  }

  static Future<void> _enqueueWriteRoot(Future<bool> Function() write) {
    final run = _writeChain.then((_) async {
      try {
        await write();
      } catch (_) {}
    });
    _writeChain = run;
    return run;
  }

  /// 认领一个提醒键：第一次返回 true 并落盘，重复（另一条 SSE
  /// 连接送达、重连重放、重启后重放）返回 false，调用方直接跳过。
  /// 键为空不认领（没有稳定 id 就没法去重，宁可照常提醒）。
  static Future<bool> claimNotification(String key) async {
    if (key.isEmpty) return true;
    await loadUnread();
    // 等落盘数据读回来期间别的调用可能已认领：检查+加入必须
    // 在同一个同步段里做完，中间不能再 await。
    if (!_seen.add(key)) return false;
    _seenOrder.add(key);
    _trimSeen();
    await _persistSeen();
    return true;
  }

  /// 新消息到达：给它所属的聊天 +1。
  /// 正打开看的就是这个聊天时不计（已经看见了）；chatId 为空不计
  /// （归不到具体聊天，宁可不计也不让总数和各行对不上）。
  /// 同一消息 id 只计一次（跨连接、跨重放、跨重启）。
  /// 返回这次有没有真的计上。
  static Future<bool> markUnread(String chatId,
      {String messageId = '', String fallbackKey = ''}) async {
    if (chatId.isEmpty) return false;
    // 已删聊天迟到的消息不计未读：删掉的红点不能自己冒回来。
    if (SessionCache.isDeleted(chatId)) return false;
    final dedup = messageId.isNotEmpty ? messageId : fallbackKey;
    if (dedup.isNotEmpty && !await claimNotification('unread:$dedup')) {
      return false;
    }
    await loadUnread();
    // 正看着这个聊天：不计，但上面已经认领过了，离开后重放
    // 这条已看过的消息也不会再冒红点。会话还没解析出来
    // （_openChatId 为空）时人已经在聊天页里，同样不计——
    // 以前这时照计，红点涨上去又没人清，关掉聊天还挂着。
    if (_chatPageOpen && (_openChatId.isEmpty || _openChatId == chatId)) {
      return false;
    }
    final map = Map<String, int>.of(unreadByChat.value);
    map[chatId] = (map[chatId] ?? 0) + 1;
    _publish(map);
    await _persistUnread();
    return true;
  }

  /// 这条已经亲眼看见了（正打开着聊天时收到、或 SSE 重放的历史）：
  /// 未读和系统通知都认领掉，之后重放/切后台重连都不再提醒。
  static Future<void> markSeen(String messageKey) async {
    if (messageKey.isEmpty) return;
    await claimNotification('unread:$messageKey');
    await claimNotification('show:msg:$messageKey');
  }

  /// 点进看完某个聊天：只清它自己的未读，总数随之扣减并落盘。
  static Future<void> clearUnread(String chatId) async {
    if (chatId.isEmpty) return;
    await loadUnread();
    if (!unreadByChat.value.containsKey(chatId)) return;
    final map = Map<String, int>.of(unreadByChat.value)..remove(chatId);
    _publish(map);
    await _persistUnread();
  }

  /// 聊天页打开（会话 id 还没解析出来时先传空串，只抑制重复提醒）。
  static void chatPageOpened() {
    _chatPageOpen = true;
    _openChatId = '';
  }

  /// 会话解析出来/切到这个聊天：记下正在看哪个，并清掉它的未读。
  static Future<void> setOpenChat(String chatId) async {
    _chatPageOpen = true;
    _openChatId = chatId;
    await clearUnread(chatId);
  }

  /// 离开聊天页。chatId 对不上（已经切到别的聊天）时不误清。
  static void chatPageClosed([String chatId = '']) {
    if (chatId.isNotEmpty && _openChatId.isNotEmpty && _openChatId != chatId) {
      return;
    }
    _chatPageOpen = false;
    _openChatId = '';
  }

  /// 测试隔离：清内存状态（不动落盘文件，模拟重启靠它）。
  @visibleForTesting
  static void debugResetUnread() {
    _chatPageOpen = false;
    _openChatId = '';
    _loadFuture = null;
    _seen.clear();
    _seenOrder.clear();
    _seenWriteQueued = false;
    _writeChain = Zone.root.run(() => Future<void>.value());
    _publish(const {});
  }

  /// 只查权限不弹请求（进设置页用）。
  static Future<bool> check() async {
    try {
      final r = await _ch.invokeMethod<bool>('checkNotifyPermission');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// 跳系统应用设置页（通知权限被拒、系统不再弹窗时用）。
  static Future<void> openAppSettings() async {
    try {
      await _ch.invokeMethod('openAppSettings');
    } catch (_) {}
  }

  static Future<bool> request() async {
    try {
      final r = await _ch.invokeMethod<bool>('requestNotifyPermission');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  /// channel: msg（默认）/ alert（需要你点头）/ remind（生活提醒）
  /// 只负责弹系统通知；未读计数走 [markUnread]，不跟通知开关/勿扰绑在一起
  /// （关了通知提醒，聊天行上的未读数照样要准）。
  ///
  /// [dedupKey] 是这条通知的稳定身份（消息 id / 审批 id）：同一键
  /// 只弹一次，重复送达直接跳过；键还会传给原生派生稳定通知 id，
  /// 就算漏过这里也只原地更新同一条、不叠新条。被通知开关/勿扰
  /// 挡下时也算已提醒：之后重放的是老消息，不该迟到再弹。
  static Future<bool> show(String title, String text,
      {String channel = 'msg', String dedupKey = ''}) async {
    if (dedupKey.isNotEmpty &&
        !await claimNotification('show:$channel:$dedupKey')) {
      return false;
    }
    final p = AppPrefs.I;
    if (channel == 'alert' && !p.notifyAlert) return false;
    if (channel == 'remind' && !p.notifyRemind) return false;
    if (channel == 'msg' && !p.notifyNew) return false;
    if (p.inDnd && (channel == 'msg' || channel == 'remind')) return false;
    try {
      final r = await _ch.invokeMethod<bool>('notify', {
        'title': title,
        'text': text,
        'channel': channel,
        if (dedupKey.isNotEmpty) 'dedupKey': '$channel:$dedupKey',
      });
      return r == true;
    } catch (_) {
      return false;
    }
  }
}

/// 一条新消息事件归哪个聊天：事件/消息自带 sessionId 优先，
/// 没有就归当前绑定的会话（事件流只推绑定会话的消息）。
String unreadChatIdForEvent(Map<String, dynamic> ev, String boundChatId) {
  final fromEv = (ev['sessionId'] ?? '').toString();
  if (fromEv.isNotEmpty) return fromEv;
  final m = ev['message'];
  if (m is Map) {
    final fromMsg = (m['sessionId'] ?? '').toString();
    if (fromMsg.isNotEmpty) return fromMsg;
  }
  return boundChatId;
}

/// 消息事件的去重键：优先消息 id；没有 id 时用聊天+时间+正文拼，
/// 同一条重放拼出来的一样，不同消息（哪怕正文相同）时间不同。
String notifyDedupKeyForMessage(
    Map<dynamic, dynamic> message, String chatId, String text) {
  final id = (message['id'] ?? '').toString();
  if (id.isNotEmpty) return id;
  return '$chatId|${message['time'] ?? ''}|$text';
}
