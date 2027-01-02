import 'dart:async';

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

  /// 登录后同步（待办权限/本机钥匙/人设推送）的串行链。
  /// 同步在后台排队跑，不堵「连上了没有」这个答案：以前 ensure
  /// 把同步也等完才返回，引擎明明已连上，首次准备界面和账号页
  /// 还堵在人设/钥匙同步的串行请求后面，启动慢、第一下点
  /// DeepSeek 登录像没反应。需要同步真落地的调用方用 [ensure]，
  /// 只关心连没连上的用 [ensureConnected]。
  // 链固定 root zone：调用方 zone 不泵送时同步也能跑完，
  // 不会堵住后面等 ensure 的人（同角色落盘链的教训）。
  static Future<void> _afterLoginChain =
      Zone.root.run(() => Future<void>.value());

  static void _afterLoginInBackground({required bool forcePersona}) {
    Zone.root.run(() {
      _afterLoginChain = _afterLoginChain.then(
        (_) => _afterLogin(forcePersona: forcePersona),
        onError: (_) => _afterLogin(forcePersona: forcePersona),
      );
    });
  }

  /// 等登录和登录后同步都做完（发消息、欢迎页完成等真依赖同步的路）。
  static Future<void> ensure() async {
    await ensureConnected();
    await _afterLoginChain;
  }

  /// 只等「连没连上」定性，登录后同步转后台排队（启动、账号页）。
  static Future<void> ensureConnected() {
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
      _afterLoginInBackground(forcePersona: false);
      return;
    }
    if (XiApi.I.loggedIn && EngineStatus.I.isChecking) {
      // 有 cookie 但还没确认过真假（冷启动）：拿一次轻请求验真，
      // 成功由 XiApi 把状态定成已连接；401 会清 cookie 落到下面重登。
      try {
        await XiApi.I.sessionInfo();
        _afterLoginInBackground(forcePersona: !wasConnected);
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
      _afterLoginInBackground(forcePersona: true);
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
