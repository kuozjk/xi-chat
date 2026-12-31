import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'model_provider.dart';
import 'xi_api.dart';

/// 引擎未连接时也能保存的本机模型配置。
/// 钥匙经 Android Keystore 加密后存应用私有目录；引擎连上后同步为渠道。
class LocalModelStore {
  static const _ch = MethodChannel('xi/audio');

  static Future<void> save(ModelConfig config, {bool pendingSync = true}) async {
    final data = jsonEncode({
      ...config.toJson(includeKey: true),
      'pendingSync': pendingSync,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    });
    await _ch.invokeMethod('secureConfigSet', {'key': 'model', 'value': data});
  }

  static Future<(ModelConfig, bool)?> load() async {
    try {
      final raw = await _ch.invokeMethod<String>('secureConfigGet', {'key': 'model'});
      if (raw == null || raw.isEmpty) return null;
      final j = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return (ModelConfig.fromJson(j), j['pendingSync'] == true);
    } catch (_) {
      return null;
    }
  }

  static String _apiStyle(ModelConfig c) {
    if (c.providerId == 'anthropic') return 'anthropic-messages';
    if (c.providerId == 'gemini') return 'google-generative-ai';
    return 'openai-completions';
  }

  /// 解析 /models：显示名和思考档位只认接口元数据或已核预置，未知不套通用档位。
  static ModelOption parseFetchedModel(String providerId, Map e) {
    final id = (e['id'] ?? '').toString().trim();
    final known = providerOf(providerId).optionOf(id);
    final display = (e['display_name'] ?? e['displayName'] ?? e['name'] ?? '').toString().trim();
    List<String> efforts = const [];
    var def = '';
    final effort = e['effort'];
    if (effort is Map && effort['supported_levels'] is List) {
      efforts = [for (final v in effort['supported_levels'] as List) v.toString()];
      if (providerId == 'deepseek' && efforts.isNotEmpty) efforts = ['none', ...efforts];
      def = (effort['default_level'] ?? '').toString();
    }
    final caps = e['capabilities'];
    if (efforts.isEmpty && caps is Map && caps['effort'] is Map) {
      final m = caps['effort'] as Map;
      efforts = [for (final k in ['low','medium','high','xhigh','max'])
        if (m[k] is Map && (m[k] as Map)['supported'] == true) k];
      def = known?.defaultEffort ?? '';
    }
    if (efforts.isEmpty && known != null) {
      efforts = known.efforts;
      def = known.defaultEffort;
    }
    return ModelOption(id, display.isNotEmpty ? display : (known?.displayName ?? id), efforts, def);
  }

  /// 填钥匙后向服务商 /models 拉真实模型列表（id + 显示名）。
  static Future<(List<ModelOption>, String)> fetchModels(ModelConfig c) async {
    final problems = c.validate().where((e) => !e.contains('模型名')).toList();
    if (problems.isNotEmpty) return (<ModelOption>[], problems.join('；'));
    final base = c.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = c.providerId == 'anthropic' ? '$base/v1/models' : '$base/models';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 12));
      req.headers.set('accept', 'application/json');
      if (c.providerId == 'anthropic') {
        req.headers.set('x-api-key', c.apiKey.trim());
        req.headers.set('anthropic-version', '2023-06-01');
      } else {
        req.headers.set('authorization', 'Bearer ${c.apiKey.trim()}');
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) return (<ModelOption>[], '钥匙不对或没权限，检查一下再试');
      if (res.statusCode == 402) return (<ModelOption>[], '模型账号余额不足，请充值或换一把自己的钥匙');
      if (res.statusCode != 200) return (<ModelOption>[], '这家没提供模型列表（${res.statusCode}），先用预置真实模型');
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
      return (<ModelOption>[], '连不上服务，检查网络和接口地址');
    } catch (e) {
      return (<ModelOption>[], '拉模型失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 直接向服务商拉模型列表验证地址+钥匙，不依赖本机引擎。
  static Future<String> testConnection(ModelConfig c) async {
    final problems = c.validate();
    if (problems.isNotEmpty) return problems.join('；');
    final base = c.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = c.providerId == 'anthropic' ? '$base/v1/models' : '$base/models';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 12));
      req.headers.set('accept', 'application/json');
      if (c.providerId == 'anthropic') {
        req.headers.set('x-api-key', c.apiKey.trim());
        req.headers.set('anthropic-version', '2023-06-01');
      } else {
        req.headers.set('authorization', 'Bearer ${c.apiKey.trim()}');
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) return '钥匙不对或没权限，检查一下再试';
      if (res.statusCode == 402) return '模型账号余额不足，请充值或换一把自己的钥匙';
      if (res.statusCode != 200) return '服务返回错误（${res.statusCode}），检查地址和模型名';
      if (!body.contains(c.model.trim())) return '连上了，但模型列表里没看到这个模型名，保存前再核对一下';
      return '连接成功，模型可用';
    } on SocketException {
      return '连不上服务，检查网络和接口地址';
    } catch (e) {
      return '测试失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  /// 引擎连上后把离线配置同步成渠道并设为当前模型。
  static Future<bool> syncToEngineIfPending() async {
    if (!XiApi.I.loggedIn) return false;
    final loaded = await load();
    if (loaded == null || !loaded.$2) return false;
    final c = loaded.$1;
    if (c.validate().isNotEmpty) return false;
    final preset = providerOf(c.providerId);
    final added = await XiApi.I.channelAdd({
      'id': '',
      'category': 'custom',
      'name': preset.name,
      'api': _apiStyle(c),
      'baseURL': c.providerId == 'gemini' ? c.baseUrl.trim().replaceAll('/v1beta/openai', '/v1beta') : c.baseUrl.trim(),
      'apiKey': c.apiKey.trim(),
      'models': [
        {
          'id': c.model.trim(),
          'name': preset.optionOf(c.model.trim())?.displayName ?? c.model.trim(),
          'reasoningEfforts': preset.optionOf(c.model.trim())?.efforts ??
              (c.reasoningEffort.isEmpty ? const <String>[] : [c.reasoningEffort]),
          'defaultEffort': preset.optionOf(c.model.trim())?.defaultEffort ?? '',
        }
      ],
    });
    final id = (added['id'] ?? '').toString();
    if (id.isEmpty) return false;
    await XiApi.I.setModel(id, c.model.trim(),
        reasoningEffort: c.reasoningEffort.isEmpty ? null : c.reasoningEffort);
    await XiApi.I.channelDefault({
      'provider': id,
      'model': c.model.trim(),
      'reasoningEffort': c.reasoningEffort,
    });
    await save(c, pendingSync: false);
    return true;
  }
}
