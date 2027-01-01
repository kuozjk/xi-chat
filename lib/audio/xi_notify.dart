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
class XiNotify {
  static const _ch = MethodChannel('xi/audio');
  static const _unreadFile = 'xi_unread.json';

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

  /// 已计过未读的消息 id（防同一条消息被两个监听重复计数）。
  static final Set<String> _countedMsgIds = <String>{};

  static int unreadFor(String chatId) => unreadByChat.value[chatId] ?? 0;

  /// 启动时把落盘的未读读回来。重复调用只读一次。
  static Future<void> loadUnread() => _loadFuture ??= _loadUnread();

  static Future<void> _loadUnread() async {
    try {
      final f = XiPaths.file(_unreadFile);
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      final map = <String, int>{};
      j.forEach((k, v) {
        final n = v is num ? v.toInt() : int.tryParse('$v') ?? 0;
        if (k.toString().isNotEmpty && n > 0) map[k.toString()] = n;
      });
      _publish(map);
    } catch (_) {
      // 文件坏了就从 0 开始，不让坏文件把未读功能拖死。
    }
  }

  static void _publish(Map<String, int> map) {
    unreadByChat.value = Map<String, int>.unmodifiable(map);
    unread.value = map.values.fold(0, (a, b) => a + b);
  }

  static Future<void> _persist() async {
    try {
      await XiPaths.writeVerified(_unreadFile, jsonEncode(unreadByChat.value));
    } catch (_) {}
  }

  /// 新消息到达：给它所属的聊天 +1。
  /// 正打开看的就是这个聊天时不计（已经看见了）；chatId 为空不计
  /// （归不到具体聊天，宁可不计也不让总数和各行对不上）。
  /// 返回这次有没有真的计上。
  static Future<bool> markUnread(String chatId, {String messageId = ''}) async {
    if (chatId.isEmpty) return false;
    // 已删聊天迟到的消息不计未读：删掉的红点不能自己冒回来。
    if (SessionCache.isDeleted(chatId)) return false;
    if (_chatPageOpen && _openChatId == chatId) return false;
    if (messageId.isNotEmpty && !_countedMsgIds.add(messageId)) return false;
    if (_countedMsgIds.length > 500) _countedMsgIds.clear();
    await loadUnread();
    // 等落盘数据读回来期间，用户可能已经点进这个聊天了。
    if (_chatPageOpen && _openChatId == chatId) return false;
    final map = Map<String, int>.of(unreadByChat.value);
    map[chatId] = (map[chatId] ?? 0) + 1;
    _publish(map);
    await _persist();
    return true;
  }

  /// 点进看完某个聊天：只清它自己的未读，总数随之扣减并落盘。
  static Future<void> clearUnread(String chatId) async {
    if (chatId.isEmpty) return;
    await loadUnread();
    if (!unreadByChat.value.containsKey(chatId)) return;
    final map = Map<String, int>.of(unreadByChat.value)..remove(chatId);
    _publish(map);
    await _persist();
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
    _countedMsgIds.clear();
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
  static Future<bool> show(String title, String text,
      {String channel = 'msg'}) async {
    final p = AppPrefs.I;
    if (channel == 'alert' && !p.notifyAlert) return false;
    if (channel == 'remind' && !p.notifyRemind) return false;
    if (channel == 'msg' && !p.notifyNew) return false;
    if (p.inDnd && (channel == 'msg' || channel == 'remind')) return false;
    try {
      final r = await _ch.invokeMethod<bool>(
          'notify', {'title': title, 'text': text, 'channel': channel});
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
