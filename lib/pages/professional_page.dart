import '../widgets/tr_text.dart';
import '../chat/model_error.dart';
import 'package:flutter/services.dart';

import '../api/engine_status.dart';
import '../app_version.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import 'files_page.dart';
import 'plugins_page.dart';
import 'tasks_page.dart';

/// 日志/诊断脱敏：尽量隐藏能认出的钥匙令牌密码。
/// 认不出的格式可能漏，界面文案不能说「已全部隐藏」。
String redactDiagnosticText(String input) {
  var s = input;
  // Cookie / Set-Cookie 整行值（分号分隔的多段一起藏）
  s = s.replaceAllMapped(
    RegExp(r'((?:set-)?cookie\s*:\s*)[^\r\n]+', caseSensitive: false),
    (m) => '${m.group(1)}[已隐藏]',
  );
  // URL 查询参数：?key= / &api_key= / &token= / &signature= …
  s = s.replaceAllMapped(
    RegExp(
        r'([?&](?:key|api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|signature|sig|auth|session|cookie)=)[^&\s#]+',
        caseSensitive: false),
    (m) => '${m.group(1)}[已隐藏]',
  );
  // 键值对：JSON 引号版 "api_key": "…"、'token': '…' 与裸版 token=… / token: …
  s = s.replaceAllMapped(
    RegExp(
        r'''((?:"|')?(?:api[_-]?key|access[_-]?key|secret[_-]?key|private[_-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|token|secret|password|passwd|pwd|pin|cookie|authorization|credential|session[_-]?id)(?:"|')?\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;\]}]+)''',
        caseSensitive: false),
    (m) => '${m.group(1)}[已隐藏]',
  );
  // Authorization 方案与各家常见钥匙前缀（不只 sk-）
  s = s.replaceAllMapped(
    RegExp(
        r'\b(?:Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}|\b(?:sk-ant-|sk-|ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|glpat-|xox[baprs]-|AIza|AKIA|hf_|r8_|shpat_|sk_live_|rk_live_|pk_live_)[A-Za-z0-9._~+/=-]{8,}',
        caseSensitive: false),
    (_) => '[已隐藏]',
  );
  // JWT
  s = s.replaceAllMapped(
    RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{4,}\b'),
    (_) => '[已隐藏]',
  );
  s = s.replaceAllMapped(
    RegExp(r'\b[A-Fa-f0-9]{32,}\b'),
    (_) => '[已隐藏]',
  );
  return s;
}

String buildDiagnosticText({
  required String engineLog,
  required String connectionLabel,
  String reason = '',
  DateTime? at,
}) {
  final t = at ?? DateTime.now();
  final log = redactDiagnosticText(engineLog.trim());
  return [
    'XiCore 诊断（已做基础脱敏，发之前自己再看一眼）',
    '版本：$kAppVersion',
    '时间：${t.toIso8601String()}',
    '引擎：$connectionLabel${reason.isEmpty ? '' : '（$reason）'}',
    '专业模式：${AppPrefs.I.professionalMode ? '开' : '关'}',
    '',
    '--- 引擎日志（最后 60 行） ---',
    log.isEmpty ? '还没有日志' : log,
  ].join('\n');
}

/// 专业模式：工作区、插件技能、任务与日志诊断集中一处。
/// 入口由设置页控制：默认关，简单模式下整段隐藏，不打扰普通使用。
class ProfessionalPage extends StatefulWidget {
  const ProfessionalPage({super.key, this.initialLog});

  /// 仅截图/测试注入；正常从本机引擎日志读取。
  final String? initialLog;

  @override
  State<ProfessionalPage> createState() => _ProfessionalPageState();
}

class _ProfessionalPageState extends State<ProfessionalPage> {
  static const _ch = MethodChannel('xi/audio');
  String _log = '';
  bool _loading = true;
  bool _showLog = false;
  int _logGen = 0;

  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_refresh);
    if (widget.initialLog != null) {
      _log = widget.initialLog!;
      _loading = false;
      _showLog = true;
    } else {
      _loadLog();
    }
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadLog() async {
    final gen = ++_logGen;
    setState(() => _loading = true);
    String log;
    try {
      log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {
      log = '';
    }
    if (!mounted || gen != _logGen) return;
    setState(() {
      _log = log;
      _loading = false;
    });
  }

  String get _diagnostic => buildDiagnosticText(
        engineLog: _log,
        connectionLabel: EngineStatus.I.label(),
        reason: EngineStatus.I.reason,
      );

  Future<void> _copyDiagnostic() async {
    await Clipboard.setData(ClipboardData(text: _diagnostic));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('诊断已复制（已尽量脱敏，发之前自己再看一眼）')));
  }

  Future<void> _exportDiagnostic() async {
    try {
      await _ch.invokeMethod('saveText', {
        'name': 'xicore-diagnostic.txt',
        'content': _diagnostic,
        'mime': 'text/plain',
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出没成：${humanErrorText(e, layer: '文件')}')));
    }
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Widget _nav(BuildContext context, IconData icon, String title,
          String subtitle, VoidCallback onTap) =>
      TideListTile(
        leading: TideIconCircle(child: Icon(icon, size: 19)),
        title: title,
        subtitle: subtitle,
        onTap: onTap,
      );

  Widget _line(BuildContext context) =>
      Divider(height: 1, color: context.xi.line, indent: 58, endIndent: 14);

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final safeLog = redactDiagnosticText(_log.trim());
    return GlassRoot(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
            title: Text('专业模式',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TideCard(
              tier: XiGlassTier.hero,
              radius: XiRadius.hero,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              child: Row(children: [
                const TideIconCircle(
                    child: Icon(Icons.terminal_rounded, size: 20)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('工作区与诊断',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text('普通聊天用不到；关掉后入口会收起来。',
                            style: TextStyle(
                                fontSize: XiType.caption,
                                color: xi.muted,
                                height: 1.4)),
                      ]),
                ),
                const SizedBox(width: 8),
                Flexible(
                    child: TideCapsuleTag(EngineStatus.I.label(),
                        filled: EngineStatus.I.isConnected)),
              ]),
            ),
            TideSectionTitle('工作区',
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                _nav(context, Icons.folder_outlined, '文件', '看看工作区里有什么',
                    () => _open(const FilesPage())),
                _line(context),
                _nav(context, Icons.extension_outlined, '插件与技能', '查看、开关和安装',
                    () => _open(const PluginsPage())),
                _line(context),
                _nav(context, Icons.schedule_rounded, '定时任务', '查看和新建任务',
                    () => _open(const TasksPage())),
              ]),
            ),
            TideSectionTitle('日志与诊断',
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 6)),
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                _nav(
                  context,
                  Icons.article_outlined,
                  '看引擎日志',
                  _loading
                      ? '正在读…'
                      : safeLog.isEmpty
                          ? '还没有日志'
                          : '最后 60 行，已尽量脱敏',
                  () => setState(() => _showLog = !_showLog),
                ),
                if (_showLog) ...[
                  _line(context),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 280),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        safeLog.isEmpty ? '还没有日志' : safeLog,
                        style: TextStyle(
                            fontSize: 12, height: 1.45, color: xi.muted),
                      ),
                    ),
                  ),
                ],
                _line(context),
                _nav(context, Icons.refresh_rounded, '刷新日志', '重新读最后 60 行',
                    _loadLog),
                _line(context),
                _nav(context, Icons.content_copy_rounded, '复制诊断', '尽量脱敏的诊断文本',
                    _copyDiagnostic),
                _line(context),
                _nav(context, Icons.file_download_outlined, '导出诊断',
                    '尽量脱敏的日志文本，选位置保存', _exportDiagnostic),
              ]),
            ),
            const SizedBox(height: 12),
            Text('日志只在本机查看；复制或导出前会尽量隐藏能认出的钥匙、令牌和密码，但不能保证全部认出，发给别人之前自己再看一眼。',
                style: TextStyle(
                    fontSize: XiType.caption, color: xi.muted, height: 1.45)),
          ],
        ),
      ),
    );
  }
}
