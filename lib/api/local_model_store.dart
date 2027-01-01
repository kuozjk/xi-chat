import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'model_provider.dart';
import 'secure_config_error.dart';
import 'xi_api.dart';

/// 引擎未连接时也能保存的本机模型配置。
/// 钥匙经 Android Keystore 加密后存应用私有目录；引擎连上后同步到引擎。
class LocalModelStore {
  static const _ch = MethodChannel('xi/audio');

  static Future<void> save(ModelConfig config,
      {bool pendingSync = true}) async {
    final data = jsonEncode({
      ...config.toJson(includeKey: true),
      'pendingSync': pendingSync,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
    await _ch.invokeMethod('secureConfigSet', {'key': 'model', 'value': data});
  }

  /// 读本机模型配置。没存过返回 null；加密配置读坏抛
  /// [SecureConfigException] 显给用户，不静默回 null 假装没填过钥匙。
  static Future<(ModelConfig, bool)?> load() async {
    try {
      final raw =
          await _ch.invokeMethod<String>('secureConfigGet', {'key': 'model'});
      if (raw == null || raw.isEmpty) return null;
      final j = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return (ModelConfig.fromJson(j), j['pendingSync'] == true);
    } on MissingPluginException {
      return null; // 非安卓/测试环境没有原生层，诚实回空
    } catch (e) {
      if (isSecureConfigError(e)) throw secureConfigError(e, '模型钥匙');
      rethrow;
    }
  }

  /// 解析 /models：显示名和思考档位只认接口元数据或已核预置，未知不套通用档位。
  static ModelOption parseFetchedModel(String providerId, Map e) {
    final id = (e['id'] ?? '').toString().trim();
    final known = providerOf(providerId).optionOf(id);
    final display = (e['display_name'] ?? e['displayName'] ?? e['name'] ?? '')
        .toString()
        .trim();
    List<String> efforts = const [];
    var def = '';
    final effort = e['effort'];
    if (effort is Map && effort['supported_levels'] is List) {
      efforts = [
        for (final v in effort['supported_levels'] as List) v.toString()
      ];
      if (providerId == 'deepseek' && efforts.isNotEmpty)
        efforts = ['none', ...efforts];
      def = (effort['default_level'] ?? '').toString();
    }
    final caps = e['capabilities'];
    if (efforts.isEmpty && caps is Map && caps['effort'] is Map) {
      final m = caps['effort'] as Map;
      efforts = [
        for (final k in ['low', 'medium', 'high', 'xhigh', 'max'])
          if (m[k] is Map && (m[k] as Map)['supported'] == true) k
      ];
      def = known?.defaultEffort ?? '';
    }
    if (efforts.isEmpty && known != null) {
      efforts = known.efforts;
      def = known.defaultEffort;
    }
    return ModelOption(
        id,
        display.isNotEmpty
            ? (display.contains(' ') ? display : friendlyModelName(display))
            : (known?.displayName ?? friendlyModelName(id)),
        efforts,
        def);
  }

  /// 填钥匙后向服务商 /models 拉真实模型列表（id + 显示名）。
  static Future<(List<ModelOption>, String)> fetchModels(ModelConfig c) async {
    final problems = c.validate().where((e) => !e.contains('模型名')).toList();
    if (problems.isNotEmpty) return (<ModelOption>[], problems.join('；'));
    final base = c.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url =
        c.providerId == 'anthropic' ? '$base/v1/models' : '$base/models';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 12));
      req.headers.set('accept', 'application/json');
      if (c.providerId == 'anthropic') {
        req.headers.set('x-api-key', c.apiKey.trim());
        req.headers.set('anthropic-version', '2023-06-01');
      } else {
        req.headers.set('authorization', 'Bearer ${c.apiKey.trim()}');
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403)
        return (<ModelOption>[], '钥匙不对或没权限，检查一下再试');
      if (res.statusCode == 402)
        return (<ModelOption>[], '模型账号余额不足，请充值或换一把自己的钥匙');
      if (res.statusCode != 200)
        return (<ModelOption>[], '这家没提供模型列表（${res.statusCode}），先用预置真实模型');
      final j = jsonDecode(body);
      final data = (j is Map ? j['data'] : null);
      if (data is! List) return (<ModelOption>[], '模型列表格式看不懂，先用预置真实模型');
      final out = <ModelOption>[];
      for (final e in data) {
        if (e is! Map) continue;
        final m = parseFetchedModel(c.providerId, e);
        if (m.id.isNotEmpty) out.add(m);
      }
      if (out.isEmpty) return (<ModelOption>[], '没拉到模型，先用预置真实模型');
      return (out, '已拉到 ${out.length} 个真实模型');
    } on SocketException {
      return (<ModelOption>[], '连不上服务，检查网络和服务地址');
    } catch (e) {
      return (<ModelOption>[], '拉模型失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 删了已同步的服务后清掉存下的 id，下次保存重新建，不指着空气。
  static Future<void> clearChannelId(String channelId) async {
    final loaded = await load();
    if (loaded == null || loaded.$1.channelId != channelId) return;
    loaded.$1.channelId = '';
    await save(loaded.$1, pendingSync: loaded.$2);
  }

  /// 引擎连上后把离线配置同步并设为当前模型。
  /// 反复保存复用已有服务（channelId / 同名同地址），不堆新的；
  /// DeepSeek 官方地址只写一份凭据（官方目录有模型走官方，没有走自建，二选一）。
  /// 返回 (是否同步成功, 人话说明)；失败不冒充成功、pending 保留待重试。
  /// 并发合并：自动登录、钥匙状态、模型页可能同时触发，只跑一份，
  /// 不然两份同步会各建一个渠道、互相覆盖本机状态。
  static Future<(bool, String)>? _syncInFlight;
  static bool _syncInFlightForced = false;

  /// [force]：本机记着已同步、但回读确认引擎里没这把钥匙时强制
  /// 重新同步（引擎重启/凭据丢失后靠它自愈，不等用户手动保存）。
  static Future<(bool, String)> syncToEngineDetailed({bool force = false}) {
    final running = _syncInFlight;
    if (running != null) {
      // 在途的是非强制版、可能直接报「已经同步过了」：强制请求
      // 排在它后面真跑一次，不被它吞掉。
      if (force && !_syncInFlightForced) {
        return running.then((_) => syncToEngineDetailed(force: true));
      }
      return running;
    }
    _syncInFlightForced = force;
    _syncInFlight = _syncToEngineDetailed(force: force).whenComplete(() {
      _syncInFlight = null;
      _syncInFlightForced = false;
    });
    return _syncInFlight!;
  }

  static Future<(bool, String)> _syncToEngineDetailed(
      {bool force = false}) async {
    if (!XiApi.I.loggedIn) return (false, '引擎还没连上');
    final (ModelConfig, bool)? loaded;
    try {
      loaded = await load();
    } on SecureConfigException catch (e) {
      return (false, e.message);
    }
    if (loaded == null) return (false, '本机还没存模型配置');
    if (!loaded.$2 && !force) return (true, '已经同步过了');
    final c = loaded.$1;
    final problems = c.validate();
    if (problems.isNotEmpty) return (false, problems.join('；'));
    var stage = '把钥匙写进引擎';
    try {
      String channelId;
      if (isOfficialDeepSeekConfig(c)) {
        final groups = ((await XiApi.I.models())['groups'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (deepSeekUseOfficialChannel(groups, c.model)) {
          await XiApi.I.channelAdd({
            'category': 'official',
            'providerId': 'deepseek-official',
            'apiKey': c.apiKey.trim(),
          });
          channelId = 'deepseek-official';
        } else {
          channelId = await _upsertChannel(c);
        }
      } else {
        channelId = await _upsertChannel(c);
      }
      if (channelId.isEmpty) {
        return (false, '把钥匙写进引擎这一步没成：引擎没返回结果，点「重试同步」再试一次');
      }
      // 先把 id 存回本机：后面设模型失败重试时复用同一个，不再新建。
      c.channelId = channelId;
      await save(c, pendingSync: true);
      stage = '把当前模型切到这家';
      await XiApi.I.setModel(channelId, c.model.trim(),
          reasoningEffort:
              c.reasoningEffort.isEmpty ? null : c.reasoningEffort);
      stage = '把这家存成固定默认';
      await XiApi.I.channelDefault({
        'provider': channelId,
        'model': c.model.trim(),
        'reasoningEffort': c.reasoningEffort,
      });
      // 回读引擎清单验真：钥匙写进去但清单里查不到/没确认配置，
      // 就不冒充同步成功，pending 保留、横幅说清原因可重试。
      // 判定与 KeyStatus 共用 engineHasLocalKey（官方/自建/旧渠道
      // 都认），不再只认刚写入的那个 id。
      stage = '回读确认引擎里真有这把钥匙';
      final back = await XiApi.I.channels(force: true);
      final backChannels = (back['channels'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!engineHasLocalKey(backChannels, c)) {
        return (
          false,
          '钥匙写进引擎了，但回读清单还没确认到这家已配好，点「重试同步」再确认一次'
        );
      }
      await save(c, pendingSync: false);
      return (true, '保存好了，也同步到引擎了');
    } catch (e) {
      return (false, '同步没成（卡在「$stage」这一步）：$e');
    }
  }

  static Future<String> _upsertChannel(ModelConfig c) async {
    List<Map<String, dynamic>> channels = const [];
    try {
      final ch = await XiApi.I.channels();
      channels = (ch['channels'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      // 拉不到清单时按存下的 channelId 复用，不盲目新建堆叠。
      if (c.channelId.isNotEmpty && c.channelId != 'deepseek-official') {
        channels = [
          {
            'id': c.channelId,
            'name': providerOf(c.providerId).name,
            'category': providerOf(c.providerId).category,
            'baseURL': providerOf(c.providerId).engineBaseUrl,
          }
        ];
      }
    }
    final existing = findReusableChannel(channels, c);
    final added =
        await XiApi.I.channelAdd(channelPayloadFor(c, existing: existing));
    return (added['id'] ?? existing?['id'] ?? '').toString();
  }

  static Future<bool> syncToEngineIfPending() async =>
      (await syncToEngineDetailed()).$1;
}
