import 'package:flutter/services.dart';
import '../design/xicore_design.dart';
import '../life/sensitive_apps.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import '../widgets/tr_text.dart';

/// 敏感 App 名单（点选已装应用）：勾上的 App 角色不会读屏、截图、
/// 点按或打开。系统/支付类默认拦、删不掉；自己加的勾选保存。
///
/// 权限说明（界面里也明说）：只列桌面上能打开的应用（AndroidManifest
/// 的 queries 声明可见范围），没申请 QUERY_ALL_PACKAGES 全量
/// 应用列表权限；名单只存本机，并同步给手机操控的拦截名单，
/// 勾选本身不会打开任何应用。
class SensitiveAppsPage extends StatefulWidget {
  /// 测试注入：已装应用来源。为空走原生 installedApps。
  final Future<List<InstalledAppInfo>> Function()? loader;

  /// 测试注入：保存名单。为空走 AppPrefs + 原生 setPhoneBlocklist。
  final Future<bool> Function(String list)? saver;

  /// 初始已选（小写包名逗号串）；为空读 AppPrefs。
  final String? initial;

  const SensitiveAppsPage({super.key, this.loader, this.saver, this.initial});

  @override
  State<SensitiveAppsPage> createState() => _SensitiveAppsPageState();
}

class _SensitiveAppsPageState extends State<SensitiveAppsPage> {
  static const _ch = MethodChannel('xi/audio');

  /// 已勾选的自定义名单（小写包名）。查不到应用列表时也原样保留，
  /// 保存不会把以前选的清掉。
  late final Set<String> _selected;
  final _search = TextEditingController();
  final _manual = TextEditingController();
  List<InstalledAppInfo> _apps = const [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _advanced = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selected =
        customSensitiveApps(widget.initial ?? AppPrefs.I.sensitiveApps).toSet();
    _loadApps();
  }

  @override
  void dispose() {
    _search.dispose();
    _manual.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final apps = widget.loader != null
          ? await widget.loader!()
          : parseInstalledApps(await _ch.invokeMethod<List>('installedApps'));
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _loading = false;
        _loadFailed = apps.isEmpty;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final manual = _manual.text
        .split(RegExp(r'[\n,，]+'))
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toList();
    final bad = manual.where((e) => !isPackageName(e)).toList();
    if (bad.isNotEmpty) {
      setState(() => _error = '「${bad.first}」不像包名，包名长这样：com.example.app');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final list =
        customSensitiveApps([..._selected, ...manual].join(',')).join(',');
    // 没存上就明说并留在本页重试，不许关掉假报保存好了；
    // 原生名单没同步上也一样，再点一次保存会重存+重同步。
    final ok = widget.saver != null
        ? await widget.saver!(list)
        : await _saveReal(list);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error ??= '没存上，名单还是原来的，再点一次保存重试';
      });
      return;
    }
    Navigator.pop(context, true);
  }

  Future<bool> _saveReal(String list) async {
    if (!await AppPrefs.I.setSensitiveApps(list)) return false;
    try {
      await _ch.invokeMethod('setPhoneBlocklist', {'list': list});
    } catch (_) {
      _error = '存好了，但没同步到手机操控，再点一次保存重试';
      return false;
    }
    return true;
  }

  InstalledAppInfo? _appFor(String packageName) {
    final key = packageName.toLowerCase();
    for (final a in _apps) {
      if (a.key == key) return a;
    }
    return null;
  }

  Widget _appIcon(InstalledAppInfo? app, {bool locked = false}) {
    final xi = context.xi;
    final png = app?.iconPng;
    if (png != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Image.memory(png,
            width: 38,
            height: 38,
            fit: BoxFit.cover,
            // 图标字节坏了就占位，不能让一行图标把整个名单拖死
            errorBuilder: (_, __, ___) => Container(
                  width: 38,
                  height: 38,
                  color: xi.soft,
                  child: Icon(Icons.apps_rounded,
                      size: XiIconSize.md, color: xi.muted),
                )),
      );
    }
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: xi.soft,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(locked ? Icons.lock_outline_rounded : Icons.apps_rounded,
          size: XiIconSize.md, color: xi.muted),
    );
  }

  void _toggle(String key, bool on) {
    if (_busy) return;
    setState(() => on ? _selected.add(key) : _selected.remove(key));
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final lockedKeys = kLockedSensitiveApps.map((e) => e.toLowerCase()).toSet();
    // 默认名单不重复出现在点选列表里（它本来就拦、也勾不掉）
    final pickable = _apps.where((a) => !lockedKeys.contains(a.key)).toList();
    final visible = filterInstalledApps(pickable, _search.text)
      ..sort((a, b) {
        final sa = _selected.contains(a.key) ? 0 : 1;
        final sb = _selected.contains(b.key) ? 0 : 1;
        if (sa != sb) return sa - sb;
        return a.name.compareTo(b.name);
      });
    final q = _search.text.trim().toLowerCase();
    // 已选但列表里没有的（卸载了/手动加的/没查到）：明说并能取消，
    // 保存时不会悄悄丢掉。
    final missing = _selected
        .where((pkg) => _appFor(pkg) == null && (q.isEmpty || pkg.contains(q)))
        .toList()
      ..sort();

    return XiAuroraBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
            title: Text('敏感 App 名单',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    XiGroupCard(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const TideIconCircle(
                              child: Icon(Icons.shield_outlined,
                                  size: XiIconSize.sm)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '名单里的 App 角色不会读屏、截图、点按或打开。勾上就拦，取消就不拦。\n'
                              '这里只列桌面上能打开的应用，没申请看全部应用的权限；名单只存本机，勾选不会打开任何应用。',
                              style: TextStyle(
                                  fontSize: XiType.bodySmall,
                                  height: 1.55,
                                  color: xi.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                    XiSectionTitle(tr('默认就拦（系统和支付类，删不掉）'),
                        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8)),
                    XiGroupCard(
                      padding: const EdgeInsets.all(14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final pkg in kLockedSensitiveApps)
                            XiStatusPill(
                              sensitiveAppDisplayName(pkg, _apps),
                              icon: Icons.lock_outline_rounded,
                            ),
                        ],
                      ),
                    ),
                    XiSectionTitle(
                        '${tr('你自己加的')}（${tr('已选')} ${_selected.length} ${tr('个')}）',
                        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8)),
                    XiSearchField(
                      controller: _search,
                      hint: tr('搜应用名'),
                      onChanged: (_) => setState(() {}),
                      onClear: _search.text.isEmpty
                          ? null
                          : () {
                              _search.clear();
                              setState(() {});
                            },
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _loadFailed
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                            child: XiGroupCard(
                              padding: const EdgeInsets.all(18),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('没查到手机上装了哪些应用，以前选的还留着，不会丢。',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          fontSize: XiType.bodySmall,
                                          height: 1.55,
                                          color: xi.muted)),
                                  const SizedBox(height: 14),
                                  XiSecondaryButton(
                                      label: tr('再查一次'), onTap: _loadApps),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            itemCount: missing.length + visible.length,
                            itemBuilder: (context, i) {
                              final isFirst = i == 0;
                              final isLast =
                                  i == missing.length + visible.length - 1;
                              final Widget row;
                              if (i < missing.length) {
                                final pkg = missing[i];
                                row = XiListRow(
                                  leading: _appIcon(null),
                                  title: pkg,
                                  subtitle: tr('手机上没找到这个应用，还在名单里'),
                                  divider: !isLast,
                                  showChevron: false,
                                  trailing: Checkbox(
                                    value: true,
                                    onChanged: _busy
                                        ? null
                                        : (_) => _toggle(pkg, false),
                                  ),
                                  onTap: () => _toggle(pkg, false),
                                );
                              } else {
                                final app = visible[i - missing.length];
                                final checked = _selected.contains(app.key);
                                row = XiListRow(
                                  leading: _appIcon(app),
                                  title: app.name,
                                  subtitle: _advanced ? app.packageName : null,
                                  divider: !isLast,
                                  showChevron: false,
                                  trailing: Checkbox(
                                    value: checked,
                                    onChanged: _busy
                                        ? null
                                        : (v) => _toggle(app.key, v == true),
                                  ),
                                  onTap: () => _toggle(app.key, !checked),
                                );
                              }
                              // 整段列表一张分组卡：首尾圆角靠卡片裁剪，
                              // 行本身无模糊，滚动不卡。
                              return Container(
                                decoration: BoxDecoration(
                                  gradient: xiGlassGradient(
                                      dark: Theme.of(context).brightness ==
                                          Brightness.dark,
                                      tier: XiGlassTier.group),
                                  borderRadius: BorderRadius.vertical(
                                    top: isFirst
                                        ? const Radius.circular(XiRadius.group)
                                        : Radius.zero,
                                    bottom: isLast
                                        ? const Radius.circular(XiRadius.group)
                                        : Radius.zero,
                                  ),
                                  border: Border(
                                    left:
                                        BorderSide(color: xi.line, width: 0.8),
                                    right:
                                        BorderSide(color: xi.line, width: 0.8),
                                    top: isFirst
                                        ? BorderSide(color: xi.line, width: 0.8)
                                        : BorderSide.none,
                                    bottom: isLast
                                        ? BorderSide(color: xi.line, width: 0.8)
                                        : BorderSide.none,
                                  ),
                                ),
                                child: row,
                              );
                            },
                          ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                    16, 8, 16, 12 + MediaQuery.of(context).padding.bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 高级收纳：包名平时不露，手动补包名折叠在下面
                    XiGroupCard(
                      child: XiMenuList(
                        advancedLabel: tr('高级（手动补包名）'),
                        actions: [
                          XiMenuAction(
                            icon: Icons.keyboard_outlined,
                            label: tr('手动补没查到的应用'),
                            subtitle: tr('填包名，保存时一起加进名单'),
                            advanced: true,
                            onTap: () => setState(() => _advanced = !_advanced),
                          ),
                        ],
                      ),
                    ),
                    if (_advanced) ...[
                      const SizedBox(height: 10),
                      TextField(
                        controller: _manual,
                        minLines: 1,
                        maxLines: 3,
                        autocorrect: false,
                        enableSuggestions: false,
                        style: TextStyle(fontSize: XiType.body, color: xi.text),
                        decoration: InputDecoration(
                          hintText: 'com.example.app（一行一个）',
                          hintStyle: TextStyle(color: xi.muted),
                          filled: true,
                          fillColor: xi.soft,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(XiRadius.small),
                            borderSide: BorderSide(color: xi.line),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(XiRadius.small),
                            borderSide: BorderSide(color: xi.line),
                          ),
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!,
                          style: TextStyle(
                              fontSize: XiType.bodySmall, color: xi.danger)),
                    ],
                    const SizedBox(height: 12),
                    XiPrimaryButton(
                      label: _busy ? tr('保存中…') : tr('保存名单'),
                      expand: true,
                      onTap: _busy ? null : _save,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
