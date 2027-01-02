import 'package:flutter/material.dart';
import '../theme/tokens.dart';

/// 全应用唯一 logo：用户确认的 A-玻璃潮汐优化版。
/// 关于页、启动画面、欢迎页、首页与桌面图标同源；[t]/[phase]/[breathe]
/// 只做入场与呼吸动效，不再另画一套几何，避免各处 logo 不一致。
class TideXBadge extends StatelessWidget {
  final double size;
  final double t;
  final double phase;
  final double breathe;

  const TideXBadge({
    super.key,
    this.size = 88,
    this.t = 1,
    this.phase = 0,
    this.breathe = 0.5,
  });

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.22;
    final scale = (0.96 + 0.04 * t) * (1 + 0.012 * (breathe - 0.5));
    return ExcludeSemantics(
      child: Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: scale,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                  color: XiBrand.cyan.withValues(alpha: 0.28 + 0.18 * breathe),
                  width: 0.8),
              boxShadow: [
                BoxShadow(
                  color: XiBrand.cyan.withValues(alpha: 0.12 + 0.14 * breathe),
                  blurRadius: size * (0.27 + 0.16 * breathe),
                  offset: Offset(0, size * 0.09),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Image.asset(
                'assets/logo/xicore-icon.png',
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
