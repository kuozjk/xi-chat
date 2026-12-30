import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../xi_paths.dart';
import '../widgets/glass.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const _ch = MethodChannel('xi/audio');
  bool _downloading = false;
  double? _progress;

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _checkUpdate() async {
    try {
      final r = await http.get(
        Uri.parse('https://api.github.com/repos/kuozjk/xi-chat/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));
      if (!mounted) return;
      if (r.statusCode != 200) {
        _snack('还没发布版本，或者网不通');
        return;
      }
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final tag = (j['tag_name'] ?? '').toString();
      final assets = (j['assets'] as List? ?? const []).whereType<Map>().toList();
      final apk = assets
          .where((a) {
            final n = (a['name'] ?? '').toString().toLowerCase();
            return n.endsWith('.apk') && !n.contains('debug');
          })
          .toList();
      final url = apk.isEmpty ? '' : (apk.first['browser_download_url'] ?? '').toString();
      if (!mounted) return;
      final go = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('检查更新'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('当前：0.5.0'),
              const SizedBox(height: 4),
              Text('最新发布：${tag.isEmpty ? '（没有）' : tag}'),
              if (url.isEmpty) ...[
                const SizedBox(height: 8),
                const Text('这个发布没有带 APK', style: TextStyle(fontSize: 12)),
              ] else ...[
                const SizedBox(height: 8),
                const Text('可以直接在 App 里下载安装（第一次要允许“安装未知应用”）。',
                    style: TextStyle(fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
            if (url.isNotEmpty)
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('下载并安装')),
          ],
        ),
      );
      if (go == true) await _downloadAndInstall(url);
    } catch (_) {
      _snack('连不上更新服务');
    }
  }

  Future<void> _downloadAndInstall(String url) async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _progress = 0;
    });
    try {
      final tmp = XiPaths.file('xi-update.apk.part');
      final out = XiPaths.file('xi-update.apk');
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 30));
        final res = await req.close().timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) throw HttpException('下载失败（${res.statusCode}）');
        final total = res.contentLength;
        final sink = tmp.openWrite();
        var got = 0;
        await for (final chunk in res) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0 && mounted) {
            setState(() => _progress = (got / total).clamp(0, 1));
          }
        }
        await sink.close();
        if (await out.exists()) await out.delete();
        await tmp.rename(out.path);
      } finally {
        client.close();
      }
      if (!mounted) return;
      setState(() => _progress = 1);
      try {
        await _ch.invokeMethod('installApk', {'path': out.path});
      } on PlatformException catch (e) {
        _snack(e.message ?? '要先允许“安装未知应用”');
      } catch (e) {
        _snack('打不开安装器：$e');
      }
    } catch (e) {
      _snack('下载没成：$e');
    } finally {
      if (mounted) {
        setState(() {
          _downloading = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final pct = _progress == null ? '' : ' ${(_progress! * 100).round()}%';
    return GlassRoot(child: Scaffold(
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
                const Text('DSH Chat', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('版本 0.5.0', style: TextStyle(fontSize: 12, color: xi.muted)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: TideListTile(
              leading: const TideIconCircle(
                  child: Icon(Icons.system_update_alt, size: 16)),
              title: '检查更新',
              subtitle: _downloading ? '正在下载新版本$pct…' : null,
              trailing: _downloading
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          value: _progress == null || _progress == 0
                              ? null
                              : _progress,
                          strokeWidth: 2.5))
                  : null,
              onTap: _downloading ? null : _checkUpdate,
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
            'DSH Chat 是一款本地聊天客户端，不是微信官方应用。聊天对象的回复由你配置的模型生成，不代表真实人物。',
            style: TextStyle(fontSize: 14, height: 1.6),
          ),
          const SizedBox(height: 18),
          Text('开源协议', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 6),
          const Text('代码计划以 MIT 协议开源（完成后公开）。', style: TextStyle(fontSize: 14, height: 1.6)),
          const SizedBox(height: 10),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: TideListTile(
              leading: const TideIconCircle(
                  child: Icon(Icons.description_outlined, size: 16)),
              title: '开源许可',
              subtitle: '用到的开源组件及许可',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'DSH Chat',
                applicationVersion: '0.5.0',
              ),
            ),
          ),
        ],
      ),
    ));
  }
}
