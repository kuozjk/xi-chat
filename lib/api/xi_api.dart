import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../xi_paths.dart';
import '../theme/app_prefs.dart';
import 'engine_config.dart';
import 'engine_status.dart';
import 'dart:typed_data';

/// API 错误分类：界面据此给人话提示和下一步，而不是无限转圈或甩原始异常。
enum XiErrorKind { notReady, unauthorized, timeout, server, network, unknown }

class XiApiException implements Exception {
  final XiErrorKind kind;
  final String message;
  final int? statusCode;
  const XiApiException(this.kind, this.message, [this.statusCode]);

  factory XiApiException.fromStatus(int code, String? serverMessage) {
    final detail = (serverMessage ?? '').trim();
    if (code == 401 || code == 403) {
      return XiApiException(
          XiErrorKind.unauthorized,
          detail.isNotEmpty
              ? detail
              : (XiApi.isLocalEngine ? '本机引擎还没准备好' : '还没登录，或暗号不对'),
          code);
    }
    if (code == 402) {
      // BYOK：模型费用由用户自己的账号承担，余额问题说人话并给下一步
      return XiApiException(XiErrorKind.server,
          detail.isNotEmpty ? detail : '模型账号余额不足，请充值或换一把自己的钥匙', code);
    }
    if (code == 429) {
      return XiApiException(XiErrorKind.server,
          detail.isNotEmpty ? detail : '请求太频繁了，稍等一下再试', code);
    }
    if (code == 404 || code == 502 || code == 503 || code == 504) {
      return XiApiException(XiErrorKind.notReady,
          detail.isNotEmpty ? detail : '引擎还没准备好，稍等一下再试', code);
    }
    return XiApiException(XiErrorKind.server,
        detail.isNotEmpty ? detail : '引擎那边出错了（$code）', code);
  }

  factory XiApiException.fromError(Object e) {
    if (e is XiApiException) return e;
    if (e is TimeoutException) {
      // 单个接口等太久 ≠ 引擎没连上（聊天可能正连着），文案只说这一步。
      return const XiApiException(XiErrorKind.timeout, '等太久了，这一步没回话，点重试再试一次');
    }
    if (e is SocketException) {
      return const XiApiException(XiErrorKind.notReady, '连不上引擎，它可能还在启动');
    }
    if (e is HttpException) {
      return XiApiException(XiErrorKind.network, e.message);
    }
    if (e is FormatException) {
      return const XiApiException(XiErrorKind.server, '引擎返回的数据看不懂，可能还没准备好');
    }
    return XiApiException(XiErrorKind.unknown, '出了点问题：$e');
  }

  @override
  String toString() => message;
}

/// XiCore 网关（xiaoxi-unify）的 /api 客户端：登录、历史、发送、事件流。
class XiApi {
  static final XiApi I = XiApi._();
  XiApi._() {
    _http.connectionTimeout = const Duration(seconds: 3);
    _http.idleTimeout = const Duration(seconds: 30);
    // 引擎连上边沿/换引擎：3 秒短缓存整表失效，边沿补拉不拿旧值。
    EngineStatus.I.addListener(() {
      final epoch = EngineStatus.I.connectEpoch;
      if (epoch != _seenConnectEpoch) {
        _seenConnectEpoch = epoch;
        _invalidateGetCache(write: false);
      }
    });
  }
  int _seenConnectEpoch = 0;

  static const Duration defaultTimeout = Duration(seconds: 15);

  /// 轻量本机读接口（心情/当前模型/会话/语音配置这类引擎内存里
  /// 就有答案的）：8 秒还没回就是引擎忙/卡，不陪它等满 15 秒，
  /// 页面先显示本机缓存。重接口（模型目录/渠道/账号/插件/技能/
  /// 任务/记忆/动态/文件）服务端要查服务或扫文件，仍用 15 秒。
  static const Duration fastTimeout = Duration(seconds: 8);
  static const Duration longTimeout = Duration(seconds: 120);

  /// 最近一次失败的人话原因（登录/连接），界面可直接展示。
  String? lastError;

  static const bool isRelease = bool.fromEnvironment('dart.vm.product');
  static String _base = EngineConfig.localBase;
  static bool _baseForTest = false;
  static bool get isLocalEngine =>
      _baseForTest || EngineConfig.isLocalBase(_base);

  /// 仅测试用：假引擎绑随机端口避免并行测试抢 3083，
  /// 仍按本机引擎对待（免暗号自动登录）。传 null 恢复默认。
  static void debugSetBaseForTest(String? url) {
    _baseForTest = url != null;
    _base = url ?? EngineConfig.localBase;
    // 换了引擎地址，旧连接状态和旧 cookie 都不算数，重新确认。
    I._cookie = null;
    I._restored = false;
    I._restoreFuture = null;
    // 测试显式给了地址就别再读 xi_base.txt 覆盖它；恢复默认才重读。
    I._baseRestored = url != null;
    I._baseRestoreFuture = null;
    I._invalidateGetCache();
    EngineStatus.I.reset();
  }

  static bool get requiresPin => EngineConfig.requiresPin(_base);
  static String get base => _base;
  final HttpClient _http = HttpClient();
  HttpClient? _sse;
  String? _cookie;

  File get _store => XiPaths.file('xi_auth_${Uri.parse(_base).port}.json');
  File get _baseFile => XiPaths.file('xi_base.txt');

  bool get loggedIn => _cookie != null;
  String? get cookie => _cookie;

  /// 用存下的暗号重新登录（引擎重启后 cookie 失效、远程引擎恢复时用）。
  /// 失败不清除现有 cookie：并发的另一次登录可能刚成功，
  /// 旧失败把新 cookie 清掉正是各页状态对不上的竞态来源。
  Future<bool> loginWithStoredPin() async {
    try {
      final j = jsonDecode(await _store.readAsString()) as Map<String, dynamic>;
      final pin = j['pin'] as String?;
      if (pin != null && pin.isNotEmpty) return login(pin);
    } catch (_) {}
    return false;
  }

  Future<void> _load() => loginWithStoredPin();

  Future<bool> login(String pin) async {
    final startedAt = DateTime.now();
    try {
      // 登录接口只验暗号、回 cookie，是全引擎最轻的请求：每段 6 秒
      // 足够。以前每段 15 秒串行，引擎卡住时一次登录最坏等 33 秒，
      // 自动登录再拿存下的暗号重试一次就是一分钟，页面全堵在门外。
      final req = await _http
          .postUrl(Uri.parse('$_base/api/login'))
          .timeout(const Duration(seconds: 6));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'pin': pin.trim()}));
      final res = await req.close().timeout(const Duration(seconds: 6));
      await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        lastError = XiApiException.fromStatus(res.statusCode, null).message;
        if (!EngineStatus.I.isConnected) {
          EngineStatus.I.reportOffline(lastError!, requestStartedAt: startedAt);
        }
        return false;
      }
      final sc = res.headers['set-cookie'];
      if (sc == null || sc.isEmpty) {
        lastError = '引擎没给登录凭据，可能还没准备好';
        if (!EngineStatus.I.isConnected) {
          EngineStatus.I.reportOffline(lastError!, requestStartedAt: startedAt);
        }
        return false;
      }
      _cookie = sc.first.split(';').first;
      _invalidateGetCache();
      lastError = null;
      EngineStatus.I.reportConnected();
      try {
        await XiPaths.writeVerified('xi_auth_${Uri.parse(_base).port}.json',
            jsonEncode({'pin': pin.trim(), 'cookie': _cookie}));
      } catch (_) {}
      return true;
    } catch (e) {
      lastError = XiApiException.fromError(e).message;
      if (!EngineStatus.I.isConnected) {
        EngineStatus.I.reportOffline(lastError!, requestStartedAt: startedAt);
      }
      return false;
    }
  }

  /// HTTP 探活：引擎进程在且能回 HTTP（任何状态码）才算起来了。
  Future<bool> probeEngine() async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await c
          .getUrl(Uri.parse('$_base/'))
          .timeout(const Duration(seconds: 3));
      final res = await req.close().timeout(const Duration(seconds: 3));
      await res.drain<void>();
      return true;
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  bool _restored = false;
  Future<void>? _restoreFuture;
  bool _baseRestored = false;
  Future<void>? _baseRestoreFuture;

  /// 只读回存下的引擎地址（纯读文件，不发请求）。
  ///
  /// 启动拉本机引擎前只需要知道「是不是本机引擎」：以前这里走
  /// [restore]，它会先拿存下的暗号真登录一次（引擎忙/没起来时
  /// 一段段等超时），登录没完就不通知原生拉引擎，引擎明明在跑
  /// 启动也慢一截。地址读回和登录拆开，拉引擎不等登录。
  Future<void> restoreBase() {
    if (_baseRestored) return Future<void>.value();
    return _baseRestoreFuture ??= () async {
      try {
        final s = (await _baseFile.readAsString()).trim();
        final uri = Uri.tryParse(s);
        final isLocal =
            uri != null && (uri.host == '127.0.0.1' || uri.host == 'localhost');
        if (s.startsWith('http') &&
            !(isLocal && uri.port != EngineConfig.localPort)) {
          _base = s;
        }
      } catch (_) {}
      _baseRestored = true;
    }();
  }

  /// 只恢复一次且并发合并。以前每页进门都 restore+重新登录，
  /// 并发登录互相清 cookie/轮换会话，一页刚连上另一页就被打回离线。
  Future<void> restore() {
    if (_restored) return Future<void>.value();
    return _restoreFuture ??= () async {
      await restoreBase();
      await _load();
      _restored = true;
    }();
  }

  static Future<void> setBase(String url) async {
    var b = url.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    _base = b;
    // 换引擎：旧 cookie/旧状态作废，下次 ensure 重新登录确认。
    I._cookie = null;
    I._restored = true;
    I._restoreFuture = null;
    I._baseRestored = true;
    I._baseRestoreFuture = null;
    I._invalidateGetCache();
    EngineStatus.I.reset();
    try {
      await XiPaths.writeVerified('xi_base.txt', b);
    } catch (_) {}
  }

  /// 所有 API 请求的统一出口，也是 EngineStatus 的唯一喂养点：
  /// 成功→已连接；连不上/未就绪/未登录→离线；单个接口业务报错
  /// （引擎答话了）→仍是已连接，由那一页标注本机记录，不误报离线。
  Future<T> _guard<T>(Future<T> future, Duration timeout) async {
    final startedAt = DateTime.now();
    final sentCookie = _cookie;
    try {
      final v = await future.timeout(timeout);
      lastError = null;
      EngineStatus.I.reportConnected();
      return v;
    } catch (e) {
      final err = XiApiException.fromError(e);
      lastError = err.message;
      switch (err.kind) {
        case XiErrorKind.server:
          // 带 cookie 的请求拿到 500/402/429/业务 ok:false：引擎在且
          // 认这个会话，只是这件事没成，不算离线。没带 cookie 的报错
          // （还没登录/连的不是引擎）不算连上。
          if (sentCookie != null) {
            EngineStatus.I.reportConnected();
          } else {
            EngineStatus.I
                .reportOffline(err.message, requestStartedAt: startedAt);
          }
        case XiErrorKind.unauthorized:
          // cookie 已失效：只清这次请求用的那份，不误清并发新登录的。
          if (sentCookie != null && _cookie == sentCookie) _cookie = null;
          EngineStatus.I
              .reportOffline(err.message, requestStartedAt: startedAt);
        case XiErrorKind.timeout:
          // 单个接口超时多半是这一步活太重/服务慢，不等于引擎离线：
          // 聊天刚成功过（90 秒内）就不许把整机打成离线，那一页自己
          // 说明这一步没成并给重试。很久没成功过才判离线。
          final lastOk = EngineStatus.I.lastSuccessAt;
          final recentlyOk = lastOk != null &&
              DateTime.now().difference(lastOk) < const Duration(seconds: 90);
          if (timeout <= const Duration(seconds: 20) && !recentlyOk) {
            EngineStatus.I
                .reportOffline(err.message, requestStartedAt: startedAt);
          }
        case XiErrorKind.notReady:
          // 404 是引擎亲自答的话（这个接口/资源没有），带 cookie 时
          // 证明引擎在且认会话，不能把整机打成离线——登录后同步
          // 人设等附带请求 404 曾把已连接打回离线且不自愈。
          // 502/503/504 是网关/引擎没起来，仍判离线；没带 cookie
          // 的 404 可能连的根本不是引擎，也判离线。
          // 503 是引擎亲自答的「某个服务还没准备好」（如定时任务服务），
          // 带 cookie 时同样证明引擎在，不误报离线。
          if ((err.statusCode == 404 || err.statusCode == 503) &&
              sentCookie != null) {
            EngineStatus.I.reportConnected();
          } else {
            EngineStatus.I
                .reportOffline(err.message, requestStartedAt: startedAt);
          }
        case XiErrorKind.network:
          EngineStatus.I
              .reportOffline(err.message, requestStartedAt: startedAt);
        case XiErrorKind.unknown:
          break; // 不明错误不乱改状态，等下一次真实请求定性
      }
      throw err;
    }
  }

  // ---- GET 去重 + 短缓存 ----
  //
  // 页面打开慢的一大块是重复拉同一接口：启动时三个 tab 同时建
  // （IndexedStack），我的页拉记忆/当前模型，记忆页/设置页/模型页
  // 又各拉一遍；聊天设置和关心日常都拉主动状态，返回还要再拉；
  // 钥匙状态每次引擎连上都拉渠道，模型页紧接着再拉。以前请求层
  // 不去重、不缓存，引擎（手机上的单线程 Node）被同一接口打好几遍，
  // 每遍还要等服务端查定时服务/扫记忆文件/逐个解析模型。
  //
  // - 并发去重：同一接口同时被多页要，只真发一次，大家等同一份。
  // - 3 秒短缓存：只给下面这些读接口。任何写请求（_post/cancel）、
  //   登录、换引擎、收到新消息事件都整表失效，所以改完立刻重拉
  //   拿到的还是新值；3 秒只是把「打开页面这一波重复拉」合并掉。
  // - 动态不进短缓存（写动态时 3 秒轮询要看 busy 变没变），
  //   只做并发去重。历史/导出/备份体积大，不去重不缓存。
  // - 每位调用方拿深拷贝，互改返回值不串扰；失败不缓存。
  static const Duration _getCacheTtl = Duration(seconds: 3);
  static const Set<String> _cacheableGetPaths = {
    '/api/proactive',
    '/api/model',
    '/api/models',
    '/api/channels',
    '/api/channels/auth/flows',
    '/api/account',
    '/api/memory',
    '/api/mood',
    '/api/permission',
    '/api/session',
    '/api/sessions',
    '/api/tasks',
    '/api/plugins',
    '/api/skills',
    '/api/plugins/recovery',
    '/api/voice',
    '/api/files',
    '/api/approvals',
    '/api/compact',
    '/api/goal',
    '/api/plan',
    '/api/queue',
    '/api/media-gen',
  };
  final Map<String, Future<Map<String, dynamic>>> _getInFlight = {};
  final Map<String, ({DateTime at, Map<String, dynamic> value})> _getCache = {};
  int _writeGen = 0;

  void _invalidateGetCache({bool write = true}) {
    if (write) _writeGen++;
    _getCache.clear();
  }

  static Map<String, dynamic> _copyJson(Map<String, dynamic> j) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(j)) as Map);

  Future<Map<String, dynamic>> _get(String path,
      {Duration timeout = defaultTimeout, bool force = false}) {
    final basePath = path.split('?').first;
    final dedup = basePath != '/api/history' &&
        basePath != '/api/export' &&
        basePath != '/api/backup';
    if (!dedup) return _getRaw(path, timeout);
    final key = '$_base|$path|${_cookie ?? ''}|${timeout.inSeconds}';
    final cacheable = _cacheableGetPaths.contains(basePath);
    // force = 用户显式点重试/刷新：绕过短缓存真拉一次（结果仍回填缓存），
    // 否则刚拉到的空结果会在 3 秒内把刷新挡成假刷新。
    if (cacheable && !force) {
      final hit = _getCache[key];
      if (hit != null && DateTime.now().difference(hit.at) < _getCacheTtl) {
        return Future<Map<String, dynamic>>.value(_copyJson(hit.value));
      }
    }
    final running = _getInFlight[key];
    // force 不并入在途旧请求：那份可能是状态变化前发的。
    if (running != null && !force) return running.then(_copyJson);
    final gen = _writeGen;
    late final Future<Map<String, dynamic>> f;
    f = _getRaw(path, timeout).then((j) {
      // 请求飞行途中发生过写操作：这份可能是写前旧值，不进缓存。
      if (cacheable && gen == _writeGen) {
        _getCache[key] = (at: DateTime.now(), value: _copyJson(j));
      }
      return j;
    }).whenComplete(() {
      if (identical(_getInFlight[key], f)) _getInFlight.remove(key);
    });
    _getInFlight[key] = f;
    return f.then(_copyJson);
  }

  Future<Map<String, dynamic>> _getRaw(String path, Duration timeout) {
    return _guard(() async {
      final req = await _http.getUrl(Uri.parse('$_base$path'));
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      Map<String, dynamic> j;
      try {
        j = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {
        throw XiApiException.fromStatus(res.statusCode, null);
      }
      if (res.statusCode != 200 || j['ok'] == false) {
        throw XiApiException.fromStatus(
            res.statusCode == 200 ? 500 : res.statusCode,
            j['error']?.toString());
      }
      lastError = null;
      return j;
    }(), timeout);
  }

  Future<Map<String, dynamic>> historyPage({int limit = 200, int? before}) {
    final q = before != null ? 'limit=$limit&before=$before' : 'limit=$limit';
    return _get('/api/history?$q');
  }

  Future<List<Map<String, dynamic>>> history({int limit = 200}) async {
    final j = await historyPage(limit: limit);
    return (j['messages'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<Map<String, dynamic>> send(String text,
      {List<Map<String, dynamic>>? attachments,
      Map<String, dynamic>? quote,
      bool? steer,
      String? tokenMode,
      String? requestId}) async {
    final body = <String, dynamic>{
      'text': text,
      'client': 'app',
      'async': true,
      // tokenMode 随发送带给引擎做自动压缩阈值；requestId 让离线排队
      // 重发用同一个 id，引擎若去重就不会发两遍。
      if (tokenMode != null && tokenMode.isNotEmpty) 'tokenMode': tokenMode,
      if (requestId != null && requestId.isNotEmpty) 'requestId': requestId,
    };
    if (steer != null) body['steer'] = steer;
    if (attachments != null && attachments.isNotEmpty) {
      body['attachments'] = attachments.map((a) => {'id': a['id']}).toList();
    }
    if (quote != null && quote['id'] != null && quote['text'] != null) {
      body['quote'] = {
        'id': quote['id'],
        'text': quote['text'],
        'role': quote['role'] ?? 'assistant'
      };
    }
    final j =
        await _post('/api/send', body, timeout: const Duration(seconds: 45));
    if (j['ok'] == false)
      throw XiApiException(
          XiErrorKind.server, (j['error'] ?? '没发出去').toString());
    return j;
  }

  /// 两条线并行聊天：主会话干活/等审批时走副会话立即回话。
  /// 这会另起一轮模型请求，和主任务各算一份额度；主任务不停。
  Future<Map<String, dynamic>> sendParallel(String text,
      {required String characterId,
      required String mainSessionId,
      required String taskContext,
      required String requestId}) async {
    final j = await _post(
        '/api/chat-parallel',
        {
          'text': text,
          'characterId': characterId,
          'mainSessionId': mainSessionId,
          'taskContext': taskContext,
          'requestId': requestId,
        },
        timeout: const Duration(seconds: 45));
    if (j['ok'] == false) {
      throw XiApiException(
          XiErrorKind.server, (j['error'] ?? '并行聊天没发出去').toString());
    }
    return j;
  }

  Future<Map<String, dynamic>> parallelStatus(String id) =>
      _get('/api/chat-parallel?id=${Uri.encodeQueryComponent(id)}',
          timeout: fastTimeout, force: true);

  Future<Map<String, dynamic>> parallelJobs(String characterId) => _get(
      '/api/chat-parallel?characterId=${Uri.encodeQueryComponent(characterId)}',
      timeout: fastTimeout,
      force: true);

  Future<Map<String, dynamic>> upload(
      {required String name,
      required String mime,
      required String base64Data}) async {
    final j = await _post(
        '/api/upload',
        {
          'name': name,
          'mime': mime,
          'data': 'data:$mime;base64,$base64Data',
        },
        timeout: const Duration(seconds: 180));
    return Map<String, dynamic>.from(j['attachment'] as Map);
  }

  Future<void> cancel() async {
    _invalidateGetCache();
    await _guard(() async {
      final req = await _http.postUrl(Uri.parse('$_base/api/cancel'));
      req.headers.contentType = ContentType.json;
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      req.write('{}');
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode != 200)
        throw XiApiException.fromStatus(res.statusCode, '没停下来');
    }(), const Duration(seconds: 10));
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body,
      {Duration timeout = defaultTimeout}) {
    // 写请求可能改变任何读接口的结果（开关/模型/渠道/记忆/动态…），
    // 短缓存整表失效；失败/超时也可能已在引擎落盘，同样失效。
    _invalidateGetCache();
    return _guard(() async {
      final req = await _http.postUrl(Uri.parse('$_base$path'));
      req.headers.contentType = ContentType.json;
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      Object? j;
      try {
        j = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
      } catch (_) {
        throw XiApiException.fromStatus(res.statusCode, null);
      }
      if (res.statusCode != 200 || j is! Map || j['ok'] == false) {
        throw XiApiException.fromStatus(
            res.statusCode == 200 ? 500 : res.statusCode,
            j is Map ? j['error']?.toString() : null);
      }
      lastError = null;
      return Map<String, dynamic>.from(j);
    }(), timeout);
  }

  Future<String> asr(String dataUrl, {String? mode, String? lang}) async {
    final j = await _post(
        '/api/asr',
        {
          'data': dataUrl,
          if (mode != null && mode.isNotEmpty) 'mode': mode,
          if (lang != null && lang.isNotEmpty) 'lang': lang,
        },
        timeout: longTimeout);
    return (j['text'] ?? '').toString();
  }

  Future<Map<String, dynamic>> tts(String messageId,
      {String? mode, String? voice, double? speed}) async {
    return _post(
        '/api/tts',
        {
          'id': messageId,
          if (mode != null) 'mode': mode,
          if (voice != null && voice.isNotEmpty) 'voice': voice,
          // 聊天语音条也带语速，自定义声音真按滑杆合成
          'speed': speed ?? AppPrefs.I.ttsSpeed,
        },
        timeout: longTimeout);
  }

  Future<Map<String, dynamic>> ttsText(String text,
      {String? mode, double? speed, String? voice}) async {
    return _post(
        '/api/tts',
        {
          'text': text,
          if (mode != null) 'mode': mode,
          if (speed != null) 'speed': speed,
          if (voice != null && voice.isNotEmpty) 'voice': voice,
        },
        timeout: longTimeout);
  }

  Future<Map<String, dynamic>> compactStatus({bool force = false}) =>
      _get('/api/compact', timeout: fastTimeout, force: force);
  Future<Map<String, dynamic>> compact() =>
      _post('/api/compact', {}, timeout: longTimeout);

  /// 只同步 tokenMode 档位到引擎（不触发压缩），返回同一份上下文状态。
  Future<Map<String, dynamic>> setTokenMode(String mode) =>
      _post('/api/compact', {'tokenMode': mode, 'compact': false});

  Future<Map<String, dynamic>> goalGet() =>
      _get('/api/goal', timeout: fastTimeout);
  Future<Map<String, dynamic>> goalAction(Map<String, dynamic> body) =>
      _post('/api/goal', body);

  Future<Map<String, dynamic>> backupAll() =>
      _get('/api/backup', timeout: longTimeout);
  Future<Map<String, dynamic>> restoreAll(Map<String, dynamic> data) =>
      _post('/api/restore', data, timeout: longTimeout);

  Future<Map<String, dynamic>> voice({bool force = false}) =>
      _get('/api/voice', timeout: fastTimeout, force: force);
  Future<Map<String, dynamic>> voiceSave(Map<String, dynamic> body) =>
      _post('/api/voice/save', body);
  Future<Map<String, dynamic>> voiceTest(Map<String, dynamic> body) =>
      _post('/api/voice/test', body, timeout: longTimeout);

  // 生图 / 生视频：引擎适配各家协议，钥匙只存引擎凭据
  Future<Map<String, dynamic>> mediaGen({bool force = false}) =>
      _get('/api/media-gen', timeout: fastTimeout, force: force);
  Future<Map<String, dynamic>> mediaGenSave(Map<String, dynamic> body) =>
      _post('/api/media-gen/save', body);
  Future<Map<String, dynamic>> mediaGenDelete(String kind) =>
      _post('/api/media-gen/delete', {'kind': kind});
  Future<Map<String, dynamic>> mediaGenGenerate(Map<String, dynamic> body) =>
      _post('/api/media-gen/generate', body);
  Future<Map<String, dynamic>> mediaGenJob(String id) =>
      _get('/api/media-gen/job?id=${Uri.encodeQueryComponent(id)}');

  Future<Map<String, dynamic>> models({bool force = false}) =>
      _get('/api/models', force: force);

  Future<Map<String, dynamic>> currentModel({bool force = false}) =>
      _get('/api/model', timeout: fastTimeout, force: force);

  Future<void> setModel(String provider, String model,
      {String? reasoningEffort}) async {
    final body = <String, dynamic>{'provider': provider, 'model': model};
    if (reasoningEffort != null && reasoningEffort.isNotEmpty) {
      body['reasoningEffort'] = reasoningEffort;
    }
    await _post('/api/model', body);
  }

  Future<Map<String, dynamic>> account({bool force = false}) =>
      _get('/api/account', force: force);

  Future<Map<String, dynamic>> accountLogin() =>
      _post('/api/account/login', {}, timeout: const Duration(seconds: 60));

  Future<Map<String, dynamic>> accountLogout() =>
      _post('/api/account/logout', {});

  Future<Map<String, dynamic>> plugins({bool force = false}) =>
      _get('/api/plugins', force: force);

  Future<void> pluginToggle(String name, bool enabled) =>
      _post('/api/plugins/toggle', {'name': name, 'enabled': enabled});

  Future<Map<String, dynamic>> skills({bool force = false}) =>
      _get('/api/skills', force: force);

  Future<void> skillToggle(String path, bool enabled) =>
      _post('/api/skills/toggle', {'path': path, 'enabled': enabled});

  Future<void> pluginInstall(String spec) =>
      _post('/api/plugins/install', {'spec': spec},
          timeout: const Duration(seconds: 180));

  Future<Map<String, dynamic>> pluginRecovery({bool force = false}) =>
      _get('/api/plugins/recovery', timeout: fastTimeout, force: force);

  Future<void> pluginRollback() =>
      _post('/api/plugins/rollback', {}, timeout: const Duration(seconds: 120));

  Future<void> pluginConfirm() => _post('/api/plugins/confirm', {});

  Future<void> pluginRemove(String name) =>
      _post('/api/plugins/remove', {'name': name},
          timeout: const Duration(seconds: 120));

  // 定时任务：引擎要先查已有+建任务+回查，慢时十几秒，
  // 客户端默认 15 秒会先放弃误报失败，给足 45 秒。
  Future<Map<String, dynamic>> tasks({bool force = false}) =>
      _get('/api/tasks', timeout: const Duration(seconds: 20), force: force);

  Future<Map<String, dynamic>> taskNew(
          String title, String prompt, String time) =>
      _post('/api/task/new', {'title': title, 'prompt': prompt, 'time': time},
          timeout: const Duration(seconds: 45));

  Future<Map<String, dynamic>> taskRun(String id) =>
      _post('/api/task/run', {'id': id}, timeout: const Duration(seconds: 45));

  /// 暂停 / 恢复 / 删除定时任务（引擎 POST /api/task，action 三选一）。
  Future<Map<String, dynamic>> taskEdit(String id, String action) =>
      _post('/api/task', {'id': id, 'action': action},
          timeout: const Duration(seconds: 45));

  // 主动状态：引擎读状态最多等定时服务 3 秒、开关最多等 8 秒就先回
  // 「正在生效」，客户端超时要留在这之上，别先于引擎放弃又误报离线。
  Future<Map<String, dynamic>> proactive({bool force = false}) =>
      _get('/api/proactive',
          timeout: const Duration(seconds: 10), force: force);

  Future<Map<String, dynamic>> setProactive(bool on) =>
      _post('/api/proactive', {'on': on}, timeout: const Duration(seconds: 25));

  Future<Map<String, dynamic>> setProactiveCfg(Map<String, dynamic> body) =>
      _post('/api/proactive', body, timeout: const Duration(seconds: 25));

  Future<Map<String, dynamic>> exportChat() =>
      _get('/api/export', timeout: longTimeout);

  Future<String> exportHtml() => _getText('/api/export?format=html');

  Future<String> _getText(String path) {
    return _guard(() async {
      final req = await _http.getUrl(Uri.parse('$_base$path'));
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw XiApiException.fromStatus(
            res.statusCode, body.length > 120 ? body.substring(0, 120) : body);
      }
      return body;
    }(), longTimeout);
  }

  Future<List<int>> attachmentBytes(String id) {
    return _guard(() async {
      final req = await _http.getUrl(Uri.parse('$_base/api/att?id=$id'));
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      final res = await req.close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw XiApiException.fromStatus(res.statusCode, '附件下载失败');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    }(), const Duration(seconds: 60));
  }

  Future<List<int>> _getBytes(String path) {
    return _guard(() async {
      final req = await _http.getUrl(Uri.parse('$_base$path'));
      if (_cookie != null) req.headers.set('cookie', _cookie!);
      final res = await req.close();
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw XiApiException.fromStatus(res.statusCode, '文件下载失败');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
        if (builder.length > 8 * 1024 * 1024) {
          throw const XiApiException(
              XiErrorKind.server, '文件太大了，App 里只下载 8MB 以内');
        }
      }
      return builder.takeBytes();
    }(), const Duration(seconds: 60));
  }

  Future<Map<String, dynamic>> approvals({bool force = false}) =>
      _get('/api/approvals', timeout: fastTimeout, force: force);

  Future<Map<String, dynamic>> answerApproval(String id, String decision) =>
      _post('/api/approval', {'id': id, 'decision': decision});

  Future<Map<String, dynamic>> files([String? path]) => _get(
      '/api/files${path == null || path.isEmpty ? '' : '?path=${Uri.encodeQueryComponent(path)}'}');

  Future<Map<String, dynamic>> filesUpload(
          String path, String name, String base64) =>
      _post('/api/files/upload', {'path': path, 'name': name, 'data': base64},
          timeout: const Duration(seconds: 180));

  Future<Map<String, dynamic>> file(String path) =>
      _get('/api/file?path=${Uri.encodeQueryComponent(path)}');

  Future<Map<String, dynamic>> fileSave(String path, String content) =>
      _post('/api/file', {'path': path, 'content': content});

  Future<Map<String, dynamic>> filesManage(String op, String path,
          {String? name, bool confirm = false}) =>
      _post('/api/files/manage', {
        'op': op,
        'path': path,
        if (name != null) 'name': name,
        if (confirm) 'confirm': true
      });

  /// 下载工作区文件原始字节（8MB 以内，引擎 /api/raw）。
  Future<List<int>> fileBytes(String path) =>
      _getBytes('/api/raw?path=${Uri.encodeQueryComponent(path)}');

  Future<Map<String, dynamic>> mood() =>
      _get('/api/mood', timeout: fastTimeout);
  Future<Map<String, dynamic>> channels({bool force = false}) =>
      _get('/api/channels', force: force);

  Future<Map<String, dynamic>> queue() =>
      _get('/api/queue', timeout: fastTimeout);
  Future<Map<String, dynamic>> queueAction(String itemId, String action) =>
      _post('/api/queue/action', {'itemId': itemId, 'action': action});
  Future<Map<String, dynamic>> channelModels(
          {String api = '',
          String baseURL = '',
          String apiKey = '',
          String providerId = '',
          String keyRef = ''}) =>
      _post(
          '/api/channels/models',
          {
            'api': api,
            'baseURL': baseURL,
            'apiKey': apiKey,
            'providerId': providerId,
            'keyRef': keyRef,
          },
          timeout: const Duration(seconds: 60));
  Future<Map<String, dynamic>> channelAdd(Map<String, dynamic> body) =>
      _post('/api/channels', body);
  Future<Map<String, dynamic>> channelDelete(String id) =>
      _post('/api/channels/delete', {'id': id});
  // 只删引擎里这把钥匙（渠道保留），删完引擎会回读确认真的没了
  Future<Map<String, dynamic>> channelDeleteKey(String id) =>
      _post('/api/channels/delete-key', {'id': id});
  Future<Map<String, dynamic>> channelDefault(Map<String, dynamic> body) =>
      _post('/api/channels/default', body);
  Future<Map<String, dynamic>> channelAuthFlows() =>
      _get('/api/channels/auth/flows', timeout: fastTimeout);
  Future<Map<String, dynamic>> channelAuthState(String key) =>
      _get('/api/channels/auth/state?key=${Uri.encodeQueryComponent(key)}',
          timeout: fastTimeout);
  Future<Map<String, dynamic>> channelAuthStart(String key, String method) =>
      _post('/api/channels/auth/start', {'key': key, 'method': method});
  Future<Map<String, dynamic>> channelAuthAnswer(String key, String text) =>
      _post('/api/channels/auth/answer', {'key': key, 'text': text});
  Future<Map<String, dynamic>> channelAuthCancel(String key) =>
      _post('/api/channels/auth/cancel', {'key': key});

  Future<Map<String, dynamic>> momentPost(String text,
          {String characterId = '',
          List<Map<String, dynamic>> attachments = const []}) =>
      _post('/api/moment/new', {
        'text': text,
        if (characterId.isNotEmpty) 'characterId': characterId,
        if (attachments.isNotEmpty)
          'attachments': attachments.map((a) => {'id': a['id']}).toList(),
      });

  Future<Map<String, dynamic>> savePersona(String name, String text,
          {String? staticText, String? dynamicText}) =>
      _post('/api/persona', {
        'name': name,
        'text': text,
        if (staticText != null) 'staticText': staticText,
        if (dynamicText != null) 'dynamicText': dynamicText,
      });

  Future<Map<String, dynamic>> pat() => _post('/api/pat', {});

  Future<Map<String, dynamic>> plan() =>
      _get('/api/plan', timeout: fastTimeout);

  Future<Map<String, dynamic>> setPlan(bool active) =>
      _post('/api/plan', {'active': active});

  Future<Map<String, dynamic>> memory({bool force = false}) =>
      _get('/api/memory', force: force);

  Future<Map<String, dynamic>> memoryDelete(String id) =>
      _post('/api/memory/delete', {'id': id});

  Future<Map<String, dynamic>> moments(
      {String characterId = '', bool includeLegacy = false}) {
    final q = <String>[
      if (characterId.isNotEmpty)
        'characterId=${Uri.encodeQueryComponent(characterId)}',
      if (includeLegacy) 'legacy=1',
    ].join('&');
    return _get(q.isEmpty ? '/api/moments' : '/api/moments?$q');
  }

  Future<Map<String, dynamic>> momentNew(
          {String characterId = '',
          String characterName = '',
          String voiceMode = '',
          String voice = ''}) =>
      _post('/api/moment/new', {
        if (characterId.isNotEmpty) 'characterId': characterId,
        if (characterName.isNotEmpty) 'characterName': characterName,
        // 开了回复语音条时，角色动态也带一条真语音
        if (voiceMode.isNotEmpty) 'voiceMode': voiceMode,
        if (voice.isNotEmpty) 'voice': voice,
      });

  Future<Map<String, dynamic>> momentLike(String id,
          {String characterId = ''}) =>
      _post('/api/moment/like',
          {'id': id, if (characterId.isNotEmpty) 'characterId': characterId});

  Future<Map<String, dynamic>> momentComment(String id, String text,
          {String characterId = '', String characterName = ''}) =>
      _post('/api/moment/comment', {
        'id': id,
        'text': text,
        if (characterId.isNotEmpty) 'characterId': characterId,
        if (characterName.isNotEmpty) 'characterName': characterName,
      });

  Future<Map<String, dynamic>> momentDelete(String id,
          {String characterId = ''}) =>
      _post('/api/moment/delete',
          {'id': id, if (characterId.isNotEmpty) 'characterId': characterId});

  Future<Map<String, dynamic>> momentEdit(String id, String text,
          {String characterId = ''}) =>
      _post('/api/moment/edit', {
        'id': id,
        'text': text,
        if (characterId.isNotEmpty) 'characterId': characterId,
      });

  Future<Map<String, dynamic>> momentCommentDelete(String id,
          {String characterId = '',
          String commentId = '',
          int? commentTime,
          String commentText = ''}) =>
      _post('/api/moment/comment/delete', {
        'id': id,
        if (characterId.isNotEmpty) 'characterId': characterId,
        if (commentId.isNotEmpty) 'commentId': commentId,
        if (commentTime != null) 'commentTime': commentTime,
        if (commentText.isNotEmpty) 'commentText': commentText,
      });

  Future<Map<String, dynamic>> permission({bool force = false}) =>
      _get('/api/permission', force: force);

  Future<Map<String, dynamic>> setPermission(String preset) =>
      _post('/api/permission', {'preset': preset},
          timeout: const Duration(seconds: 25));

  Future<Map<String, dynamic>> sessionInfo() =>
      _get('/api/session', timeout: fastTimeout);

  Future<Map<String, dynamic>> sessionsRaw({String characterId = ''}) =>
      _get(characterId.isEmpty
          ? '/api/sessions'
          : '/api/sessions?characterId=${Uri.encodeQueryComponent(characterId)}');

  Future<void> setSession(String sessionId, {String characterId = ''}) async {
    await _post('/api/session', {
      'sessionId': sessionId,
      if (characterId.isNotEmpty) 'characterId': characterId,
    });
  }

  Future<String?> newSession({String characterId = ''}) async {
    final j = await _post('/api/session/new',
        {if (characterId.isNotEmpty) 'characterId': characterId});
    final id = (j['sessionId'] ?? '').toString();
    return id.isEmpty ? null : id;
  }

  Future<void> renameSession(String sessionId, String title) async {
    await _post(
        '/api/session/rename', {'sessionId': sessionId, 'title': title});
  }

  /// 删聊天（引擎侧）：幂等，重复删同一个也算成功，离线补删靠它。
  /// 引擎确认落盘才回 200；旧引擎没有这个接口会回 404，
  /// 调用方据此把删除留在待删队列里，不假报删完。
  Future<Map<String, dynamic>> deleteSession(String sessionId,
          {String characterId = ''}) =>
      _post('/api/session/delete', {
        'sessionId': sessionId,
        if (characterId.isNotEmpty) 'characterId': characterId,
      });

  /// SSE 事件流，自动重连（指数退避，上限 30 秒；连接阶段有超时）。
  Stream<Map<String, dynamic>> events() async* {
    var backoff = const Duration(seconds: 2);
    while (true) {
      HttpClient? c;
      final startedAt = DateTime.now();
      final sentCookie = _cookie;
      try {
        c = HttpClient()..connectionTimeout = const Duration(seconds: 3);
        _sse = c;
        final req = await c
            .getUrl(Uri.parse('$_base/api/events'))
            .timeout(const Duration(seconds: 10));
        req.headers.set('accept', 'text/event-stream');
        req.headers.set('cache-control', 'no-cache');
        if (_cookie != null) req.headers.set('cookie', _cookie!);
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          await res.drain<void>();
          throw XiApiException.fromStatus(res.statusCode, '事件流连不上');
        }
        backoff = const Duration(seconds: 2);
        EngineStatus.I.reportConnected();
        await for (final line
            in res.transform(utf8.decoder).transform(const LineSplitter())) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data.isEmpty) continue;
          try {
            final j = jsonDecode(data);
            if (j is Map) {
              // 引擎主动推了新消息/标题/审批：记忆、心情、会话等
              // 读缓存可能已变，失效后下一次打开拉最新，不等过期。
              // 流式 update/status 不算，免得生成中把缓存反复打没。
              if (const {'message', 'title', 'approval'}.contains(j['type'])) {
                _invalidateGetCache();
              }
              yield Map<String, dynamic>.from(j);
            }
          } catch (_) {}
        }
        EngineStatus.I.reportOffline('事件流断了，正在重连', requestStartedAt: startedAt);
        yield {'type': 'offline'};
      } catch (e) {
        final err = XiApiException.fromError(e);
        if (err.kind == XiErrorKind.unauthorized &&
            sentCookie != null &&
            _cookie == sentCookie) {
          // 会话失效：只清这次用的那份，等 XiAutoLogin 重新登录后再连。
          _cookie = null;
        }
        EngineStatus.I.reportOffline(err.message, requestStartedAt: startedAt);
        yield {'type': 'offline'};
      } finally {
        c?.close(force: true);
        if (identical(_sse, c)) _sse = null;
      }
      await Future<void>.delayed(backoff);
      if (backoff < const Duration(seconds: 30)) backoff *= 2;
    }
  }
}
