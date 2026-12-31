import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/engine_status.dart';
import '../app_version.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import 'engine_page.dart';
import 'files_page.dart';
import 'plugins_page.dart';
import 'tasks_page.dart';

/// 日志/诊断脱敏：专业模式也只给脱敏文本，钥匙令牌密码不原样展示或导出。
String redactDiagnosticText(String input) {
  var s = input;
  s = s.replaceAllMapped(
    RegExp(r'\b(sk-[A-Za-z0-9_-]{8,}|Bearer\s+[A-Za-z0-9._~+/=-]{8,})',
        caseSensitive: false),
    (_) => '[已隐藏]',
  );
  s = s.replaceAllMapped(
    RegExp(
        r'((?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pin|cookie|authorization)\s*[:=]\s*)[^\s,;]+',
        caseSensitive: false),
    (m) => '${m.group(1)}[已隐藏]',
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
    setState(() => _loading = true);
    try {
      _log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {
      _log = '';
    }
    if (mounted) setState(() => _loading = false);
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
        .showSnackBar(const SnackBar(content: Text('诊断已复制（已脱敏）')));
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('导出没成：$e')));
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
        appBar: AppBar(title: const Text('专业模式')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TideCard(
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
                TideCapsuleTag(EngineStatus.I.label()),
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
                _line(context),
                _nav(context, Icons.memory_rounded, '本机引擎', '启动、停止和重启',
                    () => _open(const EnginePage())),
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
                          : '最后 60 行，已脱敏',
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
                _nav(context, Icons.content_copy_rounded, '复制诊断', '已脱敏的诊断文本',
                    _copyDiagnostic),
                _line(context),
                _nav(context, Icons.file_download_outlined, '导出诊断',
                    '已脱敏的日志文本，选位置保存', _exportDiagnostic),
              ]),
            ),
            const SizedBox(height: 12),
            Text('日志只在本机查看；复制或导出前已隐藏钥匙、令牌和密码。',
                style: TextStyle(
                    fontSize: XiType.caption, color: xi.muted, height: 1.45)),
          ],
        ),
      ),
    );
  }
}
