import 'package:flutter/services.dart';
import 'xi_api.dart';

/// 连自带引擎（3083）时自动读暗号登录；别的引擎还是手动输。
class XiAutoLogin {
  static const _ch = MethodChannel('xi/audio');

  static Future<void> ensure() async {
    await XiApi.I.restore();
    if (XiApi.I.loggedIn) return;
    if (!XiApi.base.contains(':3083')) return;
    try {
      final pin = await _ch.invokeMethod<String>('getOwnPin');
      if (pin != null && pin.isNotEmpty) await XiApi.I.login(pin);
    } catch (_) {}
  }
}
