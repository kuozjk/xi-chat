import 'widgets/tr_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'api/engine_bootstrap.dart';
import 'audio/xi_audio.dart';
import 'character/character.dart';
import 'memory/local_memory.dart';
import 'pages/home_page.dart';
import 'pages/splash_page.dart';
import 'pages/welcome_page.dart';
import 'theme/app_prefs.dart';
import 'theme/theme_controller.dart';
import 'theme/tokens.dart';
import 'widgets/blind_read.dart';
import 'xi_paths.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 真机上偶发构建异常时别闪红错页：换成深色统一提示，错误仍进日志。
  ErrorWidget.builder = (details) => const Material(
        color: Color(0xFF071826),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('这一块刚才没显示好，返回再进来就好',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFBFEFFF), fontSize: 14)),
          ),
        ),
      );
  await XiPaths.init();
  await XiPaths.migrate();
  // 本机数据互不依赖，并行读，别串行等磁盘才出第一帧。
  // 首屏路由也在这里定：引擎真连上过一次后直接进首页，不闪准备界面。
  late final InitialRoute initialRoute;
  await Future.wait([
    ThemeController.I.load(),
    AppPrefs.I.load(),
    CharacterStore.I.load(),
    LocalMemoryStore.load(),
    EngineBootstrap.resolveInitialRoute().then((r) => initialRoute = r),
  ]);
  runApp(XiApp(initialRoute: initialRoute));
  // 非首次打开不等引擎：后台拉起并自动登录，首页先显示本机内容。
  if (initialRoute != InitialRoute.firstEngineStartup) {
    EngineBootstrap.startInBackground();
    // 启动叮当：界面出来后轻响一声（首次启动在准备页就绪时响，
    // 见 SplashPage._finishConnected，不在这里重复）。
    Future<void>.delayed(
        const Duration(milliseconds: 600), () => XiAudio.playEffect('start'));
  }
  // 采集开关同步给原生：通知摘要/手机操控关着时原生不采集，
  // 重启或升级后也以 App 里开关为准，不靠进生活助手页才对齐。
  // 放到首帧之后，不挡启动。
  () async {
    try {
      const ch = MethodChannel('xi/audio');
      await ch.invokeMethod('setNotifyDigest', {'on': AppPrefs.I.notifyDigest});
      await ch.invokeMethod('setPhoneControl', {'on': AppPrefs.I.phoneControl});
      await ch.invokeMethod(
          'setPhoneBlocklist', {'list': AppPrefs.I.sensitiveApps});
    } catch (_) {}
  }();
}

/// 有效字号倍率：应用内倍率为主，系统倍率只做有限修正。
/// 以前系统×应用直接相乘，系统字号调大（或厂商默认偏大）时
/// 没开简单模式字也突然变很大。现系统修正封顶 ±15%，
/// 简单/盲人模式保底 1.25 且不压系统大字。
/// 下限保底 0.9：系统小字 × 旧版应用小档位曾叠到 0.765，
/// 11px 辅助字只剩 8px 多，胶囊/列表行里挤成一团看不清。
double xiEffectiveTextScale({
  required double system,
  required double app,
  required bool bigMode,
}) {
  final sys = system > 0 ? system : 1.0;
  var scale = app * sys.clamp(0.85, 1.15);
  if (scale < 0.9) scale = 0.9;
  if (bigMode && scale < 1.25) scale = 1.25;
  if (bigMode && sys > scale) scale = sys;
  return scale;
}

class XiApp extends StatelessWidget {
  const XiApp({
    super.key,
    this.initialRoute = InitialRoute.firstEngineStartup,
  });

  final InitialRoute initialRoute;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([ThemeController.I, AppPrefs.I]),
      builder: (_, __) => MaterialApp(
        title: 'XiCore',
        debugShowCheckedModeBanner: false,
        theme: xiTheme(false),
        darkTheme: xiTheme(true),
        themeMode: ThemeController.I.mode,
        locale: AppPrefs.I.language == 'en'
            ? const Locale('en')
            : (AppPrefs.I.language == 'zh_TW'
                ? const Locale('zh', 'TW')
                : const Locale('zh', 'CN')),
        supportedLocales: const [
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
          Locale('en'),
        ],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          // 系统字号有限修正：直接相乘会让没开简单模式也突然大字。
          // 简单/盲人模式再保底一档（只往大保，不把系统大字压小）。
          final scale = xiEffectiveTextScale(
            system: mq.textScaler.scale(1),
            app: AppPrefs.I.textScale,
            bigMode: AppPrefs.I.simpleMode || AppPrefs.I.blindMode,
          );
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(scale)),
            child: BlindReadOverlay(child: child!),
          );
        },
        home: switch (initialRoute) {
          InitialRoute.firstEngineStartup => const SplashPage(),
          InitialRoute.welcome => const WelcomePage(),
          InitialRoute.home => const HomePage(),
        },
      ),
    );
  }
}
