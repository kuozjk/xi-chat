import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';

/// 关心我的日常：默认关；打开后可以加生活提醒（到点通知 + 潮汐铃）。
class LifeAssistantPage extends StatefulWidget {
  const LifeAssistantPage({super.key});

  @override
  State<LifeAssistantPage> createState() => _LifeAssistantPageState();
}

class _LifeAssistantPageState extends State<LifeAssistantPage> {
  static const _ch = MethodChannel('xi/audio');
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _usageGranted = true;
  List<Map<String, dynamic>> _usage = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _ch.invokeMethod<List>('reminderList');
      if (!mounted) return;
      setState(() {
        _items = (r ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
    await _loadUsage();
  }

  Future<void> _loadUsage() async {
    if (!AppPrefs.I.usageStats) return;
    try {
      final ok = await _ch.invokeMethod<bool>('usageGranted');
      if (!mounted) return;
      setState(() => _usageGranted = ok == true);
      if (ok == true) {
        final r = await _ch.invokeMethod<List>('usageToday');
        if (!mounted) return;
        setState(() {
          _usage = (r ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _openUsageSettings() async {
    try {
      await _ch.invokeMethod('openUsageSettings');
    } catch (_) {}
  }

  Future<void> _add() async {
    final ctl = TextEditingController();
    TimeOfDay tod = const TimeOfDay(hour: 8, minute: 0);
    bool repeat = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('加一个生活提醒'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctl,
                autofocus: true,
                decoration: const InputDecoration(hintText: '比如：喝水 / 吃药 / 早点睡'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('时间'),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: ctx, initialTime: tod);
                      if (t != null) setS(() => tod = t);
                    },
                    child: Text('${tod.hour.toString().padLeft(2, '0')}:${tod.minute.toString().padLeft(2, '0')}'),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('每天重复', style: TextStyle(fontSize: 14)),
                value: repeat,
                onChanged: (v) => setS(() => repeat = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
            FilledButton(
              onPressed: () {
                final t = ctl.text.trim();
                if (t.isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('加上'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('reminderAdd', {
        'title': ctl.text.trim(),
        'hour': tod.hour,
        'minute': tod.minute,
        'repeat': repeat,
      });
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没加上：$e')));
      }
    }
  }

  Future<void> _remove(Map<String, dynamic> m) async {
    try {
      await _ch.invokeMethod('reminderDelete', {'id': m['id']});
      await _load();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('关心我的日常')),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final on = AppPrefs.I.lifeReminders;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: const Text('生活提醒', style: TextStyle(fontSize: 15)),
                  subtitle: Text('到点提醒你喝水、吃药、早睡…（默认关）',
                      style: TextStyle(fontSize: 11, color: xi.muted)),
                  value: on,
                  onChanged: (v) => AppPrefs.I.setLifeReminders(v),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('提醒用系统通知 + 自己的潮汐铃；到点会响，手机关机或重启不影响（开机后会重新排好）。只在这台手机上，不联网、不上传。',
                    style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
              ),
              const SizedBox(height: 8),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: const Text('应用使用时长', style: TextStyle(fontSize: 15)),
                  subtitle: Text('只看哪个 App 用了多久（默认关）', style: TextStyle(fontSize: 11, color: xi.muted)),
                  value: AppPrefs.I.usageStats,
                  onChanged: (v) {
                    AppPrefs.I.setUsageStats(v);
                    if (v) _loadUsage();
                  },
                ),
              ),
              if (AppPrefs.I.usageStats) ...[
                const SizedBox(height: 8),
                if (!_usageGranted)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('需要系统「使用情况访问权限」才能看时长：在系统设置里找到 DSH Chat 并允许就行。',
                            style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            TidePillButton(label: '去开启', small: true, onTap: _openUsageSettings),
                            const SizedBox(width: 8),
                            TextButton(onPressed: _loadUsage, child: const Text('已开启，刷新')),
                          ],
                        ),
                      ],
                    ),
                  )
                else ...[
                  TideSectionTitle('今天的屏幕时间', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
                  if (_usage.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text('今天还没记到时长', style: TextStyle(fontSize: 12, color: xi.muted)),
                    )
                  else
                    for (final u in _usage)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text((u['app'] ?? '').toString(),
                                  style: TextStyle(fontSize: 13, color: xi.text)),
                            ),
                            Text('${u['minutes'] ?? 0} 分钟',
                                style: TextStyle(fontSize: 12, color: xi.muted)),
                          ],
                        ),
                      ),
                ],
              ],
              if (on) ...[
                TideSectionTitle('提醒清单', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                if (_loading)
                  const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(child: Text('还没有提醒，点下面加一个', style: TextStyle(color: xi.muted))),
                  )
                else
                  for (final m in _items)
                    TideCard(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((m['title'] ?? '').toString(),
                                    style: TextStyle(
                                        fontSize: 14, fontWeight: FontWeight.w600, color: xi.text)),
                                const SizedBox(height: 2),
                                Text(
                                    '${(m['hour'] as num?)?.toInt().toString().padLeft(2, '0') ?? '08'}:${(m['minute'] as num?)?.toInt().toString().padLeft(2, '0') ?? '00'}'
                                    ' · ${m['repeat'] == true ? '每天' : '一次'}',
                                    style: TextStyle(fontSize: 11, color: xi.muted)),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '删掉',
                            onPressed: () => _remove(m),
                            icon: Icon(Icons.delete_outline, size: 19, color: xi.muted),
                          ),
                        ],
                      ),
                    ),
                const SizedBox(height: 4),
                Center(
                  child: TidePillButton(label: '加一个提醒', small: true, onTap: _add),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
