import 'package:flutter/material.dart';
import 'pages/splash_page.dart';
import 'theme/theme_controller.dart';
import 'theme/tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  ThemeController.I.load();
  runApp(const XiApp());
}

class XiApp extends StatelessWidget {
  const XiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ThemeController.I,
      builder: (_, __) => MaterialApp(
        title: '汐',
        debugShowCheckedModeBanner: false,
        theme: xiTheme(false),
        darkTheme: xiTheme(true),
        themeMode: ThemeController.I.mode,
        home: const SplashPage(),
      ),
    );
  }
}
