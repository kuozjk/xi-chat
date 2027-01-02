import 'dart:convert';
import '../chat/model_error.dart';
import '../widgets/tr_text.dart';
import '../api/engine_status.dart';
import '../api/key_status.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../audio/xi_audio.dart';
import '../xi_paths.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/foreground_poll.dart';
import 'model_page.dart';
import '../api/local_model_store.dart';
import '../api/model_provider.dart';
import 'role_model_ui.dart';

class AccountPage extends StatefulWidget {
  final Map<String, dynamic>? initialData;
  final ModelConfig? initialConfig;
  // 测试注入：删引擎钥匙 / 存本机配置 / 回读本机配置，生产走真实接口
  final Future<void> Function(ModelConfig config)? engineKeyDeleter;
  final Future<void> Function(ModelConfig config)? localConfigSaver;
  final Future<ModelConfig?> Function()? localConfigLoader;
  // 测试注入：账号读取，生产走自动登录 + XiApi.account
  final Future<Map<String, dynamic>> Function()? accountLoader;
  const AccountPage(
      {super.key,
      this.initialData,
      this.initialConfig,
      this.engineKeyDeleter,
      this.localConfigSaver,
      this.localConfigLoader,
      this.accountLoader});

  // 上次真拉到的账号状态：进程内一份 + 落盘一份，重启进页面
  // 即时显示并标 stale 后台对齐；带引擎地址，换引擎作废不冒充。
  static Map<String, dynamic>? _lastData;
  static const _persistName = 'xi_account_last.json';

  static Map<String, dynamic>? _loadPersisted() {
    try {
      final raw = XiPaths.file(_persistName).readAsStringSync();
      final j = jsonDecode(raw);
      if (j is Map && j['base'] == XiApi.base && j['data'] is Map) {
        return Map<String, dynamic>.from(j['data'] as Map);
      }
    } catch (_) {}
    return null;
  }

  static void _persist(Map<String, dynamic> data) {
    XiPaths.writeVerified(
        _persistName, jsonEncode({'base': XiApi.base, 'data': data}));
  }

  static void _clearPersisted() {
    _lastData = null;
    try {
      XiPaths.file(_persistName)
          .delete()
          .catchError((_) => XiPaths.file(_persistName));
    } catch (_) {}
  }

  @visibleForTesting
  static void debugClearLastState() => _clearPersisted();

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String _err = '';
  bool _waiting = false;
  // 点了登录、还没拿到浏览器地址：按钮立刻变状态，不装没点。
  bool _startingLogin = false;
  ForegroundPoller? _poll;
  Map<String, dynamic>? _data;
  ModelConfig? _config;
  // 本机配置确认过没有：没确认过不许报「还没填钥匙」。
  bool _configKnown = false;
  bool _deletingKey = false;
  // 连接/钥匙状态只认 EngineStatus + KeyStatus 这一份统一来源；
  // _stale 表示下面账号数据是上次的、没拉到最新。
  bool _stale = true;
  bool _busy = false;
  bool _loadPending = false; // 加载中又重连/手动重试：排队补拉，不吞掉
  int _loadGen = 0; // 换引擎后旧请求结果作废
  final _staleRetry = StaleRetry();
  bool _configReloading = false;
  bool _configReloadPending = false;

  bool get _dataStale => _stale || !EngineStatus.I.isConnected;

  // 注入的 initialConfig 是预览/测试的上次状态，没有 loader 时
  // 不被本机空读覆盖；生产从不注入，走真实本机配置。
  bool get _configInjected =>
      widget.initialConfig != null && widget.localConfigLoader == null;

  @override
  void dispose() {
    _poll?.dispose();
    EngineStatus.I.removeListener(_onEngineStatus);
    KeyStatus.I.removeListener(_onKeyStatus);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _data = widget.initialData ?? AccountPage._lastData;
    _config = widget.initialConfig;
    _configKnown = widget.initialConfig != null;
    EngineStatus.I.addListener(_onEngineStatus);
    KeyStatus.I.addListener(_onKeyStatus);
    // 有上次状态也后台对齐，不再进门拉一次就定格：
    // 引擎重连、钥匙变化、从模型页回来都会再刷。
    if (_data == null) {
      final cached = AccountPage._loadPersisted();
      if (cached != null) {
        AccountPage._lastData = cached;
        _data = cached; // 即时显示，_stale 标对齐中，后台 _load 对齐
      }
    }
    _load();
  }

  void _onEngineStatus() {
    if (!mounted) return;
    if (EngineStatus.I.isChecking) {
      // 换了引擎地址：旧引擎的账号状态作废，重新确认，不假报。
      AccountPage._clearPersisted();
      _loadGen++;
      setState(() {
        _data = null;
        _err = '';
        _stale = true;
      });
      if (_busy) {
        _loadPending = true;
      } else {
        _load();
      }
      return;
    }
    setState(() {});
    if (EngineStatus.I.isConnected && _stale && !_busy) _load();
  }

  void _onKeyStatus() {
    if (!mounted) return;
    // 钥匙保存/删除/同步成了立刻刷新本页钥匙区，不用退出重进。
    setState(() {});
    _reloadLocalConfig();
  }

  Future<void> _reloadLocalConfig() async {
    if (_configInjected || _deletingKey) return;
    if (_configReloading) {
      _configReloadPending = true;
      return;
    }
    _configReloading = true;
    try {
      final ModelConfig? loaded;
      if (widget.localConfigLoader != null) {
        loaded = await widget.localConfigLoader!();
      } else {
        loaded = (await LocalModelStore.load())?.$1;
      }
      if (!mounted || _deletingKey) return;
      // 本机读回空、但已知有钥匙且统一状态没确认没钥匙：
      // 可能是读失败，保持上次已知，不假报钥匙没了。
      if (loaded == null &&
          (_config?.apiKey.isNotEmpty ?? false) &&
          KeyStatus.I.state != KeyState.missing) {
        return;
      }
      setState(() {
        _config = loaded;
        _configKnown = true;
      });
    } catch (_) {
      // 读不到保持上次已知；没已知过就继续「确认中」，不编结论。
    } finally {
      _configReloading = false;
      if (_configReloadPending && mounted) {
        _configReloadPending = false;
        _reloadLocalConfig();
      }
    }
  }

  Future<void> _load() async {
    if (_busy) {
      // 手动重试/重连撞上在途加载：排队真重试，不吞掉装没点。
      _loadPending = true;
      if (mounted) setState(() {});
      return;
    }
    _busy = true;
    final gen = ++_loadGen;
    if (mounted) setState(() {});
    // 本机钥匙和账号并行确认，钥匙区不等账号接口回话。
    _reloadLocalConfig();
    try {
      final Map<String, dynamic> j;
      if (widget.accountLoader != null) {
        j = await widget.accountLoader!();
      } else {
        // 只等连没连上：登录后同步在后台排队，不堵账号状态和登录按钮。
        if (!EngineStatus.I.isConnected) {
          await XiAutoLogin.ensureConnected();
        }
        // 钥匙状态统一刷新（待同步顺手同步），不挡账号显示；
        // 同步结果经 KeyStatus 通知回本页刷新钥匙区。
        KeyStatus.I.refresh().then((_) {}, onError: (_) {});
        j = await XiApi.I.account(force: true);
      }
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _data = j;
        _stale = false;
        _err = '';
      });
      AccountPage._lastData = j;
      AccountPage._persist(j);
    } catch (e) {
      // 拉不到保留上次状态标 stale，不整页换成错误页把已知信息藏掉。
      if (mounted && gen == _loadGen) {
        setState(() {
          _stale = true;
          _err = humanErrorText(e, layer: '钥匙');
        });
      }
    } finally {
      _busy = false;
      if (mounted) setState(() {});
      if (_loadPending) {
        _loadPending = false;
        _load();
      } else if (mounted && _stale && gen == _loadGen) {
        // 在途失败时引擎已连上：本代自动重试一次（StaleRetry 有界）；
        // 还离线就走自动登录重连，连上经订阅触发刷新。
        if (_staleRetry.claim()) {
          _load();
        } else if (widget.accountLoader == null && EngineStatus.I.isOffline) {
          XiAutoLogin.ensure().then((_) {}, onError: (_) {});
        }
      }
    }
  }

  /// 手动重试真重试：重新走自动登录 + 账号 + 钥匙确认，
  /// 在途时排队补拉，不受 StaleRetry 每代一次的限制。
  void _retry() => _load();

  Future<void> _openModelPage() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ModelPage()));
    // 从模型页回来钥匙/账号可能都变了，立刻对齐。
    if (mounted) _load();
  }

  String get _status {
    final st = _data?['state'];
    return st is Map ? (st['status'] ?? '').toString() : '';
  }

  // 只有凭据真的存好了才算登录；pending/authorizing 之类不能假报已登录
  bool get _signedIn => const {
        'credential-stored',
        'signed-in',
        'authenticated'
      }.contains(_status);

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
        if (e['topped_up_balance'] != null) {
          rows.add(('充值余额', money(e['topped_up_balance'])));
        }
        if (e['granted_balance'] != null) {
          rows.add(('赠送余额', money(e['granted_balance'])));
        }
        if (rows.isEmpty && e['balance'] != null) {
          rows.add(('余额', money(e['balance'])));
        }
      }
    }
    return rows;
  }

  String get _maskedKey {
    final k = _config?.apiKey.trim() ?? '';
    if (k.isEmpty) return '';
    return k.length <= 8
        ? '••••'
        : '${k.substring(0, 3)}…${k.substring(k.length - 4)}';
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
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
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
      _snack(
          '引擎里的钥匙没删掉（${e.toString().replaceFirst('Exception: ', '')}），本机这份先留着，连上引擎再删一次');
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
      _snack(
          '引擎里的钥匙删掉了，但本机这份没删成（${e.toString().replaceFirst('Exception: ', '')}），再点一次删掉');
      return;
    }
    if (!mounted) return;
    setState(() => _deletingKey = false);
    // 通知统一钥匙状态重新确认（引擎里可能还有别的钥匙），
    // 横幅/模型页跟着刷新，不停在删之前的「已配置」。
    KeyStatus.I.refresh().then((_) {}, onError: (_) {});
    _snack('钥匙删掉了，本机和引擎里都没有了');
  }

  Future<void> _startLogin() async {
    if (_waiting || _startingLogin) return;
    // 第一一下就给反馈并锁住：以前要等 accountLogin 回话（最长
    // 60 秒超时）按钮才变样，欢迎页进来第一下像点了个寂寞，
    // 还能连点出好几份登录尝试。
    setState(() => _startingLogin = true);
    try {
      // 引擎还没自动登录上时先补上：以前直接要登录地址，
      // 未登录被引擎打回，第一下白点、第二下（自动登录好了）才行。
      if (!XiApi.I.loggedIn) await XiAutoLogin.ensureConnected();
      if (_data == null) {
        // 账号状态还没回来就点了：先确认是不是已经登录了，
        // 别给已登录的人再开一份登录尝试。查不到就照常走登录。
        try {
          final a = await XiApi.I.account();
          if (mounted) {
            setState(() {
              _data = a;
              _stale = false;
              _err = '';
            });
            AccountPage._lastData = a;
            AccountPage._persist(a);
          }
          if (_signedIn) {
            if (mounted) {
              setState(() => _startingLogin = false);
              ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(content: Text('已经登录好了')));
            }
            return;
          }
        } catch (_) {}
      }
      final j = await XiApi.I.accountLogin();
      final st = j['state'];
      final attempt = st is Map ? st['attempt'] : null;
      final url = attempt is Map
          ? (attempt['authorizeUrl'] ?? attempt['url'] ?? '').toString()
          : '';
      if (url.isEmpty) {
        if (mounted) {
          setState(() => _startingLogin = false);
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('没拿到登录地址，稍后再试')));
        }
        return;
      }
      await XiAudio.openUrl(url);
      if (!mounted) return;
      setState(() {
        _startingLogin = false;
        _waiting = true;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已在浏览器打开登录页，登录完这里会自动更新')));
      _poll?.dispose();
      var tries = 0;
      // 去浏览器登录时应用在后台：暂停轮询，回前台立刻查一次；
      // 3 分钟上限只算前台等待，不把浏览器里登录的时间算进去。
      _poll = ForegroundPoller(
          interval: const Duration(seconds: 3),
          onTick: () async {
            tries++;
            // 最多等 3 分钟，超时就停，别无限轮询装“等你登录”
            if (tries > 60) {
              _poll?.dispose();
              _poll = null;
              if (mounted) {
                setState(() => _waiting = false);
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('等了 3 分钟还没登录上，先不等了；登完点刷新就行')));
              }
              return;
            }
            try {
              final a = await XiApi.I.account();
              final st = a['state'];
              final status = st is Map ? (st['status'] ?? '').toString() : '';
              if (const {'credential-stored', 'signed-in', 'authenticated'}
                  .contains(status)) {
                _poll?.dispose();
                _poll = null;
                if (mounted) {
                  setState(() {
                    _waiting = false;
                    _data = a;
                    _stale = false;
                    _err = '';
                  });
                  AccountPage._lastData = a;
                  AccountPage._persist(a);
                  KeyStatus.I.refresh().then((_) {}, onError: (_) {});
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('登录好了')));
                }
              }
            } catch (_) {}
          })
        ..start();
    } catch (e) {
      if (mounted) {
        setState(() => _startingLogin = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('登录没成：${humanErrorText(e, layer: '钥匙')}')));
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
      // 退成功先清掉已登录的上次状态再拉，拉不到也不假报还登着。
      AccountPage._lastData = null;
      AccountPage._clearPersisted();
      if (mounted) {
        setState(() {
          _data = null;
          _stale = true;
          _err = '';
        });
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('没退成：${humanErrorText(e, layer: '钥匙')}')));
      }
    }
  }

  Future<void> _open(String url) => XiAudio.openUrl(url);

  String get _accountSubtitle {
    final base = _signedIn
        ? '已登录'
        : (_status.isEmpty ||
                _status == 'signed-out' ||
                _status == 'unauthenticated'
            ? '没登录'
            : '登录还没完成');
    // 上次状态就明说是上次的，不冒充刚确认的。
    return _dataStale ? '$base · 上次状态' : base;
  }

  String get _keyTitle {
    if (!_configKnown) return '钥匙状态确认中';
    if (_maskedKey.isNotEmpty) {
      return '${providerOf(_config!.providerId).name} 钥匙';
    }
    if (KeyStatus.I.state == KeyState.ok) return '引擎里已配置钥匙';
    if (KeyStatus.I.state == KeyState.unknown) return '钥匙还没确认到';
    return '还没填钥匙';
  }

  String get _keySubtitle {
    if (!_configKnown) return '正在确认本机和引擎里的钥匙…';
    if (_maskedKey.isNotEmpty) {
      final sync = KeyStatus.I.syncing
          ? '正在同步到引擎…'
          : switch (KeyStatus.I.state) {
              KeyState.ok => '已同步到引擎',
              KeyState.pendingSync => KeyStatus.I.syncError.isNotEmpty
                  ? '同步没成：${KeyStatus.I.syncError}'
                  : '还没同步到引擎，连上会自动同步',
              KeyState.missing => '本机已保存，正在和引擎对齐',
              KeyState.unknown => '本机已保存，引擎里还在确认',
            };
      return '$_maskedKey · $sync';
    }
    if (KeyStatus.I.syncError.isNotEmpty &&
        KeyStatus.I.state == KeyState.missing) {
      return KeyStatus.I.syncError;
    }
    return switch (KeyStatus.I.state) {
      KeyState.ok => '本机没存，引擎里有填好的钥匙',
      KeyState.unknown => '本机没存，引擎里有没有还在确认；填了才能用这个模型',
      _ => '填了才能用这个模型，费用走你自己的账号',
    };
  }

  /// 无缓存时的骨架：结构先出来，状态写「确认中」，
  /// 不先报没登录/没钥匙，也不整页转圈。
  Widget _skeletonCard(BuildContext context, String label) {
    final xi = context.xi;
    Widget bar(double w) => Container(
        width: w,
        height: 12,
        decoration: BoxDecoration(
            color: xi.soft, borderRadius: BorderRadius.circular(6)));
    return Xi3Card(
      tier: Xi3Tier.hero,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: xi.soft,
              shape: BoxShape.circle,
              border: Border.all(color: xi.line, width: 0.8),
            ),
            child:
                Icon(Icons.account_circle_outlined, size: 24, color: xi.muted),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            bar(120),
            const SizedBox(height: 8),
            bar(180),
          ]),
        ]),
        const SizedBox(height: 12),
        Text(label, style: TextStyle(fontSize: 12, color: xi.muted)),
      ]),
    );
  }

  Widget _balanceBlock(BuildContext context) {
    final xi = context.xi;
    final rows = _balanceRows;
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text('余额还没确认到，刷新后这里会显示真的',
            style: TextStyle(fontSize: 12.5, color: xi.muted)),
      );
    }
    Widget cell((String, String) row) => Column(children: [
          Text(row.$1, style: TextStyle(fontSize: 12.5, color: xi.muted)),
          const SizedBox(height: 5),
          Text(row.$2,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w800, color: xi.text)),
        ]);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: rows.length == 2
          ? Row(children: [
              Expanded(child: cell(rows[0])),
              Container(width: 0.8, height: 44, color: xi.line),
              Expanded(child: cell(rows[1])),
            ])
          : Wrap(
              spacing: 28,
              runSpacing: 12,
              children: [for (final r in rows) cell(r)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final links =
        _data?['state'] is Map ? (_data!['state'] as Map)['links'] : null;
    final usage = links is Map ? (links['usageUrl'] ?? '').toString() : '';
    final topup = links is Map ? (links['topUpUrl'] ?? '').toString() : '';
    return GlassRoot(
        child: Scaffold(
      appBar: Xi3Header(
        title: '账号',
        subtitle: '填了才能用这个模型，费用走你自己的账号',
        actions: [
          Xi3CircleButton(
              icon: Icons.refresh_rounded,
              label: '刷新账号',
              onTap: _busy ? null : _retry),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
        children: [
          Row(children: [
            Expanded(
              child: Xi3Section('账号状态',
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 10)),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Xi3Pill(
                  EngineStatus.I.label(
                      offlineSuffix: _data == null ? '账号还没确认' : '上次账号状态'),
                  kind: EngineStatus.I.isConnected
                      ? Xi3PillKind.outline
                      : Xi3PillKind.neutral),
            ),
          ]),
          if (_data != null && (_stale || EngineStatus.I.isOffline)) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
              child: Row(children: [
                Expanded(
                  child: Text(
                    _busy
                        ? '这是上次的状态，正在和引擎对齐'
                        : _err.isNotEmpty
                            ? '没拉到最新（$_err），下面是上次的状态'
                            : '引擎离线，下面是上次的状态，连上会自动刷新',
                    style: TextStyle(fontSize: 12, color: xi.muted),
                  ),
                ),
                Xi3Pill(_busy ? '刷新中…' : '重试',
                    kind: Xi3PillKind.outline, onTap: _retry),
              ]),
            ),
          ],
          if (_data == null && _err.isEmpty)
            _skeletonCard(context,
                EngineStatus.I.isOffline ? '引擎还没连上，正在确认账号状态…' : '正在确认账号状态…')
          else if (_data == null)
            Xi3Card(
              tier: Xi3Tier.hero,
              padding: const EdgeInsets.all(18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('账号这会儿读不到：$_err\n不用等引擎，可以先填自己的模型钥匙。',
                        style: TextStyle(height: 1.5, color: xi.muted)),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(
                          child: Xi3PrimaryButton(
                              label: '先配模型', onTap: _openModelPage)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Xi3SecondaryButton(
                              label: _busy ? '重试中…' : '重试连接', onTap: _retry)),
                    ]),
                  ]),
            )
          else
            Xi3Card(
              tier: Xi3Tier.hero,
              padding: const EdgeInsets.fromLTRB(18, 18, 16, 18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Container(
                        width: 56,
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                              colors: [Color(0xFF0E4A56), Color(0xFF12303F)]),
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: XiGlass.selectedBorder, width: 0.8),
                        ),
                        child: const Text('D',
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Colors.white)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('DeepSeek 账号',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: xi.text)),
                              const SizedBox(height: 3),
                              if (_signedIn && _name.isNotEmpty)
                                Text(_name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12.5, color: xi.muted)),
                              if (_signedIn && _contact.isNotEmpty)
                                Text('手机 $_contact',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12.5, color: xi.muted)),
                              if (!_signedIn ||
                                  (_name.isEmpty && _contact.isEmpty))
                                Text(
                                    _signedIn
                                        ? '费用走你自己的账号'
                                        : _dataStale
                                            ? _accountSubtitle
                                            : '登录后能看余额和用量',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 12.5, color: xi.muted)),
                            ]),
                      ),
                      const SizedBox(width: 8),
                      Xi3Pill(_signedIn ? '已登录' : '没登录',
                          kind: _signedIn
                              ? Xi3PillKind.filled
                              : Xi3PillKind.neutral),
                    ]),
                    if (_signedIn) _balanceBlock(context),
                  ]),
            ),
          const SizedBox(height: 14),
          if (_data != null && _signedIn) ...[
            if (usage.isNotEmpty || topup.isNotEmpty)
              Row(
                children: [
                  if (usage.isNotEmpty)
                    Expanded(
                      child: Xi3SecondaryButton(
                          label: '查看用量',
                          icon: Icons.bar_chart_rounded,
                          onTap: () => _open(usage)),
                    ),
                  if (usage.isNotEmpty && topup.isNotEmpty)
                    const SizedBox(width: 10),
                  if (topup.isNotEmpty)
                    Expanded(
                      child: Xi3PrimaryButton(
                          label: '去充值', onTap: () => _open(topup)),
                    ),
                ],
              ),
            // 账号状态还没回来（骨架）也先给登录按钮：欢迎页点进来
            // 第一眼就能点，不用等状态拉完、更不用退出去再点一次。
            // 已登录的确认在 _startLogin 里做，不会重复开登录尝试。
          ] else if (_data != null || _err.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                // 状态还没确认时不假报「还没登录」，只说按钮干什么。
                _data == null
                    ? '点下面这个按钮，会在浏览器里打开 DeepSeek 登录页。'
                    : '还没登录？点下面这个按钮，会在浏览器里打开 DeepSeek 登录页。',
                style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted),
              ),
            ),
            const SizedBox(height: 12),
            Xi3PrimaryButton(
              label: _startingLogin
                  ? '正在打开登录页…'
                  : _waiting
                      ? '等你在浏览器里登录…'
                      : '登录 DeepSeek 账号',
              onTap: (_waiting || _startingLogin) ? null : _startLogin,
            ),
            if (_waiting)
              Center(
                child: TextButton(
                  onPressed: () {
                    _poll?.dispose();
                    _poll = null;
                    setState(() => _waiting = false);
                  },
                  child: const Text('不等了'),
                ),
              ),
          ],
          const Xi3Section('你的钥匙'),
          Xi3Card(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              InkWell(
                onTap: _openModelPage,
                borderRadius: BorderRadius.circular(22),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                  child: Row(children: [
                    Icon(Icons.key_outlined, size: 21, color: xi.muted),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_keyTitle,
                                style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: xi.text)),
                            const SizedBox(height: 3),
                            Text(_keySubtitle,
                                style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                    color: xi.muted)),
                          ]),
                    ),
                    const SizedBox(width: 8),
                    Xi3Pill(
                        !_configKnown
                            ? '确认中'
                            : _maskedKey.isEmpty
                                ? '去填'
                                : '管理',
                        kind: Xi3PillKind.outline,
                        onTap: _openModelPage),
                  ]),
                ),
              ),
              if (_maskedKey.isNotEmpty) ...[
                xi3Divider(context, indent: 50),
                InkWell(
                  onTap: _deletingKey ? null : _deleteKey,
                  borderRadius: BorderRadius.circular(22),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                    child: Row(children: [
                      Icon(Icons.delete_outline_rounded,
                          size: 21, color: xi.muted),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('删掉这把钥匙',
                                  style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: xi.text)),
                              const SizedBox(height: 3),
                              Text(
                                  _deletingKey
                                      ? '正在删本机和引擎里的钥匙…'
                                      : '本机和引擎里的都删，删完要重新填',
                                  style: TextStyle(
                                      fontSize: 12.5, color: xi.muted)),
                            ]),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: xi.muted),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 12),
          const Xi3Note('钥匙只存在本机和你自己的引擎里，我们不提供额度、不垫付。',
              icon: Icons.lock_outline_rounded),
          if (_data != null && _signedIn) ...[
            const SizedBox(height: 18),
            Xi3SecondaryButton(
                label: '退出登录',
                icon: Icons.logout_rounded,
                danger: true,
                onTap: _logout),
          ],
          const SizedBox(height: 6),
          Center(
            child: TextButton(
              onPressed: _retry,
              child: Text(_busy ? '刷新中…' : '刷新',
                  style: TextStyle(color: xi.primary)),
            ),
          ),
        ],
      ),
    ));
  }
}
