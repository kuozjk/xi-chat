import 'dart:convert';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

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
  Map<String, dynamic>? _proactive;
  bool _a11yOn = false;
  bool _usageGranted = true;
  List<Map<String, dynamic>> _usage = [];
  bool _notifGranted = false;
  List<Map<String, dynamic>> _notifItems = [];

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
    await _loadNotif();
    _loadProactive();
    _loadA11y();
  }

  Future<void> _loadNotif() async {
    if (!AppPrefs.I.notifyDigest) return;
    try {
      final ok = await _ch.invokeMethod<bool>('notifAccessGranted');
      if (!mounted) return;
      setState(() => _notifGranted = ok == true);
      if (ok == true) {
        final raw = await _ch.invokeMethod<String>('notifRecent');
        final list = raw == null ? const [] : jsonDecode(raw) as List;
        if (!mounted) return;
        setState(() {
          _notifItems = list
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _openNotifSettings() async {
    try {
      await _ch.invokeMethod('openNotifAccess');
    } catch (_) {}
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
    final ok = await showGlassDialog<bool>(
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

  Future<void> _loadA11y() async {
    try {
      await _ch.invokeMethod('setPhoneBlocklist', {'list': AppPrefs.I.sensitiveApps});
      await _ch.invokeMethod('setPhoneControl', {'on': AppPrefs.I.phoneControl});
    } catch (_) {}
    try {
      final on = await _ch.invokeMethod<bool>('isAccessibilityEnabled');
      if (mounted) setState(() => _a11yOn = on == true);
    } catch (_) {}
  }

  Future<void> _clearNotif() async {
    try {
      await _ch.invokeMethod('notifClear');
      if (mounted) setState(() => _notifItems = []);
    } catch (_) {}
  }

  Widget _phoneSection(BuildContext context) {
    final xi = context.xi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TideSectionTitle('手机操控', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
        TideCard(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                        _a11yOn
                            ? '无障碍服务已开：小汐能看屏幕、按编号点、输入文字、打开应用；需要你点头的操作会弹审批卡'
                            : '还没开无障碍服务：开了以后小汐才能帮你看屏幕、点按、输入',
                        style: TextStyle(
                            fontSize: 12, height: 1.4, color: _a11yOn ? xi.text : xi.muted)),
                  ),
                  const SizedBox(width: 8),
                  TidePillButton(
                      label: _a11yOn ? '查看' : '去开启',
                      small: true,
                      primary: !_a11yOn,
                      onTap: () async {
                        try {
                          await _ch.invokeMethod('openAccessibilitySettings');
                        } catch (_) {}
                      }),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text('允许小汐看屏幕和操作手机（默认关，开了才生效）',
                        style: TextStyle(fontSize: 12, color: xi.text)),
                  ),
                  Switch(
                    value: AppPrefs.I.phoneControl,
                    onChanged: (v) async {
                      await AppPrefs.I.setPhoneControl(v);
                      try {
                        await _ch.invokeMethod('setPhoneControl', {'on': v});
                      } catch (_) {}
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
              Text('读屏拿到的只有屏幕文字和控件，不会截图、不读密码框；在「权限」页选「先问我再动」后，每次动手都要你批准。',
                  style: TextStyle(fontSize: 11, height: 1.4, color: xi.muted)),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _editBlocklist,
                  child: const Text('敏感 App 黑名单', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _editBlocklist() async {
    final ctl = TextEditingController(text: AppPrefs.I.sensitiveApps);
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('敏感 App 黑名单'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('这些包名开头/完全匹配的应用，小汐不会读屏、点按、输入或打开。每行或逗号分隔一个包名。',
                style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
            const SizedBox(height: 8),
            TextField(
              controller: ctl,
              maxLines: 4,
              decoration: const InputDecoration(hintText: 'com.android.settings'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
            onPressed: () async {
              final text = ctl.text
                  .split(RegExp(r'[\n,，]+'))
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .join(',');
              await AppPrefs.I.setSensitiveApps(text);
              try {
                await _ch.invokeMethod('setPhoneBlocklist', {'list': text});
              } catch (_) {}
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('敏感名单存好了')));
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadProactive() async {
    try {
      final j = await XiApi.I.proactive();
      if (!mounted) return;
      final p = j['proactive'];
      setState(() => _proactive = p is Map ? Map<String, dynamic>.from(p) : null);
    } catch (_) {}
  }

  Future<void> _saveProactive(Map<String, dynamic> body) async {
    try {
      final j = await XiApi.I.setProactiveCfg(body);
      if (!mounted) return;
      final p = j['proactive'];
      setState(() => _proactive = p is Map ? Map<String, dynamic>.from(p) : null);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    }
  }

  Widget _proactiveSection(BuildContext context) {
    final xi = context.xi;
    final cfg = _proactive ?? const <String, dynamic>{};
    final on = cfg['on'] == true;
    final level = (cfg['careLevel'] ?? 'normal').toString();
    final dailyMax = (cfg['dailyMax'] as num?)?.toInt() ?? 2;
    final quiet = cfg['quietToday'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TideSectionTitle('主动找你', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
        TideCard(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('开关在首页「我」页；这里调她多关心你一点（23:30–7:30 休息时间不会主动发）',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
              const SizedBox(height: 8),
              Text('关心程度', style: TextStyle(fontSize: 12, color: xi.muted)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final l in [('low', '少一点'), ('normal', '正常'), ('high', '多一点')])
                    ChoiceChip(
                      label: Text(l.$2, style: const TextStyle(fontSize: 12)),
                      selected: level == l.$1,
                      onSelected: on ? (_) => _saveProactive({'careLevel': l.$1}) : null,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text('每天最多主动发几条', style: TextStyle(fontSize: 12, color: xi.muted)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final n in [1, 2, 3])
                    ChoiceChip(
                      label: Text('$n 条', style: const TextStyle(fontSize: 12)),
                      selected: dailyMax == n,
                      onSelected: on ? (_) => _saveProactive({'dailyMax': n}) : null,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text('今天别管我（今天不发主动消息，明天自动恢复）',
                        style: TextStyle(fontSize: 12, color: xi.text)),
                  ),
                  Switch(
                    value: quiet,
                    onChanged: (v) => _saveProactive({'quietToday': v}),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text('她有自己的生活（主动找你时提一句她自己在做的事）',
                        style: TextStyle(fontSize: 12, color: xi.text)),
                  ),
                  Switch(
                    value: cfg['selfLife'] == true,
                    onChanged: on
                        ? (v) => _saveProactive({'selfLife': v})
                        : null,
                  ),
                ],
              ),
              if (!on)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('现在是关的，先在首页「我」页打开主动找你',
                      style: TextStyle(fontSize: 11, color: xi.muted)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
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
              const SizedBox(height: 8),
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: const Text('通知摘要', style: TextStyle(fontSize: 15)),
                  subtitle: Text('看看最近的通知（验证码/银行/支付会跳过，默认关）',
                      style: TextStyle(fontSize: 11, color: xi.muted)),
                  value: AppPrefs.I.notifyDigest,
                  onChanged: (v) {
                    AppPrefs.I.setNotifyDigest(v);
                    if (v) _loadNotif();
                  },
                ),
              ),
              if (AppPrefs.I.notifyDigest) ...[
                const SizedBox(height: 8),
                if (!_notifGranted)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('需要系统「通知使用权」才能读通知摘要：在系统设置里找到 DSH Chat 并打开。',
                            style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            TidePillButton(label: '去开启', small: true, onTap: _openNotifSettings),
                            const SizedBox(width: 8),
                            TextButton(onPressed: _loadNotif, child: const Text('已开启，刷新')),
                          ],
                        ),
                      ],
                    ),
                  )
                else ...[
                  TideSectionTitle('最近的通知', padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
                  if (_notifItems.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text('最近没有记录到通知', style: TextStyle(fontSize: 12, color: xi.muted)),
                    )
                  else
                    for (final n in _notifItems.take(10))
                      TideCard(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${n['app'] ?? ''} · ${n['title'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: xi.text)),
                            if ((n['text'] ?? '').toString().isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text((n['text'] ?? '').toString(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: xi.muted)),
                              ),
                          ],
                        ),
                      ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(onPressed: _loadNotif, child: const Text('刷新')),
                  ),
                ],
              ],
              if (on) ...[
                _phoneSection(context),
                _proactiveSection(context),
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
    ));
  }
}
