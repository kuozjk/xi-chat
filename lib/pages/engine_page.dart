
import 'dart:async';
import 'dart:convert';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../xi_paths.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class EnginePage extends StatefulWidget {
  const EnginePage({super.key});

  @override
  State<EnginePage> createState() => _EnginePageState();
}

class _EnginePageState extends State<EnginePage> {
  static const _ch = MethodChannel('xi/audio');
  String _ownStatus = '';
  String _engineState = '';
  Timer? _enginePoll;

  bool get _engineBusy {
    final s = _engineState;
    return s.isEmpty ||
        (!s.contains('失败') && !s.contains('还没准备好') && !s.contains('缺少') && !s.contains('超时') &&
            !(s.contains('已就绪') || s.contains('已启动')) &&
            !s.contains('已停止') &&
            !s.contains('退出'));
  }

  @override
  void initState() {
    super.initState();
    _refreshEngineStatus();
    _enginePoll = Timer.periodic(const Duration(seconds: 2), (_) {
      final s = _engineState;
      if (s.contains('失败') || s.contains('还没准备好') || s.contains('缺少') || s.contains('超时') || s.contains('退出') || (s.contains('已就绪') || s.contains('已启动'))) return;
      if (s.isEmpty ||
          s.contains('启动') ||
          s.contains('准备') ||
          s.contains('解包') ||
          s.contains('铺设')) {
        _refreshEngineStatus();
      }
    });
  }

  @override
  void dispose() {
    _enginePoll?.cancel();
    super.dispose();
  }

  Future<void> _refreshEngineStatus() async {
    try {
      final st = await _ch.invokeMethod<String>('getEngineStatus');
      if (!mounted) return;
      final s = (st ?? '').split('\n').first.trim();
      if (s.isNotEmpty) setState(() => _engineState = s);
    } catch (_) {}
  }

  Future<void> _stopEngine() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('停止引擎？'),
        content: Text('停止后聊天暂时连不上，数据都还在；想再聊点上面的「启动」就行。',
            style: TextStyle(fontSize: 13, color: ctx.xi.muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('停止')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('stopEngine');
      if (mounted) {
        setState(() => _engineState = '已停止（点启动恢复）');
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('引擎停了')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('停止没成：$e')));
      }
    }
  }

  Future<void> _restartEngine() async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重启引擎？'),
        content: Text('会断开几秒，等于关掉再开；数据、设置、记忆都还在。',
            style: TextStyle(fontSize: 13, color: ctx.xi.muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('重启')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('restartEngine');
      if (mounted) {
        setState(() => _engineState = '正在重启…');
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('正在重启引擎，等十几秒再聊')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('重启没成：$e')));
      }
    }
  }

  Future<void> _startOwnEngine() async {
    try {
      try { await _ch.invokeMethod('requestNotifyPermission'); } catch (_) {}
      await _ch.invokeMethod('startOwnEngine');
      if (mounted) setState(() => _engineState = '正在启动…');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await _refreshEngineStatus();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('正在准备本机引擎（第一次解包要几分钟），好了会自动连上')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('启动没成：$e')));
      }
    }
  }

  Future<void> _pickRootfs() async {
    try {
      final ok = await _ch.invokeMethod<bool>('pickRootfs');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok == true
              ? '选好了，开始准备自带引擎（第一次解包要几分钟）'
              : '没选环境包')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('选取没成：$e')));
      }
    }
  }

  Future<void> _exportDiagnostics() async {
    String log = '';
    try {
      log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {}
    String status = '';
    try {
      status = await XiPaths.file('engine-status.txt').readAsString();
    } catch (_) {}
    final lines = log.split('\n');
    if (lines.length > 300) {
      log = lines.sublist(lines.length - 300).join('\n');
    }
    final sb = StringBuffer()
      ..writeln('XiCore 诊断（已做基础脱敏，发之前自己再看一眼）')
      ..writeln('时间: ${DateTime.now().toIso8601String()}')
      ..writeln('App 版本: 0.4.0 (197)')
      ..writeln('引擎状态: ${status.split('\n').first}')
      ..writeln('--- 引擎日志 ---')
      ..writeln(log);
    final clean = sb.toString().replaceAll(RegExp(r'[A-Za-z0-9_\-]{24,}'), '***');
    final b64 = base64Encode(utf8.encode(clean));
    final ok = await XiAudio.saveBytes('XiCore-diagnostics.txt', 'text/plain', b64);
    if (mounted && !ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没存下来')));
    }
  }

  Future<void> _copyOwnToken() async {
    try {
      final tok = await _ch.invokeMethod<String>('getOwnToken');
      if (tok == null || tok.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('引擎还没起过，令牌还没生成')));
        }
        return;
      }
      await Clipboard.setData(ClipboardData(text: tok));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('令牌复制好了')));
      }
    } catch (_) {}
  }

  Future<void> _checkOwn() async {
    setState(() => _ownStatus = '正在检查…');
    try {
      final r = await http
          .get(Uri.parse('http://127.0.0.1:3083/'))
          .timeout(const Duration(seconds: 3));
      if (mounted) setState(() => _ownStatus = '有响应（HTTP ${r.statusCode}）');
    } catch (_) {
      if (mounted) setState(() => _ownStatus = '没起来（首次解包可能要几分钟，看通知栏）');
    }
  }

  Future<void> _showEngineLog() async {
    String log = '';
    try {
      log = await _ch.invokeMethod<String>('readEngineLog') ?? '';
    } catch (_) {}
    if (!mounted) return;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('引擎日志（最后 60 行）'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(log.isEmpty ? '还没有日志' : log,
                style: const TextStyle(fontSize: 11, height: 1.4)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('关')),
        ],
      ),
    );
  }

  Future<void> _pickBase() async {
    final picked = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('引擎地址'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3082'),
            child: const Text('旧版引擎（远程/兼容）'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'http://127.0.0.1:3083'),
            child: const Text('本机引擎（推荐）'),
          ),
        ],
      ),
    );
    if (picked == null) return;
    await XiApi.setBase(picked);
    String msg = '切好了，回消息页重新打开角色连接。';
    if (picked.endsWith('3083')) {
      try {
        final pin = await _ch.invokeMethod<String>('getOwnPin');
        if (pin != null && pin.isNotEmpty) {
          final ok = await XiApi.I.login(pin);
          msg = ok ? '切到本机引擎了，已经自动连上。' : '切到本机引擎了，它还在准备，好了会自动连上。';
        } else {
          msg = '切到本机引擎了，它还在准备，好了会自动连上。';
        }
      } catch (_) {}
    }
    setState(() {});
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Widget _div(BuildContext context) => Divider(
      height: 1,
      color: context.xi.line,
      indent: 58,
      endIndent: 14);

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(title: const Text('本机引擎')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          TideSectionTitle('状态', padding: const EdgeInsets.fromLTRB(8, 2, 8, 6)),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.memory, size: 16, color: xi.primary)),
                  title: '本机引擎',
                  subtitle: _engineState.isEmpty
                      ? '自带运行环境，点启动就行（首次解包会久一点）'
                      : _engineState,
                  trailing: TidePillButton(
                      label: _engineBusy ? '启动中…' : '启动',
                      small: true,
                      onTap: _engineBusy ? null : _startOwnEngine),
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.restart_alt,
                          size: 16, color: xi.primary)),
                  title: '重启引擎',
                  subtitle: '会断开几秒，重新加载引擎代码',
                  trailing: TextButton(onPressed: _restartEngine, child: const Text('重启')),
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.stop_circle_outlined,
                          size: 16, color: xi.primary)),
                  title: '停止引擎',
                  subtitle: '停下来省电，点上面的启动可以恢复',
                  trailing: TextButton(onPressed: _stopEngine, child: const Text('停止')),
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.check_circle_outline,
                          size: 16, color: xi.primary)),
                  title: '检查自带引擎',
                  subtitle: _ownStatus.isEmpty ? '检查本机引擎通不通' : _ownStatus,
                  trailing: TextButton(onPressed: _checkOwn, child: const Text('检查')),
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.link, size: 16, color: xi.primary)),
                  title: '当前连的引擎',
                  subtitle: XiApi.base,
                  onTap: _pickBase,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          TideSectionTitle('维护', padding: const EdgeInsets.fromLTRB(8, 10, 8, 6)),
          TideCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.folder_open_outlined,
                          size: 16, color: xi.primary)),
                  title: '选择运行环境包',
                  subtitle: '包里已经带了基础环境；要换别的包时再选',
                  onTap: _pickRootfs,
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.description_outlined,
                          size: 16, color: xi.primary)),
                  title: '看引擎日志',
                  subtitle: '启动失败时可以发给开发者',
                  onTap: _showEngineLog,
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.bug_report_outlined,
                          size: 16, color: xi.primary)),
                  title: '导出诊断',
                  subtitle: '已脱敏的日志文本，选位置保存',
                  onTap: _exportDiagnostics,
                ),
                _div(context),
                TideListTile(
                  leading: TideIconCircle(
                      child: Icon(Icons.devices_outlined,
                          size: 16, color: xi.primary)),
                  title: '远程主机（DSH Go 用）',
                  subtitle: 'http://127.0.0.1:3083',
                  trailing: TextButton(
                      onPressed: _copyOwnToken, child: const Text('复制令牌')),
                  onTap: () async {
                    await Clipboard.setData(
                        const ClipboardData(text: 'http://127.0.0.1:3083'));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('地址复制好了')));
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    ));
  }
}
