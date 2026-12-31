import 'dart:async';

import 'package:flutter/services.dart';

import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../widgets/tr_text.dart';

/// 密码本：只留列表 / 搜索 / 新增。
/// 密码存本机 Keystore 加密保险箱，默认隐藏，点开一条才看；
/// 不发给模型、不进聊天记录/记忆。复制后原生 30 秒自动清剪贴板。
class PasswordVaultPage extends StatefulWidget {
  const PasswordVaultPage({super.key});

  @override
  State<PasswordVaultPage> createState() => _PasswordVaultPageState();
}

class _PasswordVaultPageState extends State<PasswordVaultPage> {
  static const _ch = MethodChannel('xi/audio');
  final _search = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _loadFailed = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _ch.invokeMethod('setSecureScreen', {'on': true}).catchError((_) => null);
    _verifyThenLoad();
  }

  @override
  void dispose() {
    _search.dispose();
    _ch.invokeMethod('setSecureScreen', {'on': false}).catchError((_) => null);
    super.dispose();
  }

  Future<void> _verifyThenLoad() async {
    bool ok = false;
    try {
      ok = await _ch.invokeMethod<bool>('verifyDevice') == true;
    } catch (_) {
      ok = false; // 验证不了就不打开，不假装通过
    }
    if (!ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('没验证通过，密码本先不打开')));
        Navigator.of(context).maybePop();
      }
      return;
    }
    await _load();
  }

  Future<void> _load() async {
    try {
      final r = await _ch.invokeMethod<List>('vaultList');
      if (!mounted) return;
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
      if (mounted) {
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
            (m['username'] ?? '').toString().toLowerCase().contains(q))
        .toList();
  }

  void _snack(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s)));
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

  Future<void> _add() async {
    final site = TextEditingController();
    final user = TextEditingController();
    final pass = TextEditingController();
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
                            onPressed: () =>
                                setLocal(() => obscure = !obscure),
                          )
                        : null,
                  ),
                ),
              ],
            );
          }

          return XiDialog(
            icon: Icons.lock_outline_rounded,
            title: const Text('记一条密码'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field('网站 / 应用', site, hint: '比如 邮箱'),
                const SizedBox(height: XiSpace.md),
                field('账号', user, hint: '登录用的账号'),
                const SizedBox(height: XiSpace.md),
                field('密码', pass, secret: true),
                if (error != null) ...[
                  const SizedBox(height: XiSpace.sm),
                  Text(error!,
                      style: TextStyle(
                          fontSize: XiType.label, color: xi.danger)),
                ],
              ],
            ),
            actions: [
              TextButton(
                  onPressed:
                      saving ? null : () => Navigator.pop(ctx, false),
                  child: const Text('算了')),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (site.text.trim().isEmpty) {
                          setLocal(() => error = '先写网站或应用名');
                          return;
                        }
                        if (pass.text.isEmpty) {
                          setLocal(() => error = '密码还没填');
                          return;
                        }
                        setLocal(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await _ch.invokeMethod('vaultAdd', {
                            'site': site.text.trim(),
                            'username': user.text.trim(),
                            'password': pass.text,
                            'note': '',
                          });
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
    });
    if (saved == true) {
      await _load();
      _snack('存好了，只在本机加密保险箱里');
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
                      style: TextStyle(
                          fontSize: XiType.body, color: xi.text)),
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
                Text(
                    revealed == null
                        ? '默认藏着，点眼睛才看，15 秒后自动藏回去'
                        : '15 秒后自动藏回去',
                    style: TextStyle(
                        fontSize: XiType.caption, color: xi.muted)),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('关闭')),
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
      _snack('删掉了');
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
                          _loading ? '正在打开…' : '共 ${_items.length} 条',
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
                      style: TextStyle(
                          fontSize: XiType.caption, color: xi.muted)),
                  const SizedBox(height: XiSpace.md),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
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
                      TidePillButton(label: '新增', onTap: _add),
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
            else if (_loadFailed)
              TideCard(
                padding: const EdgeInsets.all(XiSpace.lg),
                child: Column(
                  children: [
                    Text('密码本没打开',
                        style: TextStyle(
                            fontSize: XiType.body, color: xi.text)),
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
                        style: TextStyle(
                            fontSize: XiType.body, color: xi.muted)),
                    if (_items.isEmpty) ...[
                      const SizedBox(height: XiSpace.md),
                      TidePillButton(
                          label: '记第一条', small: true, onTap: _add),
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
            const SizedBox(height: XiSpace.md),
            AnimatedBuilder(
              animation: AppPrefs.I,
              builder: (context, _) => TideCard(
                padding: const EdgeInsets.symmetric(
                    horizontal: XiSpace.lg, vertical: XiSpace.xs),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('允许角色帮我记密码',
                      style: TextStyle(
                          fontSize: XiType.body, color: xi.text)),
                  subtitle: Text('关着时只能自己在这里添加',
                      style: TextStyle(
                          fontSize: XiType.caption, color: xi.muted)),
                  value: AppPrefs.I.allowPasswords,
                  onChanged: (v) => AppPrefs.I.setAllowPasswords(v),
                ),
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
                  Text(
                      username.isEmpty ? '••••••••' : '$username · ••••••••',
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
