import 'package:flutter/services.dart';
import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../tasks/tasks_cache.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  List<Map<String, dynamic>> _items = const [];
  bool _online = false;
  bool _checked = false;
  bool _busy = false;
  final Set<String> _running = {};

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final cache = await TasksCache.load();
    if (!mounted) return;
    setState(() => _items = _sorted(cache));
    await _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() => _busy = true);
    await XiAutoLogin.ensure();
    List<Map<String, dynamic>>? items;
    try {
      final j = await XiApi.I.tasks();
      items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((e) => (e['title'] ?? '').toString().trim().isNotEmpty)
          .toList();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      if (items != null) _items = _sorted(items);
      _online = items != null;
      _checked = true;
      _busy = false;
    });
    if (items != null) TasksCache.save(_items);
  }

  // 同一个任务只留一份，按每天时间再按名字排，不再乱序重复
  List<Map<String, dynamic>> _sorted(List<Map<String, dynamic>> src) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in src) {
      final id = (e['id'] ?? '').toString();
      final key =
          id.isNotEmpty ? id : '${e['title']}|${e['time']}|${e['prompt']}';
      if (seen.add(key)) out.add(e);
    }
    out.sort((a, b) {
      final t = _timeOf(a).compareTo(_timeOf(b));
      if (t != 0) return t;
      return (a['title'] ?? '')
          .toString()
          .compareTo((b['title'] ?? '').toString());
    });
    return out;
  }

  String _timeOf(Map<String, dynamic> t) {
    final raw = (t['time'] ?? '').toString().trim();
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(raw);
    if (m == null) return '99:99';
    return '${m.group(1)!.padLeft(2, '0')}:${m.group(2)}';
  }

  String _statusOf(Map<String, dynamic> t) {
    switch ((t['status'] ?? '').toString().toLowerCase()) {
      case 'paused':
      case 'inactive':
      case 'disabled':
        return '已暂停';
      case 'completed':
      case 'done':
        return '已完成';
      case 'failed':
      case 'error':
        return '出错了';
      default:
        return '';
    }
  }

  String _nextText() {
    DateTime? next;
    for (final t in _items) {
      final raw = t['scheduledAt'];
      final dt = raw is num
          ? DateTime.fromMillisecondsSinceEpoch(raw.toInt())
          : DateTime.tryParse((raw ?? '').toString());
      if (dt != null && dt.isAfter(DateTime.now())) {
        if (next == null || dt.isBefore(next)) next = dt;
      }
    }
    if (next == null) return '';
    final hh = next.hour.toString().padLeft(2, '0');
    final mm = next.minute.toString().padLeft(2, '0');
    return '下一次 ${next.month}月${next.day}日 $hh:$mm';
  }

  String _humanError(Object e) =>
      e is XiApiException ? e.message : '引擎还没连上，稍等一下再试';

  Future<void> _new() async {
    if (!_online) return;
    final created = await showGlassDialog<bool>(
      context: context,
      builder: (_) => _NewTaskDialog(
        submit: (title, prompt, time) async {
          try {
            await XiApi.I.taskNew(title, prompt, time);
            return null;
          } catch (e) {
            return _humanError(e);
          }
        },
      ),
    );
    if (created != true || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('建好了，到点会自动做')));
    await _load();
  }

  Future<void> _run(Map<String, dynamic> t) async {
    final id = (t['id'] ?? '').toString();
    if (id.isEmpty || !_online || _running.contains(id)) return;
    setState(() => _running.add(id));
    try {
      await XiApi.I.taskRun(id);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('跑起来了')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没跑成：${_humanError(e)}')));
      }
    } finally {
      if (mounted) setState(() => _running.remove(id));
    }
  }

  void _showDetail(Map<String, dynamic> t) {
    final time = _timeOf(t);
    final status = _statusOf(t);
    final prompt = (t['prompt'] ?? '').toString().trim();
    showGlassDialog<void>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.schedule_rounded,
        title: Text((t['title'] ?? '').toString(),
            overflow: TextOverflow.ellipsis),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(spacing: XiSpace.sm, runSpacing: XiSpace.sm, children: [
              if (time != '99:99') TideCapsuleTag('每天 $time', small: true),
              if (status.isNotEmpty) TideCapsuleTag(status, small: true),
            ]),
            if (prompt.isNotEmpty) ...[
              const SizedBox(height: XiSpace.md),
              Text(prompt),
            ],
          ],
        ),
        actions: [
          TidePillButton(
              label: '关闭', primary: false, onTap: () => Navigator.pop(ctx)),
          TidePillButton(
            label: '跑一次',
            onTap: _online && (t['id'] ?? '').toString().isNotEmpty
                ? () {
                    Navigator.pop(ctx);
                    _run(t);
                  }
                : null,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final offline = _checked && !_online;
    final next = _nextText();
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('定时任务')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
        children: [
          // 头部只留：几个任务 + 下一次 + 状态；新建和重试各一份，不再顶栏再放一个加号
          TideCard(
            padding: const EdgeInsets.all(XiSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _items.isEmpty
                              ? '还没有定时任务'
                              : '共 ${_items.length} 个定时任务',
                          style: TextStyle(
                              fontSize: XiType.emphasis,
                              fontWeight: FontWeight.w600,
                              color: xi.text),
                        ),
                        const SizedBox(height: XiSpace.xs),
                        Text(
                          offline
                              ? '离线先看本机记录，连上才能新建和运行'
                              : next.isNotEmpty
                                  ? next
                                  : '到点会自动做，也可以现在跑一次',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: XiSpace.md),
                  TideCapsuleTag(
                      !_checked
                          ? '确认中'
                          : _online
                              ? '已连接'
                              : '离线 · 本机记录',
                      filled: _online),
                ]),
                const SizedBox(height: XiSpace.md),
                Row(children: [
                  Expanded(
                    child: TidePillButton(
                      label: '新建任务',
                      onTap: _online ? _new : null,
                    ),
                  ),
                  if (offline) ...[
                    const SizedBox(width: XiSpace.sm),
                    Expanded(
                      child: TidePillButton(
                        label: _busy ? '重试中…' : '重试',
                        primary: false,
                        onTap: _busy ? null : _load,
                      ),
                    ),
                  ],
                ]),
              ],
            ),
          ),
          const SizedBox(height: XiSpace.lg),
          if (_items.isEmpty)
            TideCard(
              padding: const EdgeInsets.symmetric(
                  horizontal: XiSpace.xl, vertical: XiSpace.xl),
              child: Column(children: [
                Icon(Icons.schedule_outlined,
                    size: XiIconSize.xl, color: xi.muted),
                const SizedBox(height: XiSpace.sm),
                Text(
                  offline ? '本机还没有任务记录' : '建一个，每天到点自动做',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted),
                ),
              ]),
            )
          else
            // 一张分组卡细分隔线，不再每行一张卡碎成一堆
            TideCard(
              padding: const EdgeInsets.symmetric(vertical: XiSpace.xs),
              child: Column(children: [
                for (var i = 0; i < _items.length; i++) ...[
                  if (i > 0)
                    const Divider(
                        height: 1,
                        indent: XiSpace.lg + 34 + XiSpace.md,
                        endIndent: XiSpace.lg),
                  _row(xi, _items[i]),
                ],
              ]),
            ),
        ],
      ),
    ));
  }

  Widget _row(XiPalette xi, Map<String, dynamic> t) {
    final id = (t['id'] ?? '').toString();
    final time = _timeOf(t);
    final status = _statusOf(t);
    final subtitle = [
      if (time != '99:99') '每天 $time',
      if (status.isNotEmpty) status,
      (t['prompt'] ?? '').toString().trim(),
    ].where((s) => s.isNotEmpty).join(' · ');
    return InkWell(
      onTap: () => _showDetail(t),
      borderRadius: BorderRadius.circular(XiRadius.small),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: XiSpace.lg, vertical: XiSpace.md),
        child: Row(children: [
          TideIconCircle(
            child: Icon(Icons.schedule_rounded,
                size: XiIconSize.sm, color: xi.primary),
          ),
          const SizedBox(width: XiSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text((t['title'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: XiType.body,
                        fontWeight: FontWeight.w500,
                        color: xi.text)),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: XiSpace.xs),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                ],
              ],
            ),
          ),
          const SizedBox(width: XiSpace.sm),
          // 离线/没 id/正在跑时压暗不可点，不再点一个必失败的按钮
          TidePillButton(
            label: _running.contains(id) ? '跑着…' : '跑一次',
            small: true,
            primary: false,
            onTap: _online && id.isNotEmpty && !_running.contains(id)
                ? () => _run(t)
                : null,
          ),
        ]),
      ),
    );
  }
}

/// 新建子页：标签在输入框上方，先校验再发请求，失败留在弹窗里不丢已填内容。
class _NewTaskDialog extends StatefulWidget {
  final Future<String?> Function(String title, String prompt, String time)
      submit;
  const _NewTaskDialog({required this.submit});

  @override
  State<_NewTaskDialog> createState() => _NewTaskDialogState();
}

class _NewTaskDialogState extends State<_NewTaskDialog> {
  final _title = TextEditingController();
  final _prompt = TextEditingController();
  final _time = TextEditingController(text: '09:00');
  String _error = '';
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    _time.dispose();
    super.dispose();
  }

  String? _normalizedTime() {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(_time.text.trim());
    if (m == null) return null;
    final h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    if (h > 23 || min > 59) return null;
    return '${h.toString().padLeft(2, '0')}:${m.group(2)}';
  }

  Future<void> _submit() async {
    if (_busy) return;
    final title = _title.text.trim();
    final prompt = _prompt.text.trim();
    final time = _normalizedTime();
    final error = title.isEmpty
        ? '先给任务起个名字'
        : prompt.isEmpty
            ? '写清要做什么'
            : time == null
                ? '时间要写成 09:00 这样'
                : '';
    if (error.isNotEmpty) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    final failure = await widget.submit(title, prompt, time!);
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _busy = false;
        _error = failure;
      });
    }
  }

  Widget _field(String label, TextEditingController controller,
      {String? hint,
      int maxLines = 1,
      TextInputType? keyboardType,
      List<TextInputFormatter>? formatters}) {
    final xi = context.xi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                fontSize: XiType.label,
                fontWeight: FontWeight.w600,
                color: xi.muted)),
        const SizedBox(height: XiSpace.sm),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          inputFormatters: formatters,
          decoration: InputDecoration(hintText: hint),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return XiDialog(
      icon: Icons.schedule_rounded,
      title: const Text('新建定时任务'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field('名字', _title, hint: '比如：晨间提醒'),
          const SizedBox(height: XiSpace.md),
          _field('要做什么', _prompt, hint: '到点让角色做什么，写清楚就行', maxLines: 3),
          const SizedBox(height: XiSpace.md),
          _field('每天几点', _time,
              hint: '09:00',
              keyboardType: TextInputType.datetime,
              formatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9:]')),
                LengthLimitingTextInputFormatter(5),
              ]),
          if (_error.isNotEmpty) ...[
            const SizedBox(height: XiSpace.md),
            Text(_error,
                style: TextStyle(fontSize: XiType.caption, color: xi.danger)),
          ],
        ],
      ),
      actions: [
        TidePillButton(
            label: '算了',
            primary: false,
            onTap: _busy ? null : () => Navigator.pop(context, false)),
        TidePillButton(
            label: _busy ? '建着…' : '建任务', onTap: _busy ? null : _submit),
      ],
    );
  }
}
