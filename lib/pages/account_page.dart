import 'dart:async';
import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _loading = true;
  String _err = '';
  bool _waiting = false;
  Timer? _poll;
  Map<String, dynamic>? _data;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.account();
      if (!mounted) return;
      setState(() {
        _data = j;
        _loading = false;
        _err = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = '$e';
        });
      }
    }
  }

  bool get _signedIn {
    final st = _data?['state'];
    final status = st is Map ? (st['status'] ?? '').toString() : '';
    return status.isNotEmpty && status != 'signed-out' && status != 'unauthenticated';
  }

  String get _name {
    final p = _data?['profile'];
    final v = p is Map ? p['value'] : null;
    return v is Map ? (v['name'] ?? '').toString() : '';
  }

  String get _contact {
    final p = _data?['profile'];
    final v = p is Map ? p['value'] : null;
    return v is Map ? (v['contact'] ?? '').toString() : '';
  }

  String get _balance {
    final b = _data?['balance'];
    final v = b is Map ? b['value'] : null;
    if (v is List) {
      return v
          .whereType<Map>()
          .map((e) => '${e['currency'] ?? ''} ${e['balance'] ?? ''}'.trim())
          .where((s) => s.isNotEmpty)
          .join(' / ');
    }
    return '';
  }

  Future<void> _startLogin() async {
    if (_waiting) return;
    try {
      final j = await XiApi.I.accountLogin();
      final st = j['state'];
      final attempt = st is Map ? st['attempt'] : null;
      final url = attempt is Map
          ? (attempt['authorizeUrl'] ?? attempt['url'] ?? '').toString()
          : '';
      if (url.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('没拿到登录地址，稍后再试')));
        }
        return;
      }
      await XiAudio.openUrl(url);
      if (!mounted) return;
      setState(() => _waiting = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('已在浏览器打开登录页，登录完这里会自动更新')));
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
        try {
          final a = await XiApi.I.account();
          final s = a['state'];
          final status = s is Map ? (s['status'] ?? '').toString() : '';
          if (status == 'credential-stored') {
            t.cancel();
            _poll = null;
            if (mounted) {
              setState(() {
                _waiting = false;
                _data = a;
              });
            }
          }
        } catch (_) {}
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('登录没成：$e')));
      }
    }
  }

  Future<void> _logout() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出账号？'),
        content: const Text('退完这里就不能用了，要重新登录。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('不退了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('退出')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await XiApi.I.accountLogout();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没退成：$e')));
      }
    }
  }

  Future<void> _open(String url) => XiAudio.openUrl(url);

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final links = _data?['state'] is Map ? (_data!['state'] as Map)['links'] : null;
    final usage = links is Map ? (links['usageUrl'] ?? '').toString() : '';
    final topup = links is Map ? (links['topUpUrl'] ?? '').toString() : '';
    return Scaffold(
      appBar: AppBar(title: const Text('账号')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('读不到：$_err', textAlign: TextAlign.center, style: TextStyle(color: xi.muted)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      elevation: 0,
                      color: xi.surface,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: xi.line, width: 0.6)),
                      child: Column(
                        children: [
                          ListTile(
                            leading: Icon(Icons.account_circle_outlined, color: xi.primary),
                            title: const Text('DeepSeek 账号'),
                            subtitle: Text(_signedIn ? '已登录' : '没登录',
                                style: TextStyle(fontSize: 12, color: xi.muted)),
                          ),
                          if (_signedIn && _name.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            ListTile(title: const Text('名字'), trailing: Text(_name)),
                          ],
                          if (_signedIn && _contact.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            ListTile(title: const Text('手机'), trailing: Text(_contact)),
                          ],
                          if (_signedIn && _balance.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            ListTile(title: const Text('余额'), trailing: Text(_balance)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_signedIn)
                      Row(
                        children: [
                          if (usage.isNotEmpty)
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => _open(usage),
                                child: const Text('查看用量'),
                              ),
                            ),
                          if (usage.isNotEmpty && topup.isNotEmpty) const SizedBox(width: 10),
                          if (topup.isNotEmpty)
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => _open(topup),
                                child: const Text('去充值'),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 20),
                    if (_signedIn)
                      OutlinedButton(
                        onPressed: _logout,
                        style: OutlinedButton.styleFrom(foregroundColor: xi.danger),
                        child: const Text('退出登录'),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('还没登录？点下面这个按钮，会在浏览器里打开 DeepSeek 登录页。'),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _waiting ? null : _startLogin,
                            child: Text(_waiting ? '等你在浏览器里登录…' : '登录 DeepSeek 账号'),
                          ),
                        ],
                      ),
                    const SizedBox(height: 10),
                    TextButton(onPressed: _load, child: const Text('刷新')),
                  ],
                ),
    );
  }
}
