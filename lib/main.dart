import 'package:flutter/material.dart';
import 'pages/home_page.dart';
import 'theme/tokens.dart';

void main() => runApp(const XiApp());

class XiApp extends StatelessWidget {
  const XiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '汐',
      debugShowCheckedModeBanner: false,
      theme: xiTheme(),
      home: const HomePage(),
    );
  }
}
