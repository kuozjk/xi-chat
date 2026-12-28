import 'dart:io';
import 'package:flutter/material.dart';
import '../theme/tokens.dart';
import 'home_page.dart';
import '../xi_paths.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  Future<void> _start(BuildContext context) async {
    try {
      await XiPaths.file('xi_welcome_seen').writeAsString('1');
    } catch (_) {}
    if (!context.mounted) return;
    Navigator.of(context)
        .pushReplacement(MaterialPageRoute(builder: (_) => const HomePage()));
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      backgroundColor: xi.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('欢迎来到汐',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Text('这是体验版，先看看怎么开始：',
                  style: TextStyle(fontSize: 14, color: xi.muted)),
              const SizedBox(height: 22),
              _step(xi, '1', '等汐准备好',
                  '正在自动准备运行环境，第一次可能慢一点；也可以去 设置 → 引擎 看进度。'),
              _step(xi, '2', '登录账号',
                  '设置 → 账号 里登录 DeepSeek 账号。'),
              _step(xi, '3', '开始聊', '消息页点汐就能聊；文字、语音、发图片文件都能用。'),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => _start(context),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 6),
                    child: Text('好，开始吧'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _step(XiPalette xi, String n, String title, String desc) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: xi.soft),
            child: Text(n,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: xi.primary)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(desc, style: TextStyle(fontSize: 13, height: 1.5, color: xi.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
