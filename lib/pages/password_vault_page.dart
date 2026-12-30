import 'dart:convert';
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../picker/xi_picker.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 密码本：默认关；打开后密码存本机 Keystore 加密的保险箱，
/// 不发给模型、不进聊天记录/记忆。
class PasswordVaultPage extends StatefulWidget {
  const PasswordVaultPage({super.key});

  @override
  State<PasswordVaultPage> createState() => _PasswordVaultPageState();
}

class _PasswordVaultPageState extends State<PasswordVaultPage> {
  static const _ch = MethodChannel('xi/audio');
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    try { _ch.invokeMethod('setSecureScreen', {'on': true}); } catch (_) {}
    _verifyThenLoad();
  }

  Future<void> _verifyThenLoad() async {
    try {
      final ok = await _ch.invokeMethod<bool>('verifyDevice');
      if (ok != true) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('没验证通过，密码本先不打开')));
          Navigator.of(context).maybePop();
        }
        return;
      }
    } catch (_) {}
    await _load();
  }

  @override
  void dispose() {
    try { _ch.invokeMethod('setSecureScreen', {'on': false}); } catch (_) {}
    super.dispose();
  }

  Future<String?> _askPass(String title, {bool confirm = false}) async {
    final a = TextEditingController();
    final b = TextEditingController();
    return showGlassDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('这个口令就给备份文件加密用，忘了就打不开，别用太简单的。',
                style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
            const SizedBox(height: 8),
            TextField(
              controller: a,
              obscureText: true,
              decoration: const InputDecoration(hintText: '口令（至少 4 位）'),
            ),
            if (confirm) ...[
              const SizedBox(height: 8),
              TextField(
                controller: b,
                obscureText: true,
                decoration: const InputDecoration(hintText: '再输一次'),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('算了')),
          FilledButton(
            onPressed: () {
              final t = a.text;
              if (t.length < 4) return;
              if (confirm && t != b.text) return;
              Navigator.pop(ctx, t);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportVault() async {
    final pass = await _askPass('导出加密备份', confirm: true);
    if (pass == null || pass.isEmpty) return;
    try {
      final data = await _ch.invokeMethod<String>('vaultExport', {'pass': pass});
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': 'xi-vault-backup.txt',
        'content': data ?? '',
        'mime': 'text/plain',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(ok == true ? '加密备份存好了（换手机用它+口令就能恢复）' : '没保存成')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出没成：$e')));
      }
    }
  }

  Future<void> _importVault() async {
    final r = await XiPicker.pick('file');
    if (r == null || !mounted) return;
    try {
      final text = utf8.decode(base64Decode((r['base64'] ?? '').toString())).trim();
      if (text.isEmpty) return;
      final pass = await _askPass('导入加密备份');
      if (pass == null || pass.isEmpty) return;
      final added = await _ch.invokeMethod<int>('vaultImport', {'pass': pass, 'data': text});
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('恢复好了：新加了 ${added ?? 0} 条密码')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导入没成：口令不对或文件坏了')));
      }
    }
  }

  Future<void> _load() async {
    try {
      final r = await _ch.invokeMethod<List>('vaultList');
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
  }

  Future<void> _add() async {
    final site = TextEditingController();
    final user = TextEditingController();
    final pass = TextEditingController();
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('记一条密码'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: site, decoration: const InputDecoration(labelText: '网站 / 应用')),
              const SizedBox(height: 8),
              TextField(controller: user, decoration: const InputDecoration(labelText: '账号')),
              const SizedBox(height: 8),
              TextField(
                controller: pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: '密码'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('存起来')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('vaultAdd', {
        'site': site.text.trim(),
        'username': user.text.trim(),
        'password': pass.text,
        'note': '',
      });
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没存上：$e')));
      }
    }
  }

  Future<void> _copy(String id) async {
    try {
      final ok = await _ch.invokeMethod<bool>('vaultCopy', {'id': id});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(ok == true ? '密码复制了，30 秒后自动清掉剪贴板' : '没复制成')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没复制成：$e')));
      }
    }
  }

  Future<void> _delete(Map<String, dynamic> m) async {
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删掉这条密码？'),
        content: Text('${m['site'] ?? ''} · ${m['username'] ?? ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删掉')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _ch.invokeMethod('vaultDelete', {'id': m['id']});
      await _load();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(child: Scaffold(
      appBar: AppBar(
        title: const Text('密码本'),
        actions: [
          PopupMenuButton<String>(
            tooltip: '备份密码本',
            onSelected: (v) {
              if (v == 'export') _exportVault();
              if (v == 'import') _importVault();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'export', child: Text('导出加密备份')),
              PopupMenuItem(value: 'import', child: Text('导入加密备份')),
            ],
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: AppPrefs.I,
        builder: (context, _) {
          final allow = AppPrefs.I.allowPasswords;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              TideCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: const Text('允许帮我记密码', style: TextStyle(fontSize: 15)),
                  subtitle: Text('只存本机加密保险箱，不发给模型', style: TextStyle(fontSize: 11, color: xi.muted)),
                  value: allow,
                  onChanged: (v) => AppPrefs.I.setAllowPasswords(v),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                    '密码存在本机加密保险箱里（系统密钥库加密）：不会发给模型、不会出现在聊天记录和记忆里、不会进普通备份。复制后 30 秒自动清剪贴板。卸载或清数据后密码找不回。',
                    style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
              ),
              if (allow) ...[
                TideSectionTitle('已存密码', padding: const EdgeInsets.fromLTRB(8, 14, 8, 6)),
                if (_loading)
                  const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(child: Text('还没存密码', style: TextStyle(color: xi.muted))),
                  )
                else
                  for (final m in _items)
                    TideCard(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((m['site'] ?? '').toString(),
                                    style: TextStyle(
                                        fontSize: 14, fontWeight: FontWeight.w600, color: xi.text)),
                                if ((m['username'] ?? '').toString().isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text((m['username']).toString(),
                                        style: TextStyle(fontSize: 11, color: xi.muted)),
                                  ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => _copy((m['id'] ?? '').toString()),
                            child: const Text('复制密码'),
                          ),
                          IconButton(
                            tooltip: '删掉',
                            onPressed: () => _delete(m),
                            icon: Icon(Icons.delete_outline, size: 19, color: xi.muted),
                          ),
                        ],
                      ),
                    ),
                const SizedBox(height: 6),
                Center(
                  child: TidePillButton(label: '添加一条', small: true, onTap: _add),
                ),
              ],
            ],
          );
        },
      ),
    ));
  }
}
