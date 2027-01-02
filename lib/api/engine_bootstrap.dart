import 'package:flutter/services.dart';

import '../xi_paths.dart';
import 'engine_status.dart';
import 'xi_api.dart';
import 'xi_auto_login.dart';

/// 打开应用先去哪一页。
///
/// [firstEngineStartup] 只在引擎从没真正连上过、且欢迎引导也没完成时出现：
/// 首次把运行环境准备好可能要等一会儿，动画和进度跟引擎真实状态走。
/// 只要引擎真连上过一次（或老用户已经完成过欢迎引导），以后打开直接进
/// 首页/未完成的欢迎页，引擎在后台启动，不再挡在准备界面。
enum InitialRoute { firstEngineStartup, welcome, home }

class EngineBootstrap {
  static const _ch = MethodChannel('xi/audio');
  static const readyOnceFile = 'xi_engine_ready_once';
  static const welcomeSeenFile = 'xi_welcome_seen';

  static InitialRoute routeFor({
    required bool welcomeSeen,
    required bool engineReadyOnce,
  }) {
    if (welcomeSeen) return InitialRoute.home;
    if (engineReadyOnce) return InitialRoute.welcome;
    return InitialRoute.firstEngineStartup;
  }

  /// 读本机标记决定首屏。老用户没有新标记但已完成欢迎引导，说明引擎
  /// 以前已经起来过：补写标记并直接进首页，不让他再看一次准备界面。
  static Future<InitialRoute> resolveInitialRoute() async {
    var welcomeSeen = false;
    var readyOnce = false;
    try {
      final flags = await Future.wait([
        XiPaths.file(welcomeSeenFile).exists(),
        XiPaths.file(readyOnceFile).exists(),
      ]);
      welcomeSeen = flags[0];
      readyOnce = flags[1];
    } catch (_) {}
    if (welcomeSeen && !readyOnce) {
      await markReadyOnce();
      readyOnce = true;
    }
    return routeFor(welcomeSeen: welcomeSeen, engineReadyOnce: readyOnce);
  }

  static Future<bool> welcomeSeen() async {
    try {
      return await XiPaths.file(welcomeSeenFile).exists();
    } catch (_) {
      return false;
    }
  }

  /// 引擎真连上后落标记；之后打开不再进首次准备界面。
  static Future<void> markReadyOnce() async {
    try {
      await XiPaths.writeVerified(
        readyOnceFile,
        DateTime.now().millisecondsSinceEpoch.toString(),
      );
    } catch (_) {}
  }

  static bool _watchingForReady = false;

  /// 首次启动失败时用户先进入离线页：引擎之后在后台真连上，也把
  /// “已启动过”记下来，下次打开不再挡准备界面。
  static void markReadyWhenConnected() {
    if (EngineStatus.I.isConnected) {
      markReadyOnce();
      return;
    }
    if (_watchingForReady) return;
    _watchingForReady = true;
    void listener() {
      if (!EngineStatus.I.isConnected) return;
      EngineStatus.I.removeListener(listener);
      _watchingForReady = false;
      markReadyOnce();
    }

    EngineStatus.I.addListener(listener);
  }

  /// 本机引擎才拉起自带服务；远程引擎不碰本机服务。
  /// 只读回引擎地址就拉服务，不先真登录：登录等引擎答话，
  /// 引擎忙时这一等就把拉服务和后面的自动登录全串行堵住。
  static Future<void> startOwnEngineIfLocal() async {
    try {
      await XiApi.I.restoreBase();
    } catch (_) {}
    if (!XiApi.isLocalEngine) return;
    try {
      await _ch.invokeMethod('startOwnEngine');
    } catch (_) {}
  }

  /// 非首次打开：引擎后台启动并自动登录，界面直接进，不等它。
  /// 登录后同步（人设/钥匙）在后台排队，不占启动这条链。
  static void startInBackground() {
    () async {
      await startOwnEngineIfLocal();
      await XiAutoLogin.ensureConnected();
    }();
  }
}
