import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../theme/app_prefs.dart';

/// 本地通知（系统通知栏），走 xi/audio 通道。
class XiNotify {
  static const _ch = MethodChannel('xi/audio');

  /// 聊天页是否在前台（在聊天页里不重复弹通知）。
  static bool chatOpen = false;
  static final ValueNotifier<int> unread = ValueNotifier<int>(0);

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
  static Future<bool> show(String title, String text, {String channel = 'msg'}) async {
    final p = AppPrefs.I;
    if (channel == 'alert' && !p.notifyAlert) return false;
    if (channel == 'remind' && !p.notifyRemind) return false;
    if (channel == 'msg' && !p.notifyNew) return false;
    if (p.inDnd && (channel == 'msg' || channel == 'remind')) return false;
    try {
      final r = await _ch.invokeMethod<bool>(
          'notify', {'title': title, 'text': text, 'channel': channel});
      if (r == true && channel == 'msg' && !chatOpen) {
        unread.value = unread.value + 1;
      }
      return r == true;
    } catch (_) {
      return false;
    }
  }
}
