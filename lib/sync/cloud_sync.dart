import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../api/secure_config_error.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../backup/xi_backup.dart';
import '../character/character.dart';
import '../character/character_switch.dart';

/// 可选云同步：数据先存本机，用户自己备一个 WebDAV 网盘
/// （坚果云、Nextcloud 等）才同步；不填、不开，就完全不联网。
/// 同步文件就是完整备份（不含钥匙/密码），恢复是合并、不删本机。
class CloudSyncConfig {
  bool enabled;
  String url;
  String username;
  String password;
  String folder;
  DateTime? lastSyncAt;
  String lastDirection; // upload / download / ''

  /// 上次同步那份备份的内容指纹（不含导出时间）。
  /// 只比时间会被另一台设备时钟不准骗过去：内容变了就该先问用户。
  String lastSyncFingerprint;

  CloudSyncConfig({
    this.enabled = false,
    this.url = '',
    this.username = '',
    this.password = '',
    this.folder = 'XiCore',
    this.lastSyncAt,
    this.lastDirection = '',
    this.lastSyncFingerprint = '',
  });

  bool get filled =>
      url.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'url': url.trim(),
        'username': username.trim(),
        'password': password,
        'folder': folder.trim().isEmpty ? 'XiCore' : folder.trim(),
        'lastSyncAt': lastSyncAt?.toUtc().toIso8601String(),
        'lastDirection': lastDirection,
        'lastSyncFingerprint': lastSyncFingerprint,
      };

  factory CloudSyncConfig.fromJson(Map<String, dynamic> j) => CloudSyncConfig(
        enabled: j['enabled'] == true,
        url: (j['url'] ?? '').toString(),
        username: (j['username'] ?? '').toString(),
        password: (j['password'] ?? '').toString(),
        folder: (j['folder'] ?? 'XiCore').toString(),
        lastSyncAt: DateTime.tryParse((j['lastSyncAt'] ?? '').toString()),
        lastDirection: (j['lastDirection'] ?? '').toString(),
        lastSyncFingerprint: (j['lastSyncFingerprint'] ?? '').toString(),
      );

  /// 说人话的校验；空列表 = 能用。只走 https，免得密码在路上被看。
  List<String> validate() {
    final out = <String>[];
    final u = Uri.tryParse(url.trim());
    if (u == null || u.host.isEmpty) {
      out.add('网盘地址看不懂，填完整的 https 地址');
    } else if (u.scheme != 'https' &&
        u.host != 'localhost' &&
        u.host != '127.0.0.1') {
      out.add('地址要用 https 开头，不然账号密码不安全');
    }
    if (username.trim().isEmpty) out.add('填一下网盘账号');
    if (password.isEmpty) out.add('填一下网盘密码（有些网盘要用应用密码）');
    return out;
  }

  Uri get _base {
    var s = url.trim();
    if (!s.endsWith('/')) s = '$s/';
    return Uri.parse(s);
  }

  Uri get folderUri => _base.resolve(
      '${Uri.encodeComponent(folder.trim().isEmpty ? 'XiCore' : folder.trim())}/');

  Uri get fileUri => folderUri.resolve('xicore-backup.json');
}

/// 配置（含网盘密码）经 Android Keystore 加密存本机，不进备份文件。
class CloudSyncStore {
  static const _ch = MethodChannel('xi/audio');

  /// 读云同步配置。没存过返回空配置；加密配置读坏抛
  /// [SecureConfigException] 显给用户，不静默回空假装没填过网盘。
  static Future<CloudSyncConfig> load() async {
    try {
      final raw = await _ch
          .invokeMethod<String>('secureConfigGet', {'key': 'cloudSync'});
      if (raw == null || raw.isEmpty) return CloudSyncConfig();
      return CloudSyncConfig.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } on MissingPluginException {
      return CloudSyncConfig();
    } catch (e) {
      if (isSecureConfigError(e)) throw secureConfigError(e, '云同步账号');
      rethrow;
    }
  }

  static Future<void> save(CloudSyncConfig c) async {
    await _ch.invokeMethod('secureConfigSet',
        {'key': 'cloudSync', 'value': jsonEncode(c.toJson())});
  }
}

class CloudResponse {
  final int status;
  final List<int> body;
  const CloudResponse(this.status, this.body);
}

typedef CloudTransport = Future<CloudResponse> Function(
    String method, Uri uri, Map<String, String> headers, List<int>? body);

class CloudSyncException implements Exception {
  final String message;
  const CloudSyncException(this.message);
  @override
  String toString() => message;
}

/// 云端那份和上次同步的不一样（更新，或内容被另一台设备改过），
/// 覆盖前先问用户。
class CloudConflictException extends CloudSyncException {
  final DateTime? remoteAt;

  /// true = 内容指纹对不上（不只是时间新）：可能是另一台设备传的，
  /// 哪怕它的时间看起来更旧也不能静默覆盖。
  final bool contentChanged;
  const CloudConflictException(this.remoteAt, {this.contentChanged = false})
      : super('云端那份和上次同步的不一样，覆盖会把它换掉');
}

class WebDavClient {
  final CloudSyncConfig config;
  final CloudTransport _send;
  WebDavClient(this.config, {CloudTransport? transport})
      : _send = transport ?? _httpSend;

  static Future<CloudResponse> _httpSend(String method, Uri uri,
      Map<String, String> headers, List<int>? body) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 20));
      headers.forEach(req.headers.set);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      final bytes = await res.fold<List<int>>(
          <int>[], (a, b) => a..addAll(b)).timeout(const Duration(seconds: 30));
      return CloudResponse(res.statusCode, bytes);
    } on SocketException {
      throw const CloudSyncException('连不上网盘，检查网络和地址');
    } on TimeoutException {
      throw const CloudSyncException('网盘半天没回话，再试一次');
    } finally {
      client.close(force: true);
    }
  }

  Map<String, String> get _auth => {
        'authorization':
            'Basic ${base64Encode(utf8.encode('${config.username.trim()}:${config.password}'))}',
      };

  void _check(CloudResponse r, {List<int> ok = const [200, 201, 204, 207]}) {
    if (ok.contains(r.status)) return;
    throw CloudSyncException(switch (r.status) {
      401 || 403 => '账号或密码不对（有些网盘要用应用密码）',
      404 => '网盘里还没这个文件夹或文件',
      409 => '网盘文件夹还没建好，再试一次',
      507 => '网盘空间满了',
      _ => '网盘没答应（${r.status}），再试一次',
    });
  }

  Future<void> testConnection() async {
    final r =
        await _send('PROPFIND', config._base, {..._auth, 'depth': '0'}, null);
    _check(r);
  }

  Future<void> _ensureFolder() async {
    final r = await _send('MKCOL', config.folderUri, _auth, null);
    // 201 新建、405 已存在都算好
    _check(r, ok: const [201, 204, 405]);
  }

  /// 云端备份（没有返回 null）。
  Future<Map<String, dynamic>?> downloadBackup() async {
    final r = await _send('GET', config.fileUri, _auth, null);
    if (r.status == 404) return null;
    _check(r, ok: const [200]);
    try {
      final j = jsonDecode(utf8.decode(r.body));
      if (j is! Map) throw const FormatException();
      return Map<String, dynamic>.from(j);
    } catch (_) {
      throw const CloudSyncException('云端那份备份看不懂，可能被改坏了');
    }
  }

  Future<void> uploadBackup(Map<String, dynamic> backup) async {
    await _ensureFolder();
    final bytes =
        utf8.encode(const JsonEncoder.withIndent('  ').convert(backup));
    final r = await _send('PUT', config.fileUri,
        {..._auth, 'content-type': 'application/json'}, bytes);
    _check(r, ok: const [200, 201, 204]);
  }
}

DateTime? backupExportedAt(Map<String, dynamic>? b) =>
    b == null ? null : DateTime.tryParse((b['exportedAt'] ?? '').toString());

/// 备份内容指纹：去掉导出时间、键排序后做双哈希。
/// 只用来判断「是不是上次同步的那份」，不是安全校验。
String backupFingerprint(Map<String, dynamic> b) {
  Object? canon(Object? v, {bool top = false}) {
    if (v is Map) {
      final keys = v.keys.map((e) => e.toString()).toList()..sort();
      return {
        for (final k in keys)
          if (!(top && k == 'exportedAt')) k: canon(v[k]),
      };
    }
    if (v is List) return v.map((e) => canon(e)).toList();
    return v;
  }

  final bytes = utf8.encode(jsonEncode(canon(b, top: true)));
  var fnv = 0x811c9dc5;
  var djb = 5381;
  for (final byte in bytes) {
    fnv = ((fnv ^ byte) * 0x01000193) & 0xffffffff;
    djb = ((djb * 33) ^ byte) & 0xffffffff;
  }
  return '${fnv.toRadixString(16)}-${djb.toRadixString(16)}-${bytes.length}';
}

/// 云端那份是不是和上次同步的不一样（该先问用户再覆盖）。
/// 有指纹比指纹；旧版本没存指纹时退回比时间，不误报。
bool cloudRemoteConflicts(CloudSyncConfig c, Map<String, dynamic>? remote) {
  if (remote == null) return false;
  if (c.lastSyncFingerprint.isNotEmpty) {
    return backupFingerprint(remote) != c.lastSyncFingerprint;
  }
  final remoteAt = backupExportedAt(remote);
  return c.lastSyncAt == null ||
      (remoteAt != null && remoteAt.isAfter(c.lastSyncAt!));
}

/// 上传：先看云端是不是更新的一份，是就抛冲突让界面问用户。
Future<String> cloudUpload(CloudSyncConfig c,
    {bool force = false, WebDavClient? client}) async {
  final dav = client ?? WebDavClient(c);
  if (!force) {
    final remote = await dav.downloadBackup();
    if (cloudRemoteConflicts(c, remote)) {
      throw CloudConflictException(backupExportedAt(remote),
          contentChanged: c.lastSyncFingerprint.isNotEmpty);
    }
  }
  await XiAutoLogin.ensure();
  Map<String, dynamic>? engine;
  if (XiApi.I.loggedIn) {
    try {
      engine = await XiApi.I.backupAll();
    } catch (_) {}
  }
  final backup = XiBackup.compose(engine);
  await dav.uploadBackup(backup);
  c.lastSyncAt = backupExportedAt(backup) ?? DateTime.now();
  c.lastDirection = 'upload';
  c.lastSyncFingerprint = backupFingerprint(backup);
  var recorded = true;
  try {
    await CloudSyncStore.save(c);
  } catch (_) {
    recorded = false; // 已上传成功，只是本机同步记录没存上，别报没成
  }
  if (!recorded) {
    return '已经传到网盘了，但本机同步记录没存上；下次上传可能会先问你覆盖不覆盖';
  }
  return engine != null
      ? '同步好了：全部角色、本机记忆、设置和引擎数据都在你的网盘里（不含钥匙）'
      : '引擎没连上，只同步了本机部分：全部角色、本机记忆和设置（不含钥匙）';
}

/// 下载预览的人话摘要，恢复前先给用户看。
String cloudBackupSummary(Map<String, dynamic> b) {
  final data = b['data'] is Map ? b['data'] as Map : const {};
  final local = data['local'] is Map ? data['local'] as Map : const {};
  final chars =
      local['characters'] is Map ? local['characters'] as Map : const {};
  final charCount = chars['list'] is List ? (chars['list'] as List).length : 0;
  final mems = local['localMemories'] is List
      ? (local['localMemories'] as List).length
      : 0;
  final engineMems =
      data['memories'] is List ? (data['memories'] as List).length : 0;
  final moments =
      data['moments'] is List ? (data['moments'] as List).length : 0;
  final at = backupExportedAt(b)?.toLocal();
  final when = at == null
      ? '时间不明'
      : '${at.month}月${at.day}日 ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  final chat = XiBackup.chatCount(b);
  return '$when 的备份：角色 $charCount 个、本机记忆 $mems 条'
      '${engineMems > 0 ? '、引擎记忆 $engineMems 条' : ''}'
      '${moments > 0 ? '、动态 $moments 条' : ''}'
      '${chat > 0 ? '、聊天 $chat 条（恢复时存成本机留档，不能变回可继续聊的聊天）' : ''}'
      '。恢复是合并，不删现在的。';
}

/// 下载恢复：和从文件恢复同一套（import_export_ui 的完整备份恢复）——
/// 本机部分合并、聊天真存成本机留档、发给引擎只发精简包
/// （记忆/动态/人设，聊天和本机部分不发，也不撞引擎体积上限），
/// 权限开关不跟着打开。引擎那部分失败单独报，不假报整体失败。
/// [engineRestore]/[ensureLogin] 是测试接缝，默认走真引擎。
Future<String> cloudDownloadRestore(
    CloudSyncConfig c, Map<String, dynamic> backup,
    {Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
        engineRestore,
    Future<void> Function()? ensureLogin}) async {
  final local = await XiBackup.restoreLocal(backup);
  // 聊天真存成本机留档（引擎不支持导回会话，文案明说）。
  final chat = await XiBackup.archiveChat(backup);
  var engineDone = false;
  var engineFailed = false;
  Map<dynamic, dynamic> m = const {};
  if (XiBackup.hasEnginePart(backup)) {
    await (ensureLogin?.call() ?? XiAutoLogin.ensure());
    if (engineRestore != null || XiApi.I.loggedIn) {
      try {
        final res =
            await (engineRestore?.call(XiBackup.engineRestorePayload(backup)) ??
                XiApi.I.restoreAll(XiBackup.engineRestorePayload(backup)));
        final re = res['restored'];
        m = re is Map ? re : const {};
        engineDone = true;
      } catch (_) {
        // 本机部分/留档已经好了，引擎失败单独报
        engineFailed = true;
      }
    }
  }
  if (local != null) unawaited(switchCharacter(CharacterStore.I.activeId));
  c.lastSyncAt = backupExportedAt(backup) ?? DateTime.now();
  c.lastDirection = 'download';
  c.lastSyncFingerprint = backupFingerprint(backup);
  var partsNote = '';
  try {
    await CloudSyncStore.save(c);
  } on SecureConfigException catch (e) {
    partsNote = '恢复好了，但同步记录没存上：${e.message}';
  } catch (_) {
    partsNote = '本机同步记录没存上，下次同步可能会先问你';
  }
  final parts = <String>[
    if (partsNote.isNotEmpty) partsNote,
    if (local != null)
      '角色新增 ${local.charactersAdded}、更新 ${local.charactersUpdated}，'
          '本机记忆新增 ${local.memories} 条${local.settings ? '，设置已恢复' : ''}，'
          '现在陪你的是「${local.activeName}」',
    if (engineDone)
      '引擎记忆 ${m['memories'] ?? 0} 条，动态 ${m['moments'] ?? 0} 条，'
          '人设${m['persona'] == true ? '已恢复' : '没改'}',
    if (chat.count > 0)
      chat.saved
          ? '聊天 ${chat.count} 条已存成本机留档${chat.alreadyThere ? '（之前存过）' : ''}，'
              '不能变回可继续聊的聊天'
          : '聊天留档没存上，云端那份先别删',
    if (engineFailed) '引擎那部分这次没恢复成（本机部分已经好了），连上后再下载一次',
    if (!engineDone && !engineFailed && XiBackup.hasEnginePart(backup))
      '引擎还没连上，引擎里的记忆/动态/人设还没恢复，连上后再下载一次',
    if (local == null && !engineDone && chat.count == 0) '云端那份里没有可恢复的内容',
  ];
  return '恢复好了：${parts.join('；')}';
}
