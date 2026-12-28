import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  Future<void> _checkUpdate(BuildContext context) async {
    try {
      final r = await http.get(
        Uri.parse('https://api.github.com/repos/kuozjk/xi-chat/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));
      if (!context.mounted) return;
      if (r.statusCode != 200) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('还没发布版本，或者网不通')));
        return;
      }
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final tag = (j['tag_name'] ?? '').toString();
      final assets = (j['assets'] as List? ?? const []).whereType<Map>().toList();
      final apk = assets.where((a) => (a['name'] ?? '').toString().endsWith('.apk')).toList();
      final url = apk.isEmpty ? '' : (apk.first['browser_download_url'] ?? '').toString();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('检查更新'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前：0.3.0'),
              const SizedBox(height: 4),
              Text('最新发布：${tag.isEmpty ? '（没有）' : tag}'),
              if (url.isNotEmpty) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    XiAudio.openUrl(url);
                  },
                  child: const Text('去下载新版本'),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('好')),
          ],
        ),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('连不上更新服务')));
      }
    }
  }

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
                Text('版本 0.3.0（验证版）', style: TextStyle(fontSize: 12, color: xi.muted)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            elevation: 0,
            color: xi.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: xi.line, width: 0.6)),
            child: ListTile(
              leading: Icon(Icons.system_update_alt, color: xi.primary),
              title: const Text('检查更新'),
              onTap: () => _checkUpdate(context),
            ),
          ),
          const SizedBox(height: 20),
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
            '这是自用的聊天客户端，不是微信官方应用。汐的回复由 AI 生成，不代表真实人物。',
            style: TextStyle(fontSize: 14, height: 1.6),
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
