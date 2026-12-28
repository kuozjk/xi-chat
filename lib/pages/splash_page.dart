import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import 'home_page.dart';
import 'welcome_page.dart';
import '../xi_paths.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    if (XiApi.isRelease) {
      // 发布版（自带引擎）：一打开就把自带引擎拉起来
      try {
        const MethodChannel('xi/audio').invokeMethod('startOwnEngine');
      } catch (_) {}
    }
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();
    _fade = CurvedAnimation(parent: _c, curve: Curves.easeOut);
    _scale = Tween<double>(begin: 0.85, end: 1).animate(
        CurvedAnimation(parent: _c, curve: Curves.easeOutBack));
    if (AppPrefs.I.reduceMotion) {
      Future<void>.delayed(Duration.zero, _go);
    } else {
      Future<void>.delayed(const Duration(milliseconds: 1400), _go);
    }
  }

  Future<void> _go() async {
    if (!mounted) return;
    bool seen = false;
    try {
      seen = await XiPaths.file('xi_welcome_seen').exists();
    } catch (_) {}
    if (!mounted) return;
    final next = seen ? const HomePage() : const WelcomePage();
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, __, ___) => next,
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GestureDetector(
      onTap: _go,
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        backgroundColor: xi.bg,
        body: Center(
          child: FadeTransition(
            opacity: _fade,
            child: ScaleTransition(
              scale: _scale,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: xi.soft,
                      border: Border.all(color: xi.accent.withValues(alpha: 0.4), width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text('汐',
                        style: TextStyle(
                            fontSize: 46, fontWeight: FontWeight.w700, color: xi.primary)),
                  ),
                  const SizedBox(height: 18),
                  Text('正在赶来…', style: TextStyle(fontSize: 13, color: xi.muted)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
