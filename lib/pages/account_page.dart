import 'dart:async';
import '../widgets/tr_text.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';
import 'model_page.dart';
import '../api/local_model_store.dart';
import '../api/model_provider.dart';

class AccountPage extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final ModelConfig? initialConfig;
  // 测试注入：删引擎钥匙 / 存本机配置 / 回读本机配置，生产走真实接口
  final Future<void> Function(ModelConfig config)? engineKeyDeleter;
  final Future<void> Function(ModelConfig config)? localConfigSaver;
  final Future<ModelConfig?> Function()? localConfigLoader;
  const AccountPage(
      {super.key,
      this.initialData,
      this.initialConfig,
      this.engineKeyDeleter,
      this.localConfigSaver,
      this.localConfigLoader});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  bool _loading = true;
  String _err = '';
  bool _waiting = false;
  Timer? _poll;
  Map<String, dynamic>? _data;
  ModelConfig? _config;
  bool _deletingKey = false;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _data = widget.initialData;
    _config = widget.initialConfig;
    if (_data != null) {
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final loaded = await LocalModelStore.load();
    if (mounted && loaded != null) _config = loaded.$1;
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

  List<(String, String)> get _balanceRows {
    final b = _data?['balance'];
    final v = b is Map ? b['value'] : null;
    final rows = <(String, String)>[];
    if (v is List) {
      for (final e in v.whereType<Map>()) {
        final cur = (e['currency'] ?? '').toString();
        String money(Object? x) => x == null ? '' : '$cur $x'.trim();
        if (e['topped_up_balance'] != null) rows.add(('充值余额', money(e['topped_up_balance'])));
        if (e['granted_balance'] != null) rows.add(('赠送余额', money(e['granted_balance'])));
        if (rows.isEmpty && e['balance'] != null) rows.add(('余额', money(e['balance'])));
      }
    }
    return rows;
  }

  String get _maskedKey {
    final k = _config?.apiKey.trim() ?? '';
    if (k.isEmpty) return '';
    return k.length <= 8 ? '••••' : '${k.substring(0, 3)}…${k.substring(k.length - 4)}';
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 删引擎里这把钥匙并回读确认。找不到对应渠道时，
  /// DeepSeek 官方凭据仍单独删一遍（幂等），其余视为引擎里没有副本。
  Future<void> _deleteEngineKey(ModelConfig c) async {
    if (widget.engineKeyDeleter != null) {
      await widget.engineKeyDeleter!(c);
      return;
    }
    if (!XiApi.I.loggedIn) {
      throw Exception('引擎还没连上');
    }
    final j = await XiApi.I.channels();
    final channels = (j['channels'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final targets = <String>{};
    if (c.channelId.isNotEmpty) {
      targets.add(c.channelId);
    } else {
      final reusable = findReusableChannel(channels, c);
      if (reusable != null) targets.add((reusable['id'] ?? '').toString());
    }
    if (c.providerId == 'deepseek' &&
        (c.channelId == 'deepseek-official' || targets.isEmpty)) {
      targets.add('deepseek-official');
    }
    targets.remove('');
    targets.remove('deepseek-account');
    for (final id in targets) {
      try {
        await XiApi.I.channelDeleteKey(id);
      } catch (e) {
        // 渠道已不存在 = 那份凭据随渠道删过了，不算失败
        if (!'$e'.contains('没有这个渠道')) rethrow;
      }
    }
    // 回读确认：目标渠道的钥匙状态必须真的变成没钥匙
    final after = await XiApi.I.channels();
    final afterChannels = (after['channels'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    for (final ch in afterChannels) {
      if (targets.contains((ch['id'] ?? '').toString()) &&
          ch['keyConfigured'] == true) {
        throw Exception('引擎里还留着这把钥匙');
      }
    }
  }

  Future<void> _deleteKey() async {
    final c = _config;
    if (c == null || c.apiKey.isEmpty || _deletingKey) return;
    final yes = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.key_off_outlined,
        danger: true,
        title: const Text('删掉这把钥匙？'),
        content: const Text('本机和引擎里存的这把钥匙都会删掉，删完这个模型就不能用了，要重新填钥匙。账号余额不受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('删掉')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _deletingKey = true);
    // 先删引擎：失败就保留本机那份，用户连上引擎还能再删，不假报删完
    try {
      await _deleteEngineKey(c);
    } catch (e) {
      if (mounted) setState(() => _deletingKey = false);
      _snack('引擎里的钥匙没删掉（${e.toString().replaceFirst('Exception: ', '')}），本机这份先留着，连上引擎再删一次');
      return;
    }
    // 再删本机并回读验落盘
    final oldKey = c.apiKey;
    c.apiKey = '';
    try {
      if (widget.localConfigSaver != null) {
        await widget.localConfigSaver!(c);
      } else {
        await LocalModelStore.save(c, pendingSync: false);
      }
      ModelConfig? back;
      if (widget.localConfigLoader != null) {
        back = await widget.localConfigLoader!();
      } else if (widget.localConfigSaver == null) {
        back = (await LocalModelStore.load())?.$1;
      } else {
        back = c;
      }
      if (back != null && back.apiKey.isNotEmpty) {
        throw Exception('回读发现钥匙还在');
      }
    } catch (e) {
      c.apiKey = oldKey;
      if (mounted) setState(() => _deletingKey = false);
      _snack('引擎里的钥匙删掉了，但本机这份没删成（${e.toString().replaceFirst('Exception: ', '')}），再点一次删掉');
      return;
    }
    if (!mounted) return;
    setState(() => _deletingKey = false);
    _snack('钥匙删掉了，本机和引擎里都没有了');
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
        content: const Text('退完账号就不能用了，要重新登录。本机填的模型钥匙还在，不受影响。'),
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
                      TextButton(onPressed: _load, child: const Text('重试连接')),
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
                            subtitle: _signedIn ? '已登录' : (_status.isEmpty || _status == 'signed-out' || _status == 'unauthenticated' ? '没登录' : '登录还没完成'),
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
                          if (_signedIn)
                            for (final row in _balanceRows) ...[
                              Divider(height: 1, color: xi.line),
                              TideListTile(
                                leading: TideIconCircle(
                                    child: Icon(
                                        Icons.account_balance_wallet_outlined,
                                        size: 18,
                                        color: xi.primary)),
                                title: row.$1,
                                trailingText: row.$2,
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
                    const SizedBox(height: 14),
                    TideSectionTitle('你的钥匙',
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6)),
                    TideCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(children: [
                        TideListTile(
                          leading: TideIconCircle(
                              child: Icon(Icons.key_outlined,
                                  size: 18, color: xi.primary)),
                          title: _config == null
                              ? '还没填钥匙'
                              : '${providerOf(_config!.providerId).name} 钥匙',
                          subtitle: _maskedKey.isEmpty
                              ? '填了才能用这个模型，费用走你自己的账号'
                              : '$_maskedKey · 本机和引擎里各存一份',
                          trailingText: _maskedKey.isEmpty ? '去填' : '管理',
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => const ModelPage())),
                        ),
                        if (_maskedKey.isNotEmpty) ...[
                          Divider(height: 1, color: xi.line),
                          TideListTile(
                            leading: TideIconCircle(
                                child: Icon(Icons.key_off_outlined,
                                    size: 18, color: xi.danger)),
                            title: '删掉这把钥匙',
                            subtitle: _deletingKey ? '正在删本机和引擎里的钥匙…' : '本机和引擎里的都删，删完要重新填',
                            onTap: _deletingKey ? null : _deleteKey,
                          ),
                        ],
                      ]),
                    ),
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
