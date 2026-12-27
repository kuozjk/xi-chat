import 'package:flutter/material.dart';
import '../theme/tokens.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 34,
                  backgroundColor: xi.mine,
                  child: Text('汐', style: TextStyle(fontSize: 30, color: xi.onMine)),
                ),
                const SizedBox(height: 10),
                const Text('汐', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('版本 0.1.0（验证版）', style: TextStyle(fontSize: 12, color: xi.muted)),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('隐私说明', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 6),
          const Text(
            '聊天记录、记忆、文件和设置都存在这台手机上。你发出的内容会发送给你自己配置的模型服务来处理；朗读、语音识别等功能同样走你自己配置的服务。',
            style: TextStyle(fontSize: 14, height: 1.6),
          ),
          const SizedBox(height: 18),
          Text('关于本应用', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 6),
          const Text(
            '这是自用的聊天客户端，不是微信官方应用。', style: TextStyle(fontSize: 14, height: 1.6),
          ),
          const SizedBox(height: 18),
          Text('开源协议', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 6),
          const Text('代码计划以 MIT 协议开源（完成后公开）。', style: TextStyle(fontSize: 14, height: 1.6)),
        ],
      ),
    );
  }
}
