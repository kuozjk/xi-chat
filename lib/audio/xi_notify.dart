import 'package:flutter/services.dart';

/// 本地通知（系统通知栏），走 xi/audio 通道。
class XiNotify {
  static const _ch = MethodChannel('xi/audio');

  static Future<bool> request() async {
    try {
      final r = await _ch.invokeMethod<bool>('requestNotifyPermission');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> show(String title, String text) async {
    try {
      final r = await _ch.invokeMethod<bool>('notify', {'title': title, 'text': text});
      return r == true;
    } catch (_) {
      return false;
    }
  }
}
