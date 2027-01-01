import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../app_version.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/tide_x_badge.dart';
import '../xi_paths.dart';
import '../audio/xi_audio.dart';
import '../widgets/glass.dart';

/// 检查更新结果弹窗：返回 true = 下载并安装。
/// 版本比较：tag 形如 v0.5.1 / 0.5.1+208；比当前新才 true，解析不了返回 false。
bool isNewerVersion(String tag, [String current = kAppVersion]) {
  List<int> parse(String v) {
    final m = RegExp(r'(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?').firstMatch(v);
    if (m == null) return const [];
    return [
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.tryParse(m.group(4) ?? '') ?? 0,
    ];
  }

  final a = parse(tag);
  final b = parse(current);
  if (a.isEmpty || b.isEmpty) return false;
  for (var i = 0; i < 4; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

Future<bool?> showUpdateDialog(BuildContext context,
    {required String tag, required String url}) {
  final newer = isNewerVersion(tag);
  final xi = context.xi;
  return showGlassDialog<bool>(
    context: context,
    builder: (ctx) => XiDialog(
      icon: Icons.system_update_alt_rounded,
      title: const Text('检查更新'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Text('当前版本'),
            const Spacer(),
            TideCapsuleTag(kAppVersion),
          ]),
          const SizedBox(height: XiSpace.sm),
          Row(children: [
            const Text('最新发布'),
            const Spacer(),
            TideCapsuleTag(tag.isEmpty ? '（没有）' : tag, filled: url.isNotEmpty),
          ]),
          const SizedBox(height: XiSpace.md),
          Text(
            !newer
                ? '已经是最新版了，不用更新。'
                : url.isEmpty
                    ? '有新版，但这个发布没有带安装包，先不用更新。'
                    : '可以直接在 App 里下载安装，第一次要允许“安装未知应用”。',
            style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted, height: 1.55),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
        if (newer && url.isNotEmpty)
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('下载并安装')),
      ],
    ),
  );
}

class AboutPage extends StatefulWidget {
  const AboutPage({super.key});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const _ch = MethodChannel('xi/audio');
  bool _checking = false;
  bool _downloading = false;
  double? _progress;

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _checkUpdate() async {
    if (_checking || _downloading) return;
    setState(() => _checking = true);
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
      final apk = assets.where((a) {
        final n = (a['name'] ?? '').toString().toLowerCase();
        return n.endsWith('.apk') && !n.contains('debug');
      }).toList();
      final url = apk.isEmpty ? '' : (apk.first['browser_download_url'] ?? '').toString();
      if (!mounted) return;
      final go = await showUpdateDialog(context, tag: tag, url: url);
      if (go == true) await _downloadAndInstall(url);
    } catch (_) {
      _snack('连不上更新服务，检查网络再试');
    } finally {
      if (mounted) setState(() => _checking = false);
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
      } catch (_) {
        _snack('打不开安装器，稍后再试');
      }
    } catch (_) {
      _snack('下载没成，检查网络再试');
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
    final busy = _checking || _downloading;
    final pct = _progress == null ? '' : ' ${(_progress! * 100).round()}%';
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.lg, XiSpace.page, XiSpace.xxl),
        children: [
          Center(
            child: Column(
              children: [
                const TideXBadge(size: 88),
                const SizedBox(height: XiSpace.lg),
                Text('XiCore',
                    style: TextStyle(
                        fontSize: XiType.pageTitle,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: xi.text)),
                const SizedBox(height: XiSpace.sm),
                const TideCapsuleTag('版本 $kAppVersion'),
                const SizedBox(height: XiSpace.md),
                Text(
                  XiBrand.intro,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: XiType.bodySmall, color: xi.muted, height: 1.55),
                ),
              ],
            ),
          ),
          const SizedBox(height: XiSpace.xxl),
          TideCard(
            padding: const EdgeInsets.symmetric(
                horizontal: XiSpace.lg, vertical: XiSpace.md),
            child: Row(
              children: [
                const TideIconCircle(
                    child: Icon(Icons.system_update_alt_rounded,
                        size: XiIconSize.sm)),
                const SizedBox(width: XiSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('检查更新',
                          style: TextStyle(
                              fontSize: XiType.body,
                              fontWeight: FontWeight.w600,
                              color: xi.text)),
                      const SizedBox(height: 2),
                      Text(
                        _downloading
                            ? '正在下载新版本$pct…'
                            : _checking
                                ? '正在检查…'
                                : '当前 $kAppVersion，看看有没有新版',
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: XiSpace.sm),
                if (busy)
                  SizedBox(
                    width: XiIconSize.xl,
                    height: XiIconSize.xl,
                    child: CircularProgressIndicator(
                        value: _downloading &&
                                _progress != null &&
                                _progress != 0
                            ? _progress
                            : null,
                        strokeWidth: 2.5,
                        color: xi.primary),
                  )
                else
                  TidePillButton(
                      label: '检查', small: true, onTap: _checkUpdate),
              ],
            ),
          ),
          const SizedBox(height: XiSpace.lg),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      XiSpace.lg, XiSpace.md, XiSpace.lg, XiSpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const TideIconCircle(
                            child: Icon(Icons.lock_outline_rounded,
                                size: XiIconSize.sm)),
                        const SizedBox(width: XiSpace.md),
                        Text('隐私说明',
                            style: TextStyle(
                                fontSize: XiType.body,
                                fontWeight: FontWeight.w600,
                                color: xi.text)),
                      ]),
                      const SizedBox(height: XiSpace.sm),
                      Text(
                        '聊天记录、记忆、文件和设置都存在这台手机上。你发出的内容会发送给你自己配置的模型服务来处理；朗读、语音识别等功能同样走你自己配置的服务。',
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            color: xi.muted,
                            height: 1.6),
                      ),
                      const SizedBox(height: XiSpace.sm),
                      GestureDetector(
                        onTap: () => XiAudio.openUrl(
                            'https://github.com/kuozjk/xi-chat/blob/main/docs/privacy.md'),
                        child: Text('查看完整隐私说明（2027-01-01 生效 · 适用 1.0.0）',
                            style: TextStyle(
                                fontSize: XiType.bodySmall,
                                color: xi.accent,
                                decoration: TextDecoration.underline)),
                      ),
                    ],
                  ),
                ),
                Divider(
                    height: 1,
                    indent: XiSpace.lg,
                    endIndent: XiSpace.lg,
                    color: xi.line),
                TideListTile(
                  leading: const TideIconCircle(
                      child: Icon(Icons.description_outlined,
                          size: XiIconSize.sm)),
                  title: '开源许可',
                  subtitle: '代码计划以 MIT 协议开源 · 用到的开源组件',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const XiLicensePage())),
                ),
              ],
            ),
          ),
        ],
      ),
    ));
  }
}

/// 开源许可子页：深色玻璃列表，点开看全文（替代原生 LicensePage 白页）。
class XiLicensePage extends StatelessWidget {
  /// 测试注入；为空时从 LicenseRegistry 读取。
  final List<({String title, String body})>? entries;
  const XiLicensePage({super.key, this.entries});

  Future<List<({String title, String body})>> _load() async {
    if (entries != null) return entries!;
    final grouped = <String, StringBuffer>{};
    await for (final e in LicenseRegistry.licenses) {
      final key = e.packages.join('、');
      final buf = grouped.putIfAbsent(key, StringBuffer.new);
      for (final p in e.paragraphs) {
        buf.writeln(p.text);
        buf.writeln();
      }
    }
    final list = grouped.entries
        .map((e) => (title: e.key, body: e.value.toString().trim()))
        .toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('开源许可')),
      body: FutureBuilder<List<({String title, String body})>>(
        future: _load(),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(
                child: CircularProgressIndicator(color: xi.primary));
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return Center(
              child: Text('没有读到许可信息',
                  style: TextStyle(fontSize: XiType.body, color: xi.muted)),
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                XiSpace.page, XiSpace.lg, XiSpace.page, XiSpace.xxl),
            children: [
              Text('XiCore $kAppVersion 用到的开源组件',
                  style:
                      TextStyle(fontSize: XiType.bodySmall, color: xi.muted)),
              const SizedBox(height: XiSpace.md),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
                child: Column(
                  children: [
                    for (var i = 0; i < list.length; i++) ...[
                      if (i > 0)
                        Divider(
                            height: 1,
                            indent: XiSpace.lg,
                            endIndent: XiSpace.lg,
                            color: xi.line),
                      TideListTile(
                        leading: const TideIconCircle(
                            child: Icon(Icons.description_outlined,
                                size: XiIconSize.sm)),
                        title: list[i].title,
                        onTap: () => showGlassDialog<void>(
                          context: context,
                          builder: (ctx) => XiDialog(
                            icon: Icons.description_outlined,
                            title: Text(list[i].title),
                            content: Text(list[i].body,
                                style: TextStyle(
                                    fontSize: XiType.bodySmall,
                                    color: xi.muted,
                                    height: 1.55)),
                            actions: [
                              FilledButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('知道了')),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ));
  }
}
