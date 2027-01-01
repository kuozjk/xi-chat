import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../picker/xi_picker.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../widgets/tr_text.dart';

/// 密码本：列表 / 搜索 / 新增 / 加密导出导入。验证通过前什么都不能动。
/// 密码存本机 Keystore 加密保险箱，默认隐藏，点开一条才看；
/// 不发给模型、不进聊天记录/记忆。复制后原生 30 秒自动清剪贴板。
class PasswordVaultPage extends StatefulWidget {
  const PasswordVaultPage({super.key});

  @override
  State<PasswordVaultPage> createState() => _PasswordVaultPageState();
}

class _PasswordVaultPageState extends State<PasswordVaultPage>
    with WidgetsBindingObserver {
  static const _ch = MethodChannel('xi/audio');
  final _search = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _verified = false;
  bool _noLock = false; // 手机没设锁屏：验证根本无从谈起，明说不假装
  String _query = '';
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ch.invokeMethod('setSecureScreen', {'on': true}).catchError((_) => null);
    _verifyThenLoad();
  }

  @override
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切后台/锁屏回来重新验证，不让已打开的密码本一直敞着
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        _verified) {
      setState(() {
        _verified = false;
        _items = [];
        _loading = true;
      });
      _verifyThenLoad();
    }
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    _ch.invokeMethod('setSecureScreen', {'on': false}).catchError((_) => null);
    super.dispose();
  }

  Future<void> _verifyThenLoad() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _noLock = false;
      });
    }
    bool secure = true;
    try {
      secure = await _ch.invokeMethod<bool>('deviceSecure') != false;
    } catch (_) {}
    if (!secure) {
      // 没锁屏就没法验证身份：停在这一页明说，给去设锁屏的路，
      // 不能只报「没验证通过」就把人赶走，也不能放行新增/导出
      if (mounted) {
        setState(() {
          _loading = false;
          _noLock = true;
          _verified = false;
        });
      }
      return;
    }
    bool ok = false;
    try {
      ok = await _ch.invokeMethod<bool>('verifyDevice') == true;
    } catch (_) {
      ok = false; // 验证不了就不打开，不假装通过
    }
    if (!ok) {
      if (mounted) {
        setState(() {
          _loading = false;
          _verified = false;
        });
        _snack('没验证通过，密码本先不打开');
      }
      return;
    }
    if (mounted) setState(() => _verified = true);
    await _load();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    try {
      final r = await _ch.invokeMethod<List>('vaultList');
      if (!mounted || gen != _loadGen) return;
      final items = (r ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final seen = <String>{};
      items.retainWhere((m) => seen.add((m['id'] ?? '').toString()));
      items.sort((a, b) => (a['site'] ?? '')
          .toString()
          .toLowerCase()
          .compareTo((b['site'] ?? '').toString().toLowerCase()));
      setState(() {
        _items = items;
        _loading = false;
        _loadFailed = false;
      });
    } catch (_) {
      if (mounted && gen == _loadGen) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  List<Map<String, dynamic>> get _shown {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items
        .where((m) =>
            (m['site'] ?? '').toString().toLowerCase().contains(q) ||
            (m['username'] ?? '').toString().toLowerCase().contains(q) ||
            (m['note'] ?? '').toString().toLowerCase().contains(q))
        .toList();
  }

  void _snack(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  Future<void> _copy(String id) async {
    try {
      final ok = await _ch.invokeMethod<bool>('vaultCopy', {'id': id});
      _snack(ok == true ? '密码复制了，30 秒后自动清掉剪贴板' : '没复制成');
    } catch (_) {
      _snack('没复制成，再试一次');
    }
  }

  Future<void> _add() => _entry(null);

  Future<void> _edit(Map<String, dynamic> m) => _entry(m);

  /// 新增/编辑共用弹窗。编辑时密码不预填、不填就不改；
  /// 保存后回读列表验落盘，对上了才报存好。
  Future<void> _entry(Map<String, dynamic>? existing) async {
    if (!_verified) {
      _snack(_noLock ? '先给手机设个锁屏，才能用密码本' : '先验证是你，才能记密码');
      return;
    }
    final editing = existing != null;
    final site = TextEditingController(
        text: editing ? (existing['site'] ?? '').toString() : '');
    final user = TextEditingController(
        text: editing ? (existing['username'] ?? '').toString() : '');
    final pass = TextEditingController();
    final note = TextEditingController(
        text: editing ? (existing['note'] ?? '').toString() : '');
    var obscure = true;
    var saving = false;
    String? error;
    final saved = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final xi = ctx.xi;
          Widget field(String label, TextEditingController c,
              {bool secret = false, String hint = ''}) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        fontSize: XiType.label,
                        fontWeight: FontWeight.w600,
                        color: xi.muted)),
                const SizedBox(height: XiSpace.xs),
                TextField(
                  controller: c,
                  obscureText: secret && obscure,
                  decoration: InputDecoration(
                    hintText: hint,
                    suffixIcon: secret
                        ? IconButton(
                            tooltip: obscure ? '看一眼' : '藏起来',
                            icon: Icon(
                                obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: XiIconSize.md),
                            onPressed: () => setLocal(() => obscure = !obscure),
                          )
                        : null,
                  ),
                ),
              ],
            );
          }

          return XiDialog(
            icon: Icons.lock_outline_rounded,
            title: Text(editing ? '改这条密码' : '记一条密码'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field('网站 / 应用', site, hint: '比如 邮箱'),
                const SizedBox(height: XiSpace.md),
                field('账号', user, hint: '登录用的账号'),
                const SizedBox(height: XiSpace.md),
                field('密码', pass, secret: true, hint: editing ? '不填就不改密码' : ''),
                const SizedBox(height: XiSpace.md),
                field('备注', note, hint: '比如 密保问题、注册邮箱，可不填'),
                if (error != null) ...[
                  const SizedBox(height: XiSpace.sm),
                  Text(error!,
                      style:
                          TextStyle(fontSize: XiType.label, color: xi.danger)),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: saving ? null : () => Navigator.pop(ctx, false),
                  child: const Text('算了')),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (site.text.trim().isEmpty) {
                          setLocal(() => error = '先写网站或应用名');
                          return;
                        }
                        if (!editing && pass.text.isEmpty) {
                          setLocal(() => error = '密码还没填');
                          return;
                        }
                        setLocal(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await _ch.invokeMethod(
                              editing ? 'vaultUpdate' : 'vaultAdd', {
                            if (editing) 'id': existing['id'],
                            'site': site.text.trim(),
                            'username': user.text.trim(),
                            'password': pass.text,
                            'note': note.text.trim(),
                          });
                          // 回读验落盘：列表里真有改后的这条才算存好
                          final r = await _ch.invokeMethod<List>('vaultList');
                          final items = (r ?? const [])
                              .whereType<Map>()
                              .map((e) => Map<String, dynamic>.from(e))
                              .toList();
                          final landed = items.any((m) =>
                              (!editing ||
                                  (m['id'] ?? '').toString() ==
                                      (existing['id'] ?? '').toString()) &&
                              (m['site'] ?? '').toString() ==
                                  site.text.trim() &&
                              (m['username'] ?? '').toString() ==
                                  user.text.trim() &&
                              (m['note'] ?? '').toString() == note.text.trim());
                          if (!landed) {
                            setLocal(() {
                              saving = false;
                              error = '没存上，读回来还是旧的，再试一次';
                            });
                            return;
                          }
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (_) {
                          setLocal(() {
                            saving = false;
                            error = '没存上，再试一次';
                          });
                        }
                      },
                child: Text(saving ? '存着…' : '存起来'),
              ),
            ],
          );
        },
      ),
    );
    // 等弹窗退出动画走完再释放，免得动画里还在用控制器
    Future.delayed(const Duration(milliseconds: 400), () {
      site.dispose();
      user.dispose();
      pass.dispose();
      note.dispose();
    });
    if (saved == true) {
      await _load();
      _snack(editing ? '改好了，只在本机加密保险箱里' : '存好了，只在本机加密保险箱里');
    }
  }

  /// 导出/导入共用的口令弹窗。导出要输两遍防打错，导入输一遍。
  Future<String?> _passDialog({required bool confirm}) async {
    final pass = TextEditingController();
    final again = TextEditingController();
    String? error;
    final result = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final xi = ctx.xi;
          Widget field(String label, TextEditingController c) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: XiType.label,
                          fontWeight: FontWeight.w600,
                          color: xi.muted)),
                  const SizedBox(height: XiSpace.xs),
                  TextField(controller: c, obscureText: true),
                ],
              );
          return XiDialog(
            icon: Icons.key_outlined,
            title: Text(confirm ? '给导出文件设个口令' : '输入导出时的口令'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                    confirm
                        ? '文件是加密的，导入时要这个口令。忘了就打不开，别和登录密码用同一个。'
                        : '口令不对就导入不了。',
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
                const SizedBox(height: XiSpace.md),
                field('口令（至少 8 位）', pass),
                if (confirm) ...[
                  const SizedBox(height: XiSpace.md),
                  field('再输一遍', again),
                ],
                if (error != null) ...[
                  const SizedBox(height: XiSpace.sm),
                  Text(error!,
                      style:
                          TextStyle(fontSize: XiType.label, color: xi.danger)),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
              FilledButton(
                onPressed: () {
                  if (pass.text.length < 8) {
                    setLocal(() => error = '口令至少 8 位');
                    return;
                  }
                  if (confirm && pass.text != again.text) {
                    setLocal(() => error = '两遍输的不一样');
                    return;
                  }
                  FocusManager.instance.primaryFocus?.unfocus();
                  Navigator.pop(ctx, pass.text);
                },
                child: const Text('好'),
              ),
            ],
          );
        },
      ),
    );
    // 等弹窗退出动画完全走完再释放，免得动画里还在用控制器
    Future.delayed(const Duration(seconds: 1), () {
      pass.dispose();
      again.dispose();
    });
    return result;
  }

  Future<void> _export() async {
    if (!_verified) {
      _snack('先验证是你，才能导出');
      return;
    }
    if (_items.isEmpty) {
      _snack('还没有密码可导出');
      return;
    }
    final pass = await _passDialog(confirm: true);
    if (pass == null || !mounted) return;
    try {
      final sealed =
          await _ch.invokeMethod<String>('vaultExport', {'pass': pass});
      if (sealed == null || sealed.isEmpty) throw Exception('empty');
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': 'xicore-vault-export.json',
        'content': sealed,
        'mime': 'application/json',
      });
      _snack(ok == true ? '加密导出了，口令别忘' : '没保存成');
    } catch (_) {
      _snack('导出没成，再试一次');
    }
  }

  Future<void> _import() async {
    if (!_verified) {
      _snack('先验证是你，才能导入');
      return;
    }
    Map<String, dynamic>? picked;
    try {
      picked = await XiPicker.pick('file');
    } on XiPickerException catch (e) {
      _snack(e.message);
      return;
    }
    if (picked == null || !mounted) return;
    String data;
    try {
      data = utf8.decode(base64Decode((picked['base64'] ?? '').toString()));
    } catch (_) {
      _snack('这个文件读不出来，换导出的那个文件试试');
      return;
    }
    final pass = await _passDialog(confirm: false);
    if (pass == null || !mounted) return;
    try {
      final added = await _ch
          .invokeMethod<int>('vaultImport', {'pass': pass, 'data': data});
      await _load();
      _snack('导入了 ${added ?? 0} 条（重复的跳过了）');
    } catch (_) {
      _snack('口令不对或文件损坏，没导入');
    }
  }

  Future<void> _detail(Map<String, dynamic> m) async {
    final id = (m['id'] ?? '').toString();
    String? revealed;
    var revealing = false;
    Timer? hideTimer;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final xi = ctx.xi;
          Future<void> toggle() async {
            if (revealed != null) {
              hideTimer?.cancel();
              setLocal(() => revealed = null);
              return;
            }
            if (revealing) return;
            setLocal(() => revealing = true);
            try {
              final p =
                  await _ch.invokeMethod<String>('vaultReveal', {'id': id});
              if (!ctx.mounted) return;
              setLocal(() {
                revealed = p ?? '';
                revealing = false;
              });
              hideTimer?.cancel();
              hideTimer = Timer(const Duration(seconds: 15), () {
                if (ctx.mounted) setLocal(() => revealed = null);
              });
            } catch (_) {
              if (ctx.mounted) setLocal(() => revealing = false);
              _snack('没打开，再试一次');
            }
          }

          final username = (m['username'] ?? '').toString();
          final note = (m['note'] ?? '').toString();
          return XiDialog(
            icon: Icons.key_outlined,
            title: Text((m['site'] ?? '').toString()),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (username.isNotEmpty) ...[
                  Text('账号',
                      style: TextStyle(
                          fontSize: XiType.label,
                          fontWeight: FontWeight.w600,
                          color: xi.muted)),
                  const SizedBox(height: XiSpace.xs),
                  Text(username,
                      style: TextStyle(fontSize: XiType.body, color: xi.text)),
                  const SizedBox(height: XiSpace.md),
                ],
                Text('密码',
                    style: TextStyle(
                        fontSize: XiType.label,
                        fontWeight: FontWeight.w600,
                        color: xi.muted)),
                const SizedBox(height: XiSpace.xs),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        revealed ?? '••••••••',
                        style: TextStyle(
                            fontSize: XiType.emphasis,
                            letterSpacing: revealed == null ? 2 : 0,
                            color: xi.text),
                      ),
                    ),
                    IconButton(
                      tooltip: revealed == null ? '看一眼' : '藏起来',
                      icon: Icon(
                          revealed == null
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: XiIconSize.md,
                          color: xi.muted),
                      onPressed: revealing ? null : toggle,
                    ),
                  ],
                ),
                Text(revealed == null ? '默认藏着，点眼睛才看，15 秒后自动藏回去' : '15 秒后自动藏回去',
                    style:
                        TextStyle(fontSize: XiType.caption, color: xi.muted)),
                if (note.isNotEmpty) ...[
                  const SizedBox(height: XiSpace.md),
                  Text('备注',
                      style: TextStyle(
                          fontSize: XiType.label,
                          fontWeight: FontWeight.w600,
                          color: xi.muted)),
                  const SizedBox(height: XiSpace.xs),
                  Text(note,
                      style: TextStyle(fontSize: XiType.body, color: xi.text)),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _edit(m);
                },
                child: const Text('编辑'),
              ),
              TextButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _delete(m);
                },
                child: Text('删掉', style: TextStyle(color: xi.danger)),
              ),
              FilledButton(
                onPressed: () => _copy(id),
                child: const Text('复制密码'),
              ),
            ],
          );
        },
      ),
    );
    hideTimer?.cancel();
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline_rounded,
        danger: true,
        title: const Text('删掉这条密码？'),
        content: Text(
            '${m['site'] ?? ''}${(m['username'] ?? '').toString().isEmpty ? '' : ' · ${m['username']}'}，删了找不回。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('vaultDelete', {'id': m['id']});
      await _load();
      final gone =
          !_items.any((e) => (e['id'] ?? '').toString() == '${m['id']}');
      _snack(gone ? '删掉了' : '没删掉，这条还在，再试一次');
    } catch (_) {
      _snack('没删成，再试一次');
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final shown = _shown;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('密码本')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
              XiSpace.page, XiSpace.sm, XiSpace.page, XiSpace.xxl),
          children: [
            TideCard(
              padding: const EdgeInsets.all(XiSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _loading
                              ? '正在验证…'
                              : _verified
                                  ? '共 ${_items.length} 条'
                                  : '还没打开',
                          style: TextStyle(
                              fontSize: XiType.emphasis,
                              fontWeight: FontWeight.w700,
                              color: xi.text),
                        ),
                      ),
                      const TideCapsuleTag('本机加密', small: true),
                    ],
                  ),
                  const SizedBox(height: XiSpace.xs),
                  Text('只存本机，不发给模型；复制后 30 秒自动清剪贴板',
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                  const SizedBox(height: XiSpace.md),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          enabled: _verified,
                          onChanged: (v) => setState(() => _query = v),
                          decoration: InputDecoration(
                            hintText: '搜网站或账号',
                            prefixIcon: Icon(Icons.search_rounded,
                                size: XiIconSize.md, color: xi.muted),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空搜索',
                                    icon: Icon(Icons.close_rounded,
                                        size: XiIconSize.sm, color: xi.muted),
                                    onPressed: () {
                                      _search.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: XiSpace.sm),
                      TidePillButton(
                          label: '新增',
                          primary: _verified,
                          onTap: _verified ? _add : null),
                    ],
                  ),
                  const SizedBox(height: XiSpace.sm),
                  Row(
                    children: [
                      Expanded(
                        child: TidePillButton(
                            label: '加密导出',
                            small: true,
                            primary: false,
                            onTap: _verified ? _export : null),
                      ),
                      const SizedBox(width: XiSpace.sm),
                      Expanded(
                        child: TidePillButton(
                            label: '导入',
                            small: true,
                            primary: false,
                            onTap: _verified ? _import : null),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: XiSpace.md),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(XiSpace.xxl),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (!_verified)
              TideCard(
                padding: const EdgeInsets.all(XiSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                        _noLock
                            ? Icons.lock_open_outlined
                            : Icons.fingerprint_rounded,
                        size: XiIconSize.lg,
                        color: xi.muted),
                    const SizedBox(height: XiSpace.sm),
                    Text(
                        _noLock
                            ? '手机还没设锁屏，密码本没法验证是你，先不打开。去系统设置设个锁屏密码/指纹，回来点重试。'
                            : '还没验证是你，密码、新增、导出都先锁着。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: XiType.bodySmall, color: xi.muted)),
                    const SizedBox(height: XiSpace.md),
                    if (_noLock) ...[
                      TidePillButton(
                          label: '去设锁屏',
                          small: true,
                          onTap: () => _ch
                              .invokeMethod('openSecuritySettings')
                              .catchError((_) => null)),
                      const SizedBox(height: XiSpace.sm),
                    ],
                    TidePillButton(
                        label: _noLock ? '设好了，重试' : '重新验证',
                        small: true,
                        primary: false,
                        onTap: _verifyThenLoad),
                  ],
                ),
              )
            else if (_loadFailed)
              TideCard(
                padding: const EdgeInsets.all(XiSpace.lg),
                child: Column(
                  children: [
                    Text('密码本没打开',
                        style:
                            TextStyle(fontSize: XiType.body, color: xi.text)),
                    const SizedBox(height: XiSpace.md),
                    TidePillButton(
                        label: '重试',
                        small: true,
                        onTap: () {
                          setState(() => _loading = true);
                          _load();
                        }),
                  ],
                ),
              )
            else if (shown.isEmpty)
              TideCard(
                padding: const EdgeInsets.all(XiSpace.xxl),
                child: Column(
                  children: [
                    Icon(Icons.lock_outline_rounded,
                        size: XiIconSize.lg, color: xi.muted),
                    const SizedBox(height: XiSpace.sm),
                    Text(_items.isEmpty ? '还没存密码' : '没搜到，换个词试试',
                        style:
                            TextStyle(fontSize: XiType.body, color: xi.muted)),
                    if (_items.isEmpty) ...[
                      const SizedBox(height: XiSpace.md),
                      TidePillButton(label: '记第一条', small: true, onTap: _add),
                    ],
                  ],
                ),
              )
            else
              TideCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var i = 0; i < shown.length; i++) ...[
                      if (i > 0)
                        Divider(
                            height: 1,
                            indent: XiSpace.lg,
                            endIndent: XiSpace.lg,
                            color: xi.line),
                      _row(shown[i]),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(Map<String, dynamic> m) {
    final xi = context.xi;
    final site = (m['site'] ?? '').toString();
    final username = (m['username'] ?? '').toString();
    final note = (m['note'] ?? '').toString();
    return InkWell(
      onTap: () => _detail(m),
      borderRadius: BorderRadius.circular(XiRadius.card),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: XiSpace.lg, vertical: XiSpace.md),
        child: Row(
          children: [
            const TideIconCircle(
              child: Icon(Icons.lock_outline_rounded),
            ),
            const SizedBox(width: XiSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(site,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: XiType.body,
                          fontWeight: FontWeight.w600,
                          color: xi.text)),
                  const SizedBox(height: 2),
                  Text(username.isEmpty ? '••••••••' : '$username · ••••••••',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: XiType.caption, color: xi.muted)),
                  if (note.isNotEmpty)
                    Text('备注：$note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: XiType.caption, color: xi.muted)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                size: XiIconSize.md, color: xi.muted),
          ],
        ),
      ),
    );
  }
}
