import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import '../design/xicore_design.dart';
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

/// 当前构建号。kAppVersion 只写到 x.y.z，构建号在 pubspec 的
/// version: x.y.z+构建号 里；原生层没有读 versionCode 的接口，
/// 这里与 pubspec 同步维护（改 pubspec 构建号时一起改这里），
/// 否则同版本热修复（只涨构建号）会被误判成「已是最新」。
const kAppBuild = 209;

/// 带构建号的当前版本，更新比较一律用它。
String get kAppVersionFull =>
    kAppVersion.contains('+') ? kAppVersion : '$kAppVersion+$kAppBuild';

List<int> _parseVersion(String v) {
  final m = RegExp(r'(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?').firstMatch(v);
  if (m == null) return const [];
  return [
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
    int.tryParse(m.group(4) ?? '') ?? 0,
  ];
}

/// 版本比较（含构建号）：tag 形如 v0.5.1 / 0.5.1+209；
/// 比当前新才 true，解析不了返回 false。
bool isNewerVersion(String tag, [String? current]) {
  final a = _parseVersion(tag);
  final b = _parseVersion(current ?? kAppVersionFull);
  if (a.isEmpty || b.isEmpty) return false;
  for (var i = 0; i < 4; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// x.y.z 明确比当前旧（如当前 1.0.0、测试通道标题还写着
/// 0.5.0+207）。只比 x.y.z 不比构建号：同版本构建号滞后
/// 可能是标题没跟上资产，仍走热修复判断；跨版本更低则
/// 一律不提醒、不显示成「最新发布」，免得让人降级装回去。
bool isOlderReleaseVersion(String v, [String? current]) {
  final a = _parseVersion(v);
  final b = _parseVersion(current ?? kAppVersionFull);
  if (a.isEmpty || b.isEmpty) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// 一次发布里能拿到的更新信息（正式发布或测试通道 ci-latest）。
class UpdateInfo {
  /// 发布标签（正式版是版本号标签，测试通道是 ci-latest）。
  final String tag;

  /// 从标签/标题/说明里解析出的版本号（含构建号），解析不到为空。
  final String version;

  /// 安装包直链；没有安装包时为空。
  final String url;

  /// 安装包文件名（如 app-release.apk / app-debug.apk）。
  final String assetName;

  /// true = 测试包（debug 包或测试通道），界面必须明说，不冒充正式版。
  final bool isTestPackage;

  /// true = 来自测试通道 ci-latest 兜底（正式发布查不到时）。
  final bool fromTestChannel;

  /// 安装包发布时间（资产更新时间优先，正式发布退回发布时间）。
  final DateTime? publishedAt;

  /// 发布说明原文（可能为空）；界面清理后展示「这次更新了什么」。
  final String notes;

  const UpdateInfo({
    required this.tag,
    required this.version,
    required this.url,
    required this.assetName,
    required this.isTestPackage,
    required this.fromTestChannel,
    required this.publishedAt,
    this.notes = '',
  });

  String get packageLabel => isTestPackage ? '测试包' : '正式包';
  String get sourceLabel => fromTestChannel ? '测试通道' : '正式发布';
}

/// 解析 GitHub release JSON。选包规则：正式包（非 debug 的 .apk）
/// 优先，只有测试包时就用测试包但如实标注，不再假装「没有安装包」。
UpdateInfo parseRelease(Map<String, dynamic> j,
    {required bool fromTestChannel}) {
  final tag = (j['tag_name'] ?? '').toString();
  final assets = (j['assets'] as List? ?? const []).whereType<Map>().toList();
  final apks = assets.where((a) {
    final n = (a['name'] ?? '').toString().toLowerCase();
    return n.endsWith('.apk');
  }).toList();
  Map? pick;
  for (final a in apks) {
    if (!(a['name'] ?? '').toString().toLowerCase().contains('debug')) {
      pick = a;
      break;
    }
  }
  pick ??= apks.isEmpty ? null : apks.first;
  final assetName = (pick?['name'] ?? '').toString();
  // 版本号：标签带版本用标签；ci-latest 标签没版本，从标题/说明里找。
  var version = '';
  for (final src in [
    tag,
    (j['name'] ?? '').toString(),
    (j['body'] ?? '').toString()
  ]) {
    final m = RegExp(r'(\d+\.\d+\.\d+(?:\+\d+)?)').firstMatch(src);
    if (m == null) continue;
    // 带构建号的版本优先（标签常只有 x.y.z，标题里才有 +构建号）
    if (version.isEmpty || m.group(1)!.contains('+')) {
      version = m.group(1)!;
    }
    if (version.contains('+')) break;
  }
  DateTime? at;
  for (final src in [pick?['updated_at'], j['published_at'], j['created_at']]) {
    at = DateTime.tryParse((src ?? '').toString());
    if (at != null) break;
  }
  return UpdateInfo(
    tag: tag,
    version: version,
    url: (pick?['browser_download_url'] ?? '').toString(),
    assetName: assetName,
    isTestPackage: fromTestChannel ||
        j['prerelease'] == true ||
        assetName.toLowerCase().contains('debug'),
    fromTestChannel: fromTestChannel,
    publishedAt: at,
    notes: (j['body'] ?? '').toString(),
  );
}

enum UpdateVerdict {
  /// 已是最新（含已提醒过这一包的同版本包）。
  upToDate,

  /// 版本号/构建号比当前新。
  newerVersion,

  /// 版本号没涨（或测试通道标题版本滞后），但安装包发布时间
  /// 比上次见到的新，可能是同版本热修复；只提醒一次。
  possibleHotfix,

  /// 有发布但没带安装包。
  noPackage,
}

/// 更新判断：先比版本+构建号；同版本再比安装包发布时间与
/// [seenPublishedAt]（上次提醒/下载过的那一包的时间）。
/// 没记录过时同版本包提醒一次（可能是热修复），点过「算了」
/// 或下载过就记下时间，同一包不再 nag。
UpdateVerdict judgeUpdate(UpdateInfo info,
    {String? current, DateTime? seenPublishedAt}) {
  if (info.url.isEmpty) {
    return isNewerVersion(info.version, current)
        ? UpdateVerdict.noPackage
        : UpdateVerdict.upToDate;
  }
  if (isNewerVersion(info.version, current)) {
    return UpdateVerdict.newerVersion;
  }
  // x.y.z 比当前还低：测试通道标题常年滞后（ci 只覆盖资产、
  // 不改标题，标题可能还停在 0.5.0+207），资产时间再新也不
  // 当热修复提醒——那等于让人降级。等标题/正式发布跟上再说。
  if (isOlderReleaseVersion(info.version, current)) {
    return UpdateVerdict.upToDate;
  }
  // 版本没涨：正式发布不做降级提醒；测试通道标题版本可能滞后于
  // 实际包（ci 只覆盖资产不改标题），按发布时间判断热修复。
  final parsed = _parseVersion(info.version);
  final cur = _parseVersion(current ?? kAppVersionFull);
  final sameVersion = parsed.isNotEmpty &&
      cur.isNotEmpty &&
      parsed[0] == cur[0] &&
      parsed[1] == cur[1] &&
      parsed[2] == cur[2] &&
      (parsed[3] == 0 || parsed[3] >= cur[3]);
  if (!sameVersion && !info.fromTestChannel) return UpdateVerdict.upToDate;
  final at = info.publishedAt;
  if (at == null) return UpdateVerdict.upToDate;
  if (seenPublishedAt != null && !at.isAfter(seenPublishedAt)) {
    return UpdateVerdict.upToDate;
  }
  return UpdateVerdict.possibleHotfix;
}

/// 发布说明清理成能看的几行：去掉 markdown 记号和只有版本号的行，
/// 最多 6 行；清理完为空返回空，界面就不显示这一段。
String cleanReleaseNotes(String raw) {
  final lines = <String>[];
  for (var line in raw.split('\n')) {
    line = line
        .replaceAll(RegExp(r'^[#>*\-\s]+'), '')
        .replaceAll('**', '')
        .replaceAll('`', '')
        .trim();
    if (line.isEmpty) continue;
    if (RegExp(r'^(v?\d+\.\d+\.\d+(\+\d+)?|ci-latest)$').hasMatch(line)) {
      continue;
    }
    lines.add(line);
    if (lines.length >= 6) break;
  }
  return lines.join('\n');
}

String _fmtDate(DateTime? at) {
  if (at == null) return '时间不明';
  final l = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// 检查更新结果弹窗：返回 true = 下载并安装。
Future<bool?> showUpdateDialog(BuildContext context,
    {required String tag,
    required String url,
    UpdateInfo? info,
    UpdateVerdict? verdict}) {
  final v = verdict ??
      (isNewerVersion(tag)
          ? (url.isEmpty ? UpdateVerdict.noPackage : UpdateVerdict.newerVersion)
          : UpdateVerdict.upToDate);
  final canDownload = url.isNotEmpty &&
      v != UpdateVerdict.upToDate &&
      v != UpdateVerdict.noPackage;
  final xi = context.xi;
  final rawLabel = info != null && info.version.isNotEmpty
      ? info.version
      : (tag.isEmpty ? '（没有）' : tag);
  // 测试通道标题版本比当前还低时明说旧版本，不冒充最新发布；
  // 行标题也按来源分正式/测试，不混用「最新发布」一个词。
  final older = info != null && isOlderReleaseVersion(info.version);
  final latestLabel = older ? '$rawLabel · 旧版本' : rawLabel;
  final latestRowLabel =
      info == null ? '最新发布' : (info.fromTestChannel ? '测试通道最新包' : '正式发布最新版');
  final detail = switch (v) {
    UpdateVerdict.upToDate when older =>
      '已经是最新版了，不用更新。${info.fromTestChannel ? '测试通道' : '这个发布'}'
          '写的还是旧版本 ${info.version}，比你现在的 $kAppVersionFull 旧，'
          '不会让你降级装回去。',
    UpdateVerdict.upToDate => '已经是最新版了，不用更新。',
    UpdateVerdict.noPackage =>
      '有新版 ${info?.version ?? ''}，但这个发布没有带安装包，暂时装不了。过段时间再检查。',
    UpdateVerdict.newerVersion =>
      '新版 ${info?.version ?? ''} 可以直接在 App 里下载安装，装好数据还在。第一次要允许“安装未知应用”。',
    UpdateVerdict.possibleHotfix =>
      '版本号和你现在的一样，但这个包是 ${_fmtDate(info?.publishedAt)} 发布的，'
          '可能是同版本热修复。可以重新下载覆盖安装；点“先不更新”后这一包不再提醒。',
  };
  // 标签行：左边名称、右边胶囊。胶囊必须 Flexible 有界——
  // 以前 Row+Spacer 里胶囊拿无界宽，长文本（测试包 · 测试通道
  // · app-debug.apk）直接溢出弹窗 47px。给界后胶囊内文字
  // 自己折行/省略，名称也不会被挤没。
  Widget infoRow(String label, Widget tagWidget) => Row(children: [
        Expanded(child: Text(label)),
        const SizedBox(width: XiSpace.md),
        Flexible(
          child: Align(alignment: Alignment.centerRight, child: tagWidget),
        ),
      ]);
  return showGlassDialog<bool>(
    context: context,
    builder: (ctx) => XiDialog(
      icon: Icons.system_update_alt_rounded,
      title: const Text('检查更新'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          infoRow('当前版本', XiStatusPill(kAppVersionFull)),
          const SizedBox(height: XiSpace.sm),
          // 只有真能下载的新包才填色高亮；旧版本/已最新不填色，
          // 不给「有新版」的错觉。
          infoRow(
              latestRowLabel,
              XiStatusPill(latestLabel,
                  tone: canDownload ? XiTone.ok : XiTone.neutral)),
          if (info != null) ...[
            const SizedBox(height: XiSpace.sm),
            infoRow(
                '安装包',
                XiStatusPill(
                    '${info.packageLabel} · ${info.sourceLabel}'
                    '${info.assetName.isEmpty ? '' : ' · ${info.assetName}'}',
                    tone: info.isTestPackage ? XiTone.warn : XiTone.neutral)),
            const SizedBox(height: XiSpace.sm),
            infoRow('发布时间', XiStatusPill(_fmtDate(info.publishedAt))),
          ],
          const SizedBox(height: XiSpace.md),
          Text(
            detail,
            style: TextStyle(
                fontSize: XiType.bodySmall, color: xi.muted, height: 1.55),
          ),
          if (canDownload &&
              info != null &&
              cleanReleaseNotes(info.notes).isNotEmpty) ...[
            const SizedBox(height: XiSpace.md),
            Text('这次更新了什么',
                style: TextStyle(
                    fontSize: XiType.bodySmall,
                    fontWeight: FontWeight.w700,
                    color: xi.text)),
            const SizedBox(height: 4),
            Text(cleanReleaseNotes(info.notes),
                style: TextStyle(
                    fontSize: XiType.bodySmall, color: xi.muted, height: 1.55)),
          ],
          if (info != null && info.isTestPackage && canDownload) ...[
            const SizedBox(height: XiSpace.sm),
            Text(
              '这是测试包，不是正式版；装之前先想清楚，数据一般会保留。',
              style: TextStyle(
                  fontSize: XiType.bodySmall, color: xi.muted, height: 1.55),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(canDownload ? '先不更新' : '知道了')),
        if (canDownload)
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('下载并安装')),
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

  static const _seenFile = 'update_seen.json';

  /// 上次提醒/下载过的安装包发布时间（同版本热修复只提醒一次）。
  DateTime? _seenPublishedAt() {
    try {
      final f = XiPaths.file(_seenFile);
      if (!f.existsSync()) return null;
      final j = jsonDecode(f.readAsStringSync());
      if (j is Map) {
        return DateTime.tryParse((j['publishedAt'] ?? '').toString());
      }
    } catch (_) {}
    return null;
  }

  Future<void> _markSeen(UpdateInfo info) async {
    final at = info.publishedAt;
    if (at == null) return;
    await XiPaths.writeVerified(
        _seenFile,
        jsonEncode({
          'publishedAt': at.toUtc().toIso8601String(),
          'version': info.version,
          'asset': info.assetName,
        }));
  }

  Future<UpdateInfo?> _fetchRelease(String url,
      {required bool fromTestChannel}) async {
    final r = await http.get(
      Uri.parse(url),
      headers: {'Accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    if (j is! Map) return null;
    return parseRelease(Map<String, dynamic>.from(j),
        fromTestChannel: fromTestChannel);
  }

  Future<void> _checkUpdate() async {
    if (_checking || _downloading) return;
    setState(() => _checking = true);
    try {
      // 先查正式发布；查不到（还没发过正式版时 latest 是 404）
      // 或连不上时，兜底查测试通道 ci-latest，界面明说这是测试包。
      UpdateInfo? info;
      try {
        info = await _fetchRelease(
            'https://api.github.com/repos/kuozjk/xi-chat/releases/latest',
            fromTestChannel: false);
      } catch (_) {
        info = null;
      }
      info ??= await _fetchRelease(
          'https://api.github.com/repos/kuozjk/xi-chat/releases/tags/ci-latest',
          fromTestChannel: true);
      if (!mounted) return;
      if (info == null) {
        _snack('没查到发布信息：可能还没发正式版，或者网络不通，稍后再试');
        return;
      }
      final verdict = judgeUpdate(info, seenPublishedAt: _seenPublishedAt());
      final go = await showUpdateDialog(context,
          tag: info.tag, url: info.url, info: info, verdict: verdict);
      if (go == true) {
        // 下载/打开安装器真成了才记「提醒过」：没下成或没给安装
        // 权限时不记，下次检查还能再提醒同一包，不会装不上还消失。
        if (await _downloadAndInstall(info.url)) {
          await _markSeen(info);
        }
      } else if (verdict == UpdateVerdict.possibleHotfix) {
        // 这一包提醒过了，用户不想装就不再 nag 同一包。
        await _markSeen(info);
      }
    } catch (_) {
      _snack('连不上更新服务，检查网络再试');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// 回 true = 安装包下完整且安装器已打开。
  Future<bool> _downloadAndInstall(String url) async {
    if (_downloading) return false;
    setState(() {
      _downloading = true;
      _progress = 0;
    });
    try {
      final tmp = XiPaths.file('xi-update.apk.part');
      final out = XiPaths.file('xi-update.apk');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client
            .getUrl(Uri.parse(url))
            .timeout(const Duration(seconds: 30));
        final res = await req.close().timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          throw HttpException('下载失败（${res.statusCode}）');
        }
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
        // 下到一半断了不能拿残包去装：长度对不上就删残包明说。
        if (total > 0 && got != total) {
          try {
            await tmp.delete();
          } catch (_) {}
          throw HttpException('安装包没下完整（$got/$total），检查网络再试');
        }
        if (got == 0) throw const HttpException('安装包是空的，稍后再试');
        if (await out.exists()) await out.delete();
        await tmp.rename(out.path);
      } finally {
        client.close();
      }
      if (!mounted) return false;
      setState(() => _progress = 1);
      try {
        await _ch.invokeMethod('installApk', {'path': out.path});
        return true;
      } on PlatformException catch (e) {
        _snack(e.message ?? '要先允许“安装未知应用”');
        return false;
      } catch (_) {
        _snack('打不开安装器，稍后再试');
        return false;
      }
    } on HttpException catch (e) {
      _snack(e.message);
      return false;
    } catch (_) {
      _snack('下载没成，检查网络再试');
      return false;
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
    return XiAuroraBackground(
        child: Scaffold(
      appBar: AppBar(
          title: Text('关于',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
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
                XiStatusPill('${tr('版本')} $kAppVersionFull'),
                const SizedBox(height: XiSpace.md),
                Text(
                  XiBrand.intro,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: XiType.bodySmall,
                      color: xi.muted,
                      height: 1.55),
                ),
              ],
            ),
          ),
          const SizedBox(height: XiSpace.xxl),
          XiGroupCard(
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
                                : '当前 $kAppVersionFull，看看有没有新版',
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
                        value:
                            _downloading && _progress != null && _progress != 0
                                ? _progress
                                : null,
                        strokeWidth: 2.5,
                        color: xi.primary),
                  )
                else
                  XiPrimaryButton(label: tr('检查'), onTap: _checkUpdate),
              ],
            ),
          ),
          const SizedBox(height: XiSpace.lg),
          XiGroupCard(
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
                XiListRow(
                  leading: const TideIconCircle(
                      child: Icon(Icons.description_outlined,
                          size: XiIconSize.sm)),
                  title: tr('开源许可'),
                  subtitle: tr('代码计划以 MIT 协议开源 · 用到的开源组件'),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const XiLicensePage())),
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
    return XiAuroraBackground(
        child: Scaffold(
      appBar: AppBar(
          title: Text('开源许可',
              style:
                  const TextStyle(fontSize: 26, fontWeight: FontWeight.w700))),
      body: FutureBuilder<List<({String title, String body})>>(
        future: _load(),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(child: CircularProgressIndicator(color: xi.primary));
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
              XiGroupCard(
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
                      XiListRow(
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
