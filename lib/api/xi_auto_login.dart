import 'package:flutter/services.dart';
import 'xi_api.dart';
import 'engine_status.dart';
import '../character/character.dart';
import '../xi_paths.dart';
import 'local_model_store.dart';
import 'secure_config_error.dart';

/// 连自带引擎（3083）时自动读暗号登录；别的引擎还是手动输。
///
/// 并发合并（single-flight）：以前每页进门各跑一份 ensure，
/// 并发 restore/登录互相清 cookie，一页连上另一页就离线。
/// 现在同一时刻只跑一份，所有页面等同一份结果，状态只认
/// [EngineStatus] 这一份。
class XiAutoLogin {
  static const _ch = MethodChannel('xi/audio');

  /// 最近一次读引擎 PIN 时撞上的加密配置损坏说明（空 = 没事）。
  /// 显给用户走两条路：登录没成时写进 EngineStatus 离线原因；
  /// 靠存下的暗号登上了，KeyStatus 读模型钥匙时也会撞上同一份
  /// 坏配置并在横幅上明说，不静默。
  static String secureConfigErrorText = '';

  static Future<void>? _inFlight;
  static String? _inFlightBase;

  static Future<void> ensure() {
    // 换了引擎地址，旧地址那份 ensure 不算数：它可能永远等不到结果，
    // 占着 single-flight 会让新地址的登录永远不跑、重试也没用。
    if (_inFlight != null && _inFlightBase != XiApi.base) {
      _inFlight = null;
      _inFlightBase = null;
    }
    if (_inFlight == null) {
      _inFlightBase = XiApi.base;
      late final Future<void> f;
      f = _ensure().whenComplete(() {
        if (identical(_inFlight, f)) {
          _inFlight = null;
          _inFlightBase = null;
        }
      });
      _inFlight = f;
    }
    return _inFlight!;
  }

  static Future<void> _ensure() async {
    final wasConnected = EngineStatus.I.isConnected;
    await XiApi.I.restore();
    if (XiApi.I.loggedIn && EngineStatus.I.isConnected) {
      await _afterLogin(forcePersona: false);
      return;
    }
    if (XiApi.I.loggedIn && EngineStatus.I.isChecking) {
      // 有 cookie 但还没确认过真假（冷启动）：拿一次轻请求验真，
      // 成功由 XiApi 把状态定成已连接；401 会清 cookie 落到下面重登。
      try {
        await XiApi.I.sessionInfo();
        await _afterLogin(forcePersona: !wasConnected);
        return;
      } catch (_) {
        if (XiApi.I.loggedIn) return; // 连不上：状态已是离线，等下次重试
      }
    }
    // 没登录，或 cookie 已失效（离线）：重新登录。
    var ok = false;
    if (XiApi.isLocalEngine) {
      try {
        final pin = await _ch.invokeMethod<String>('getOwnPin');
        secureConfigErrorText = '';
        if (pin != null && pin.isNotEmpty) ok = await XiApi.I.login(pin);
      } on PlatformException catch (e) {
        // 加密配置读坏：记下来显给用户，不吞成「没设过 PIN」
        if (isSecureConfigError(e)) {
          secureConfigErrorText = secureConfigError(e, '引擎暗号').message;
        }
      } catch (_) {}
    }
    if (!ok) ok = await XiApi.I.loginWithStoredPin();
    if (ok) {
      await _afterLogin(forcePersona: true);
    } else if (EngineStatus.I.isChecking || secureConfigErrorText.isNotEmpty) {
      // 谁都没确认过且登录没成：定性为离线，各页统一显示本机数据，
      // 不停在「确认中」假装还在连。加密配置读坏时原因优先明说。
      EngineStatus.I.reportOffline(secureConfigErrorText.isNotEmpty
          ? secureConfigErrorText
          : XiApi.I.lastError ??
              (XiApi.isLocalEngine ? '本机引擎还没准备好' : '还没登录，或暗号不对'));
    }
  }

  static Future<void> _afterLogin({required bool forcePersona}) async {
    try {
      final f = XiPaths.file('xi_pending_permission');
      if (await f.exists()) {
        final perm = (await f.readAsString()).trim();
        if (perm.isNotEmpty) {
          await XiApi.I.setPermission(perm);
          await f.delete();
        }
      }
    } catch (_) {}
    try {
      await LocalModelStore.syncToEngineIfPending();
    } catch (_) {}
    try {
      await CharacterStore.I.applyToEngine(force: forcePersona);
    } catch (_) {}
  }
}
