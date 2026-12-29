import 'package:flutter/material.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 字号与动效：从设置里拆出来的小页，样式与外观页一致。
class TextMotionPage extends StatelessWidget {
  const TextMotionPage({super.key});

  Widget _chip(BuildContext context, String label, bool selected, VoidCallback onTap) {
    final xi = context.xi;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          gradient: selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? Colors.white : xi.text)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: return Scaffold(
      appBar: AppBar(title: const Text('字号与动效')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TideSectionTitle('对话字号', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
            TideCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      _chip(context, '标准', (AppPrefs.I.textScale - 1.0).abs() < 0.01,
                          () => AppPrefs.I.setTextScale(1.0)),
                      _chip(context, '大', (AppPrefs.I.textScale - 1.15).abs() < 0.01,
                          () => AppPrefs.I.setTextScale(1.15)),
                      _chip(context, '特大', (AppPrefs.I.textScale - 1.3).abs() < 0.01,
                          () => AppPrefs.I.setTextScale(1.3)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('字号用在聊天气泡上',
                      style: TextStyle(fontSize: 11, color: xi.muted)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TideSectionTitle('动效', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: SwitchListTile(
                title: const Text('减少动画'),
                subtitle: const Text('启动不等、长回复不分条慢慢出'),
                value: AppPrefs.I.reduceMotion,
                onChanged: (v) => AppPrefs.I.setReduceMotion(v),
              ),
            ),
          ],
        ),
      ),
    ));
  }
}
