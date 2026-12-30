import 'widgets/tr_text.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'character/character.dart';
import 'memory/local_memory.dart';
import 'pages/splash_page.dart';
import 'theme/app_prefs.dart';
import 'theme/theme_controller.dart';
import 'theme/tokens.dart';
import 'xi_paths.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await XiPaths.init();
  await XiPaths.migrate();
  await ThemeController.I.load();
  await AppPrefs.I.load();
  await CharacterStore.I.load();
  await LocalMemoryStore.load();
  runApp(const XiApp());
}

class XiApp extends StatelessWidget {
  const XiApp({super.key});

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
          final scale = AppPrefs.I.simpleMode
              ? (AppPrefs.I.textScale < 1.25 ? 1.25 : AppPrefs.I.textScale)
              : AppPrefs.I.textScale;
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          );
        },
        home: const SplashPage(),
      ),
    );
  }
}
