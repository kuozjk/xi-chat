import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../xi_paths.dart';
import 'dart:typed_data';

/// 汐网关（xiaoxi-unify）的 /api 客户端：登录、历史、发送、事件流。
class XiApi {
  static final XiApi I = XiApi._();
  XiApi._();

  /// release 包默认连自带引擎（3083）；debug 开发包默认连旧引擎（3082）。
  static const bool isRelease = bool.fromEnvironment('dart.vm.product');
  static String _base = isRelease ? 'http://127.0.0.1:3083' : 'http://127.0.0.1:3082';
  static String get base => _base;
  final HttpClient _http = HttpClient();
  HttpClient? _sse;
  String? _cookie;

  File get _store => XiPaths.file('xi_auth_${Uri.parse(_base).port}.json');
  File get _baseFile => XiPaths.file('xi_base.txt');

  bool get loggedIn => _cookie != null;
  String? get cookie => _cookie;

  Future<void> _load() async {
    try {
      final j = jsonDecode(await _store.readAsString()) as Map<String, dynamic>;
      final pin = j['pin'] as String?;
      if (pin != null && await login(pin)) return;
    } catch (_) {}
    _cookie = null;
  }

  Future<bool> login(String pin) async {
    final req = await _http.postUrl(Uri.parse('$_base/api/login'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'pin': pin.trim()}));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) return false;
    final sc = res.headers['set-cookie'];
    if (sc == null || sc.isEmpty) return false;
    _cookie = sc.first.split(';').first;
    try {
      await _store.writeAsString(jsonEncode({'pin': pin.trim(), 'cookie': _cookie}));
    } catch (_) {}
    return true;
  }

  Future<void> restore() async {
    try {
      final s = (await _baseFile.readAsString()).trim();
      if (s.startsWith('http')) _base = s;
    } catch (_) {}
    await _load();
  }

  static Future<void> setBase(String url) async {
    var b = url.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    _base = b;
    try {
      await XiPaths.file('xi_base.txt').writeAsString(b);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _get(String path) async {
    final req = await _http.getUrl(Uri.parse('$_base$path'));
    if (_cookie != null) req.headers.set('cookie', _cookie!);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    final j = jsonDecode(body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      throw HttpException((j['error'] ?? '请求失败').toString());
    }
    return j;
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

  Future<Map<String, dynamic>> send(String text, {List<Map<String, dynamic>>? attachments, Map<String, dynamic>? quote, bool? steer}) async {
    final body = <String, dynamic>{'text': text, 'client': 'app', 'async': true};
    if (steer != null) body['steer'] = steer;
    if (attachments != null && attachments.isNotEmpty) {
      body['attachments'] = attachments.map((a) => {'id': a['id']}).toList();
    }
    if (quote != null && quote['id'] != null && quote['text'] != null) {
      body['quote'] = {'id': quote['id'], 'text': quote['text'], 'role': quote['role'] ?? 'assistant'};
    }
    final j = await _post('/api/send', body);
    if (j['ok'] == false) throw HttpException((j['error'] ?? '没发出去').toString());
    return j;
  }

  Future<Map<String, dynamic>> upload({required String name, required String mime, required String base64Data}) async {
    final j = await _post('/api/upload', {
      'name': name,
      'mime': mime,
      'data': 'data:$mime;base64,$base64Data',
    });
    return Map<String, dynamic>.from(j['attachment'] as Map);
  }

  Future<void> cancel() async {
    final req = await _http.postUrl(Uri.parse('$_base/api/cancel'));
    req.headers.contentType = ContentType.json;
    if (_cookie != null) req.headers.set('cookie', _cookie!);
    req.write('{}');
    await (await req.close()).drain<void>();
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final req = await _http.postUrl(Uri.parse('$_base$path'));
    req.headers.contentType = ContentType.json;
    if (_cookie != null) req.headers.set('cookie', _cookie!);
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    final j = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    if (res.statusCode != 200 || j is! Map) {
      throw HttpException(j is Map ? (j['error'] ?? '请求失败').toString() : '请求失败');
    }
    return Map<String, dynamic>.from(j);
  }

  Future<String> asr(String dataUrl, {String? mode, String? lang}) async {
    final j = await _post('/api/asr', {
      'data': dataUrl,
      if (mode != null && mode.isNotEmpty) 'mode': mode,
      if (lang != null && lang.isNotEmpty) 'lang': lang,
    });
    return (j['text'] ?? '').toString();
  }

  Future<Map<String, dynamic>> tts(String messageId, {String? mode}) async {
    return _post('/api/tts', {'id': messageId, if (mode != null) 'mode': mode});
  }

  Future<Map<String, dynamic>> ttsText(String text, {String? mode, double? speed}) async {
    return _post('/api/tts', {
      'text': text,
      if (mode != null) 'mode': mode,
      if (speed != null) 'speed': speed,
    });
  }

  Future<Map<String, dynamic>> compactStatus() => _get('/api/compact');
  Future<Map<String, dynamic>> compact() => _post('/api/compact', {});

  Future<Map<String, dynamic>> goalGet() => _get('/api/goal');
  Future<Map<String, dynamic>> goalAction(Map<String, dynamic> body) =>
      _post('/api/goal', body);

  Future<Map<String, dynamic>> backupAll() => _get('/api/backup');
  Future<Map<String, dynamic>> restoreAll(Map<String, dynamic> data) =>
      _post('/api/restore', data);

  Future<Map<String, dynamic>> voice() => _get('/api/voice');
  Future<Map<String, dynamic>> voiceSave(Map<String, dynamic> body) =>
      _post('/api/voice/save', body);
  Future<Map<String, dynamic>> voiceTest(Map<String, dynamic> body) =>
      _post('/api/voice/test', body);

  Future<Map<String, dynamic>> models() => _get('/api/models');

  Future<Map<String, dynamic>> currentModel() => _get('/api/model');

  Future<void> setModel(String provider, String model, {String? reasoningEffort}) async {
    final body = <String, dynamic>{'provider': provider, 'model': model};
    if (reasoningEffort != null && reasoningEffort.isNotEmpty) {
      body['reasoningEffort'] = reasoningEffort;
    }
    await _post('/api/model', body);
  }

  Future<Map<String, dynamic>> account() => _get('/api/account');

  Future<Map<String, dynamic>> accountLogin() => _post('/api/account/login', {});

  Future<Map<String, dynamic>> accountLogout() => _post('/api/account/logout', {});

  Future<Map<String, dynamic>> plugins() => _get('/api/plugins');

  Future<void> pluginToggle(String name, bool enabled) =>
      _post('/api/plugins/toggle', {'name': name, 'enabled': enabled});

  Future<Map<String, dynamic>> skills() => _get('/api/skills');

  Future<Map<String, dynamic>> tasks() => _get('/api/tasks');

  Future<Map<String, dynamic>> taskNew(String title, String prompt, String time) =>
      _post('/api/task/new', {'title': title, 'prompt': prompt, 'time': time});

  Future<Map<String, dynamic>> taskRun(String id) => _post('/api/task/run', {'id': id});

  Future<Map<String, dynamic>> proactive() => _get('/api/proactive');

  Future<Map<String, dynamic>> setProactive(bool on) =>
      _post('/api/proactive', {'on': on});

  Future<Map<String, dynamic>> setProactiveCfg(Map<String, dynamic> body) =>
      _post('/api/proactive', body);

  Future<Map<String, dynamic>> exportChat() => _get('/api/export');

  Future<String> exportHtml() => _getText('/api/export?format=html');

  Future<String> _getText(String path) async {
    final req = await _http.getUrl(Uri.parse('$_base$path'));
    if (_cookie != null) req.headers.set('cookie', _cookie!);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      throw HttpException(body.length > 120 ? body.substring(0, 120) : body);
    }
    return body;
  }

  Future<List<int>> attachmentBytes(String id) async {
    final req = await _http.getUrl(Uri.parse('$_base/api/att?id=$id'));
    if (_cookie != null) req.headers.set('cookie', _cookie!);
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('下载失败（${res.statusCode}）');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Map<String, dynamic>> approvals() => _get('/api/approvals');

  Future<Map<String, dynamic>> answerApproval(String id, String decision) =>
      _post('/api/approval', {'id': id, 'decision': decision});

  Future<Map<String, dynamic>> files([String? path]) => _get(
      '/api/files${path == null || path.isEmpty ? '' : '?path=${Uri.encodeQueryComponent(path)}'}');

  Future<Map<String, dynamic>> filesUpload(String path, String name, String base64) =>
      _post('/api/files/upload', {'path': path, 'name': name, 'data': base64});

  Future<Map<String, dynamic>> file(String path) =>
      _get('/api/file?path=${Uri.encodeQueryComponent(path)}');

  Future<Map<String, dynamic>> persona() => _get('/api/persona');

  Future<Map<String, dynamic>> mood() => _get('/api/mood');
  Future<Map<String, dynamic>> channels() => _get('/api/channels');

  Future<Map<String, dynamic>> queue() => _get('/api/queue');
  Future<Map<String, dynamic>> queueAction(String itemId, String action) =>
      _post('/api/queue/action', {'itemId': itemId, 'action': action});
  Future<Map<String, dynamic>> channelModels(
          {String api = '', String baseURL = '', String apiKey = '', String providerId = '', String keyRef = ''}) =>
      _post('/api/channels/models', {
        'api': api,
        'baseURL': baseURL,
        'apiKey': apiKey,
        'providerId': providerId,
        'keyRef': keyRef,
      });
  Future<Map<String, dynamic>> channelAdd(Map<String, dynamic> body) =>
      _post('/api/channels', body);
  Future<Map<String, dynamic>> channelDelete(String id) =>
      _post('/api/channels/delete', {'id': id});
  Future<Map<String, dynamic>> channelDefault(Map<String, dynamic> body) =>
      _post('/api/channels/default', body);
  Future<Map<String, dynamic>> channelAuthFlows() =>
      _get('/api/channels/auth/flows');
  Future<Map<String, dynamic>> channelAuthState(String key) =>
      _get('/api/channels/auth/state?key=${Uri.encodeQueryComponent(key)}');
  Future<Map<String, dynamic>> channelAuthStart(String key, String method) =>
      _post('/api/channels/auth/start', {'key': key, 'method': method});
  Future<Map<String, dynamic>> channelAuthAnswer(String key, String text) =>
      _post('/api/channels/auth/answer', {'key': key, 'text': text});
  Future<Map<String, dynamic>> channelAuthCancel(String key) =>
      _post('/api/channels/auth/cancel', {'key': key});


  Future<Map<String, dynamic>> clearMemory() => _post('/api/memory/clear', {});

  Future<Map<String, dynamic>> momentPost(String text) =>
      _post('/api/moment/new', {'text': text});

  Future<Map<String, dynamic>> memoryAdd(String text, {String category = ''}) =>
      _post('/api/memory/add', {'text': text, if (category.isNotEmpty) 'category': category});

  Future<Map<String, dynamic>> savePersona(String name, String text) =>
      _post('/api/persona', {'name': name, 'text': text});

  Future<Map<String, dynamic>> pat() => _post('/api/pat', {});

  Future<Map<String, dynamic>> plan() => _get('/api/plan');

  Future<Map<String, dynamic>> setPlan(bool active) =>
      _post('/api/plan', {'active': active});

  Future<Map<String, dynamic>> memory() => _get('/api/memory');

  Future<Map<String, dynamic>> memoryDelete(String id) =>
      _post('/api/memory/delete', {'id': id});

  Future<Map<String, dynamic>> moments() => _get('/api/moments');

  Future<Map<String, dynamic>> momentNew() => _post('/api/moment/new', {});

  Future<Map<String, dynamic>> momentLike(String id) =>
      _post('/api/moment/like', {'id': id});

  Future<Map<String, dynamic>> momentComment(String id, String text) =>
      _post('/api/moment/comment', {'id': id, 'text': text});

  Future<Map<String, dynamic>> permission() => _get('/api/permission');

  Future<Map<String, dynamic>> setPermission(String preset) =>
      _post('/api/permission', {'preset': preset});

  Future<Map<String, dynamic>> sessionInfo() => _get('/api/session');

  Future<Map<String, dynamic>> sessionsRaw() => _get('/api/sessions');

  Future<void> setSession(String sessionId) async {
    await _post('/api/session', {'sessionId': sessionId});
  }

  Future<String?> newSession() async {
    final j = await _post('/api/session/new', {});
    final id = (j['sessionId'] ?? '').toString();
    return id.isEmpty ? null : id;
  }

  Future<void> renameSession(String sessionId, String title) async {
    await _post('/api/session/rename', {'sessionId': sessionId, 'title': title});
  }

  /// SSE 事件流，自动重连。
  Stream<Map<String, dynamic>> events() async* {
    while (true) {
      try {
        final c = HttpClient();
        _sse = c;
        final req = await c.getUrl(Uri.parse('$_base/api/events'));
        req.headers.set('accept', 'text/event-stream');
        req.headers.set('cache-control', 'no-cache');
        if (_cookie != null) req.headers.set('cookie', _cookie!);
        final res = await req.close();
        if (res.statusCode != 200) {
          await res.drain<void>();
          throw HttpException('事件流 ${res.statusCode}');
        }
        await for (final line
            in res.transform(utf8.decoder).transform(const LineSplitter())) {
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data.isEmpty) continue;
          try {
            final j = jsonDecode(data);
            if (j is Map) yield Map<String, dynamic>.from(j);
          } catch (_) {}
        }
        yield {'type': 'offline'};
      } catch (_) {
        yield {'type': 'offline'};
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
}
