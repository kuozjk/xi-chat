import 'package:flutter/services.dart';
import 'xi_api.dart';
import '../character/character.dart';
import 'local_model_store.dart';

/// 连自带引擎（3083）时自动读暗号登录；别的引擎还是手动输。
class XiAutoLogin {
  static const _ch = MethodChannel('xi/audio');

  static Future<void> ensure() async {
    await XiApi.I.restore();
    if (XiApi.I.loggedIn) { await _afterLogin(); return; }
    if (!XiApi.isLocalEngine) return;
    try {
      final pin = await _ch.invokeMethod<String>('getOwnPin');
      if (pin != null && pin.isNotEmpty) { await XiApi.I.login(pin); await _afterLogin(); }
    } catch (_) {}
  }

  static Future<void> _afterLogin() async {
    try { await LocalModelStore.syncToEngineIfPending(); } catch (_) {}
    try { await CharacterStore.I.applyToEngine(force: true); } catch (_) {}
  }
}
