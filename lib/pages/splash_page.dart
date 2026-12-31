import 'dart:async';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../xi_paths.dart';
import 'home_page.dart';
import 'welcome_page.dart';
import '../widgets/glass.dart';

/// 准备界面：不放启动图/品牌徽章，打开直接看真实准备进度。
class SplashPage extends StatefulWidget {
  const SplashPage({super.key});

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  bool _leaving = false;
  String _status = '正在准备…';
  Timer? _statusTimer;

  @override
  void initState() {
    super.initState();
    // 所有构建类型一致：本机模式一打开就拉起自带引擎并自动登录。
    () async {
      await XiAutoLogin.ensure();
      if (XiApi.isLocalEngine) {
        try {
          await const MethodChannel('xi/audio').invokeMethod('startOwnEngine');
        } catch (_) {}
      }
    }();
    _pollStatus();
    _statusTimer = Timer.periodic(const Duration(seconds: 1), (_) => _pollStatus());
    if (AppPrefs.I.reduceMotion) {
      Future<void>.delayed(Duration.zero, _go);
    } else {
      Future<void>.delayed(const Duration(milliseconds: 1500), _go);
    }
  }

  double? _progress; // null = 还不知道到哪一步，进度条走不确定态，不假装百分比

  Future<void> _pollStatus() async {
    try {
      final t = await XiPaths.file('engine-status.txt').readAsString();
      final lines = t.split('\n');
      final first = lines.first.trim();
      final ts = lines.length > 1 ? int.tryParse(lines[1].trim()) : null;
      // 上次运行留下的旧状态不算这次的进度
      final stale = ts == null ||
          DateTime.now().millisecondsSinceEpoch - ts > 10 * 60 * 1000;
      if (!mounted) return;
      setState(() {
        if (stale) {
          _status = '正在准备…';
          _progress = null;
        } else {
          _status = first.isEmpty ? '正在准备…' : first;
          _progress = _stageProgress(first);
        }
      });
    } catch (_) {}
  }

  /// 按引擎真实状态文案估阶段；认不出的不给假百分比。
  static double? _stageProgress(String s) {
    if (s.contains('已就绪') || s.contains('已启动')) return 1;
    if (s.contains('等待就绪')) return 0.85;
    if (s.contains('正在启动')) return 0.7;
    if (s.contains('铺设') || s.contains('解包') || s.contains('取包') ||
        s.contains('读取所选')) return 0.45;
    if (s.contains('准备')) return 0.2;
    if (s.contains('失败') || s.contains('缺少') || s.contains('已停止')) {
      return 1;
    }
    return null;
  }

  Future<void> _go() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    _statusTimer?.cancel();
    bool seen = false;
    try {
      seen = await XiPaths.file('xi_welcome_seen').exists();
    } catch (_) {}
    if (!mounted) return;
    final next = seen ? const HomePage() : const WelcomePage();
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, __, ___) => next,
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    // 直接准备界面：只有真实状态和进度，没有启动图。
    return GestureDetector(
      onTap: _go,
      behavior: HitTestBehavior.opaque,
      child: GlassRoot(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _status,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: xi.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: 180,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 4,
                          backgroundColor: xi.line.withValues(alpha: 0.6),
                          color: XiBrand.cyanSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
