import 'dart:async';
import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'model_page.dart';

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

  String get _status {
    final st = _data?['state'];
    return st is Map ? (st['status'] ?? '').toString() : '';
  }

  // 只有凭据真的存好了才算登录；pending/authorizing 之类不能假报已登录
  bool get _signedIn =>
      const {'credential-stored', 'signed-in', 'authenticated'}
          .contains(_status);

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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已在浏览器打开登录页，登录完这里会自动更新')));
      _poll?.cancel();
      var tries = 0;
      _poll = Timer.periodic(const Duration(seconds: 3), (t) async {
        tries++;
        // 最多等 3 分钟，超时就停，别无限轮询装“等你登录”
        if (tries > 60) {
          t.cancel();
          _poll = null;
          if (mounted) {
            setState(() => _waiting = false);
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('等了 3 分钟还没登录上，先不等的；登完点刷新就行')));
          }
          return;
        }
        try {
          final a = await XiApi.I.account();
          final st = a['state'];
          final status = st is Map ? (st['status'] ?? '').toString() : '';
          if (const {'credential-stored', 'signed-in', 'authenticated'}
              .contains(status)) {
            t.cancel();
            _poll = null;
            if (mounted) {
              setState(() {
                _waiting = false;
                _data = a;
              });
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('登录好了')));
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
    final yes = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.logout_rounded,
        danger: true,
        title: const Text('退出账号？'),
        content: const Text('退完这里就不能用了，要重新登录。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('不退了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('退出')),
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
    final links =
        _data?['state'] is Map ? (_data!['state'] as Map)['links'] : null;
    final usage = links is Map ? (links['usageUrl'] ?? '').toString() : '';
    final topup = links is Map ? (links['topUpUrl'] ?? '').toString() : '';
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('账号')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _err.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('账号这会儿读不到：$_err\n不用等引擎，可以先填自己的模型钥匙。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: xi.muted)),
                      const SizedBox(height: 14),
                      FilledButton(
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => const ModelPage())),
                          child: const Text('先配模型')),
                      TextButton(onPressed: _load, child: const Text('重新连接')),
                    ]),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  children: [
                    TideSectionTitle('账号',
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
                    TideCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        children: [
                          TideListTile(
                            leading: TideIconCircle(
                                child: Icon(Icons.account_circle_outlined,
                                    size: 18, color: xi.primary)),
                            title: 'DeepSeek 账号',
                            subtitle: _signedIn ? '已登录' : (_status.isEmpty || _status == 'signed-out' || _status == 'unauthenticated' ? '没登录' : '登录还没完成（$_status）'),
                          ),
                          if (_signedIn && _name.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            TideListTile(
                              leading: TideIconCircle(
                                  child: Icon(Icons.person_outline,
                                      size: 18, color: xi.primary)),
                              title: '名字',
                              trailingText: _name,
                            ),
                          ],
                          if (_signedIn && _contact.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            TideListTile(
                              leading: TideIconCircle(
                                  child: Icon(Icons.phone_android_outlined,
                                      size: 18, color: xi.primary)),
                              title: '手机',
                              trailingText: _contact,
                            ),
                          ],
                          if (_signedIn && _balance.isNotEmpty) ...[
                            Divider(height: 1, color: xi.line),
                            TideListTile(
                              leading: TideIconCircle(
                                  child: Icon(
                                      Icons.account_balance_wallet_outlined,
                                      size: 18,
                                      color: xi.primary)),
                              title: '余额',
                              trailingText: _balance,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_signedIn) ...[
                      if (usage.isNotEmpty || topup.isNotEmpty)
                        Row(
                          children: [
                            if (usage.isNotEmpty)
                              Expanded(
                                child: TidePillButton(
                                    label: '查看用量',
                                    primary: false,
                                    onTap: () => _open(usage)),
                              ),
                            if (usage.isNotEmpty && topup.isNotEmpty)
                              const SizedBox(width: 10),
                            if (topup.isNotEmpty)
                              Expanded(
                                child: TidePillButton(
                                    label: '去充值',
                                    primary: false,
                                    onTap: () => _open(topup)),
                              ),
                          ],
                        ),
                      const SizedBox(height: 14),
                      Center(
                        child: TidePillButton(
                            label: '退出登录',
                            primary: false,
                            danger: true,
                            onTap: _logout),
                      ),
                    ] else ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '还没登录？点下面这个按钮，会在浏览器里打开 DeepSeek 登录页。',
                          style: TextStyle(
                              fontSize: 12, height: 1.5, color: xi.muted),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Center(
                        child: TidePillButton(
                          label: _waiting ? '等你在浏览器里登录…' : '登录 DeepSeek 账号',
                          onTap: _waiting ? null : _startLogin,
                        ),
                      ),
                      if (_waiting)
                        Center(
                          child: TextButton(
                            onPressed: () {
                              _poll?.cancel();
                              _poll = null;
                              setState(() => _waiting = false);
                            },
                            child: const Text('不等了'),
                          ),
                        ),
                    ],
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        onPressed: _load,
                        child: Text('刷新', style: TextStyle(color: xi.primary)),
                      ),
                    ),
                  ],
                ),
    ));
  }
}
