import 'dart:convert';
import 'dart:io';

import '../character/character.dart';
import '../memory/local_memory.dart';
import '../theme/app_prefs.dart';
import '../xi_paths.dart';
import 'xi_backup.dart';

/// 角色包导入导出 + 旧文件兼容导入（纯本机，不碰钥匙/密码）。
///
/// 支持（都有现有代码证据，不是猜的）：
/// - XiCore 角色包（本文件导出）：人设 + 记忆 + 头像图 + 声音配置。
/// - 完整备份 v2（data.local 多角色/本机记忆/设置 + 引擎部分）与
///   旧版引擎备份 v1（data.memories/moments/persona，chat 只留档）。
/// - 旧多角色档案 characters.json 形态 {activeId, characters:[...]}、
///   旧单角色 character.json 形态（name/personaText/...）。
/// - 旧软件人设文件 personas.json 形态 {personas:[{name,text}], current}。
/// - 旧软件记忆文件 {memories:[{text,at,category,tags}]} / {items:[...]}。
/// - 纯文本人设/记忆（.txt/.md）：按文件名与内容尽量识别，预览可改判。
/// 不支持就明确说不支持（压缩包、网页、只有聊天记录、看不懂的结构），
/// 绝不假报导入成功。钥匙/密码类字段与像钥匙的字符串一律不带进来。
class CharacterPack {
  static const kind = 'character-pack';
  static const version = 1;

  /// 导入上限 28MB：与文件选择器 30MB 上限对齐留余量，
  /// 自己的完整备份（聊天+动态+记忆）不再被 12MB 旧上限拒掉；
  /// 发给引擎恢复时只发精简包，不撞引擎 16MB 上限。
  static const maxFileBytes = 28 * 1024 * 1024;
  static const maxFileMb = 28;
  static const maxAvatarBytes = 3 * 1024 * 1024;
  static const maxPersonaChars = 20000;

  /// 导出一个角色包。头像图存在且不太大就把图片本身带上；
  /// 带不上时在包里如实写明（avatarNote），不假装有头像。
  static Future<Map<String, dynamic>> exportPack(CharacterProfile ch) async {
    Map<String, dynamic>? avatar;
    String? avatarNote;
    if (ch.avatarPath.isNotEmpty) {
      try {
        final f = File(ch.avatarPath);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          if (bytes.length <= maxAvatarBytes) {
            final ext = _extOf(ch.avatarPath);
            avatar = {
              'fileName': 'avatar.$ext',
              'mime': _mimeOf(ext),
              'base64': base64Encode(bytes),
            };
          } else {
            avatarNote = '头像图太大了，没带上';
          }
        } else {
          avatarNote = '头像图在本机找不到了，没带上';
        }
      } catch (_) {
        avatarNote = '头像图读不出来，没带上';
      }
    }
    final memories = LocalMemoryStore.forCharacter(ch.id)
        .map((e) => {
              'text': e.text,
              'createdAt': e.createdAt,
              'updatedAt': e.updatedAt,
            })
        .toList();
    final pack = <String, dynamic>{
      'app': 'xicore',
      'kind': kind,
      'version': version,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'note': 'XiCore 角色包：人设、记忆、头像和声音配置。'
          '不含任何钥匙、密码、账号和聊天记录。',
      'character': {
        'templateId': ch.templateId,
        'name': ch.name,
        'callUser': ch.callUser,
        'selfCall': ch.selfCall,
        'personaText': ch.personaText,
        if (avatar != null) 'avatar': avatar,
        if (avatarNote != null) 'avatarNote': avatarNote,
        'voice': {
          'voiceId': ch.voiceId,
          'speed': AppPrefs.I.ttsSpeed,
        },
      },
      'memories': memories,
    };
    // 写文件前再扫一遍钥匙类字段（头像 base64 不受影响，键名不命中）
    return XiBackup.stripSecrets(pack) as Map<String, dynamic>;
  }

  static String fileNameFor(CharacterProfile ch) {
    final safe = ch.name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');
    return '${safe.isEmpty ? '角色' : safe}-角色包.json';
  }

  static String _extOf(String path) {
    final ext = path.contains('.') ? path.split('.').last.toLowerCase() : 'png';
    return const ['png', 'jpg', 'jpeg', 'webp', 'gif'].contains(ext)
        ? ext
        : 'png';
  }

  static String _mimeOf(String ext) => switch (ext) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        _ => 'image/png',
      };
}

/// 解析出来的一位待导入角色（还没落盘）。
class ParsedCharacter {
  String name;
  String templateId;
  String callUser;
  String selfCall;
  String personaText;
  String voiceId;
  double? voiceSpeed;
  List<int>? avatarBytes;
  String avatarExt;
  ParsedCharacter({
    required this.name,
    this.templateId = 'blank',
    this.callUser = '你',
    this.selfCall = '我',
    required this.personaText,
    this.voiceId = '',
    this.voiceSpeed,
    this.avatarBytes,
    this.avatarExt = 'png',
  });
}

class ParsedMemory {
  /// 归哪位待导入角色（下标）；-1 = 记到当前角色名下。
  final int ownerIndex;
  final String text;
  final int createdAt;
  const ParsedMemory(this.ownerIndex, this.text, this.createdAt);
}

/// 选完文件先给用户看的预览。unsupported 非空 = 这个文件导不了，
/// 界面只显示原因，不给导入按钮。
class ImportPreview {
  final String formatLabel;
  final List<ParsedCharacter> characters;
  final List<ParsedMemory> memories;
  final List<String> warnings;

  /// 完整备份的原始内容（走合并恢复，不新建角色）。
  final Map<String, dynamic>? rawBackup;

  /// 旧版备份里的动态：角色/记忆先落本机，动态再按新角色归属恢复。
  final List<Map<String, dynamic>> legacyMoments;

  /// 备份里的聊天记录：恢复时存成本机留档（引擎不支持导回会话）。
  final List<Map<String, dynamic>> legacyChat;
  final String? unsupported;

  /// 纯文本可改判：原文与文件名留着，预览里切「当人设/当记忆」重解析。
  final String? plainText;
  final String plainFileName;
  final bool plainAsMemory;

  const ImportPreview({
    required this.formatLabel,
    this.characters = const [],
    this.memories = const [],
    this.warnings = const [],
    this.rawBackup,
    this.legacyMoments = const [],
    this.legacyChat = const [],
    this.unsupported,
    this.plainText,
    this.plainFileName = '',
    this.plainAsMemory = false,
  });

  bool get isFullBackup => rawBackup != null;
  bool get canImport => unsupported == null;

  ImportPreview reparsePlain({required bool asMemory}) =>
      ImportParser.parseText(plainText ?? '',
          fileName: plainFileName, forceAsMemory: asMemory);
}

class ImportResult {
  final int charactersAdded;
  final int charactersUpdated;
  final int memoriesAdded;
  final List<String> characterNames;
  final List<String> characterIds;
  final String? switchedToName;
  final String? switchedToId;
  final List<String> warnings;

  /// 聊天留档条数与是否存上（0 = 文件里没有聊天）。
  final int chatArchived;
  final bool chatArchiveSaved;
  const ImportResult({
    this.charactersAdded = 0,
    this.charactersUpdated = 0,
    this.memoriesAdded = 0,
    this.characterNames = const [],
    this.characterIds = const [],
    this.switchedToName,
    this.switchedToId,
    this.warnings = const [],
    this.chatArchived = 0,
    this.chatArchiveSaved = false,
  });
}

class ImportParser {
  static final _secretKey = RegExp(
      r'(api[-_]?key|secret|password|passwd|token|cookie|credential)',
      caseSensitive: false);
  static final _secretValue =
      RegExp(r'(sk-[A-Za-z0-9_-]{16,}|Bearer\s+[A-Za-z0-9._-]{16,})');

  /// 入口：给文件名和原始字节，返回预览（或明确的不支持原因）。
  static ImportPreview parse(String fileName, List<int> bytes) {
    if (bytes.isEmpty) {
      return const ImportPreview(
          formatLabel: '空文件', unsupported: '这个文件是空的，里面没有可导入的内容。');
    }
    if (bytes.length > CharacterPack.maxFileBytes) {
      final mb = (bytes.length / 1024 / 1024).toStringAsFixed(1);
      return ImportPreview(
          formatLabel: '文件太大',
          unsupported: '这个文件有 $mb MB，超过导入上限 '
              '${CharacterPack.maxFileMb} MB，导不了。'
              '完整备份一般不会这么大，先确认选对了文件；'
              '确实是备份的话，聊天和动态太多时先导出一份新的再试。');
    }
    // 压缩包/图片等二进制：明确不支持，不硬解
    if (_looksBinary(bytes)) {
      return const ImportPreview(
          formatLabel: '看不懂的文件',
          unsupported: '这个文件像是压缩包或图片，导不了。'
              '请选角色包、备份文件，或人设/记忆的文本文件。');
    }
    String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      try {
        text = utf8.decode(bytes, allowMalformed: false);
      } catch (_) {
        return const ImportPreview(
            formatLabel: '看不懂的文件',
            unsupported: '这个文件读不出文字，导不了。'
                '请选角色包、备份文件，或人设/记忆的文本文件。');
      }
    }
    text = text.replaceFirst('\uFEFF', '');
    final trimmed = text.trim();
    if (trimmed.startsWith('<')) {
      return const ImportPreview(
          formatLabel: '网页文件',
          unsupported: '这是导出的网页版，只能打开看，不能导入。'
              '要恢复请选备份文件或角色包。');
    }
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final j = jsonDecode(trimmed);
        return _parseJson(fileName, j);
      } catch (_) {
        return const ImportPreview(
            formatLabel: '损坏的文件',
            unsupported: '这个文件像是备份/角色包，但内容损坏了，读不出来。'
                '换一个完整的再试。');
      }
    }
    return parseText(text, fileName: fileName);
  }

  static bool _looksBinary(List<int> b) {
    if (b.length >= 2 && b[0] == 0x50 && b[1] == 0x4B) return true; // zip
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8) return true; // jpg
    if (b.length >= 4 && b[0] == 0x89 && b[1] == 0x50) return true; // png
    var zeros = 0;
    for (final x in b.take(512)) {
      if (x == 0) zeros++;
    }
    return zeros > 4;
  }

  // ---------------------------------------------------------- JSON 形态
  static ImportPreview _parseJson(String fileName, dynamic j) {
    final warnings = <String>[];
    final secretKeys = _countSecretKeys(j);
    if (secretKeys > 0) {
      warnings.add('文件里有钥匙/密码类内容，不会导入（钥匙要在模型页自己填）');
    }

    if (j is List) {
      // 纯记忆数组：["...", ...] 或 [{text:...}, ...]
      final mems = _memoriesFromList(j, -1, warnings);
      if (mems.isNotEmpty) {
        return ImportPreview(
            formatLabel: '记忆文件',
            memories: mems,
            warnings: [...warnings, '这些记忆会记到当前角色名下']);
      }
      // 角色数组：[{name, personaText}, ...]
      final chars = <ParsedCharacter>[];
      for (final e in j.whereType<Map>()) {
        final c = _characterFromMap(Map<String, dynamic>.from(e), warnings);
        if (c != null) chars.add(c);
      }
      if (chars.isNotEmpty) {
        return ImportPreview(
            formatLabel: '旧角色文件', characters: chars, warnings: warnings);
      }
      return _unknown();
    }
    if (j is! Map) return _unknown();
    final m = Map<String, dynamic>.from(j);

    // 1) XiCore 角色包
    if (m['kind'] == CharacterPack.kind && m['character'] is Map) {
      final pv = (m['version'] as num?)?.toInt() ?? 1;
      if (pv > CharacterPack.version) {
        warnings.add('这个角色包是更新版本导出的（v$pv），'
            '能认的部分照常导入，认不出的部分不会带进来');
      }
      final c = _characterFromMap(
          Map<String, dynamic>.from(m['character'] as Map), warnings,
          fromPack: true);
      if (c == null) {
        return const ImportPreview(
            formatLabel: '角色包', unsupported: '这个角色包里没有人设内容，导不了。');
      }
      final mems = m['memories'] is List
          ? _memoriesFromList(m['memories'] as List, 0, warnings)
          : <ParsedMemory>[];
      return ImportPreview(
          formatLabel: '角色包',
          characters: [c],
          memories: mems,
          warnings: warnings);
    }

    // 2) 完整备份（新版带本机部分 / 旧版只有引擎部分）
    final data = m['data'];
    if (data is Map && ((m['version'] as num?)?.toInt() ?? 1) > 2) {
      warnings.add('这个备份是更新版本导出的（v${m['version']}），'
          '能认的部分照常恢复，认不出的部分不会带进来');
    }
    if (data is Map &&
        (data['local'] is Map ||
            data['memories'] is List ||
            data['moments'] is List ||
            data['persona'] is Map ||
            data['chat'] is List)) {
      final hasLocal = data['local'] is Map;
      final hasEngine = data['memories'] is List ||
          data['moments'] is List ||
          data['persona'] is Map;
      final chat = XiBackup.chatMessages(m);
      if (!hasLocal && !hasEngine) {
        if (chat.isEmpty) {
          return const ImportPreview(
              formatLabel: '空备份', unsupported: '这个备份里没有可恢复的内容。');
        }
        // 只有聊天：能真存成本机留档，但引擎不支持导回会话，
        // 预览必须明说，不能假装恢复成可继续聊的聊天。
        return ImportPreview(
          formatLabel: '聊天留档',
          legacyChat: chat,
          warnings: [
            ...warnings,
            '里面只有聊天记录 ${chat.length} 条，没有人设和记忆',
            '导入后存成本机留档；引擎不支持把消息导回会话，'
                '不能变回可继续聊的聊天',
          ],
        );
      }
      if (hasLocal) {
        return ImportPreview(
          formatLabel: '完整备份',
          rawBackup: m,
          warnings: [
            ...warnings,
            if (chat.isNotEmpty)
              '聊天记录 ${chat.length} 条恢复时存成本机留档；'
                  '引擎不支持导回会话，不能变回可继续聊的聊天',
            '恢复是合并：不删现在的内容，权限开关不会跟着打开',
          ],
        );
      }
      // 旧版备份没有本机角色档案。以前只把记忆/人设塞回引擎，
      // 全部角色页看不到任何变化；现在先在本机新建/更新一位明确角色，
      // 记忆归到她名下，动态恢复时也打上她的归属。
      final persona = data['persona'] is Map
          ? _characterFromMap(
              Map<String, dynamic>.from(data['persona'] as Map), warnings)
          : null;
      final chars = persona == null ? <ParsedCharacter>[] : [persona];
      final mems = data['memories'] is List
          ? _memoriesFromList(
              data['memories'] as List, chars.isEmpty ? -1 : 0, warnings)
          : <ParsedMemory>[];
      final moments = data['moments'] is List
          ? (data['moments'] as List)
              .whereType<Map>()
              .map((e) => XiBackup.stripSecrets(Map<String, dynamic>.from(e))
                  as Map<String, dynamic>)
              .toList()
          : <Map<String, dynamic>>[];
      return ImportPreview(
        formatLabel: '旧版备份',
        characters: chars,
        memories: mems,
        legacyMoments: moments,
        legacyChat: chat,
        warnings: [
          ...warnings,
          if (chat.isNotEmpty)
            '聊天记录 ${chat.length} 条恢复时存成本机留档；'
                '引擎不支持导回会话，不能变回可继续聊的聊天',
          if (chars.isEmpty) '备份里没有人设，记忆会记到当前角色名下',
        ],
      );
    }

    // 3) 旧多角色档案 {activeId, characters:[...]}
    if (m['characters'] is List) {
      final chars = <ParsedCharacter>[];
      final mems = <ParsedMemory>[];
      final idToIndex = <String, int>{};
      for (final e in (m['characters'] as List).whereType<Map>()) {
        final em = Map<String, dynamic>.from(e);
        final c = _characterFromMap(em, warnings);
        if (c == null) continue;
        idToIndex[(em['id'] ?? '').toString()] = chars.length;
        chars.add(c);
      }
      if (chars.isEmpty) return _unknown();
      // 同文件带本机记忆时按角色归位
      if (m['localMemories'] is List) {
        for (final e in (m['localMemories'] as List).whereType<Map>()) {
          final em = Map<String, dynamic>.from(e);
          final idx = idToIndex[(em['characterId'] ?? '').toString()] ?? -1;
          final t = _clean((em['text'] ?? '').toString());
          if (t.isNotEmpty) {
            mems.add(ParsedMemory(idx, t, _millis(em['createdAt'])));
          }
        }
      }
      return ImportPreview(
          formatLabel: '旧角色文件',
          characters: chars,
          memories: mems,
          warnings: warnings);
    }

    // 4) 旧软件人设文件 {personas:[{id,name,text}], current}
    if (m['personas'] is List) {
      final list = (m['personas'] as List).whereType<Map>().toList();
      final current = (m['current'] ?? '').toString();
      list.sort((a, b) => ((b['id'] ?? '').toString() == current ? 1 : 0)
          .compareTo((a['id'] ?? '').toString() == current ? 1 : 0));
      final chars = <ParsedCharacter>[];
      for (final e in list) {
        final em = Map<String, dynamic>.from(e);
        final text = _clean((em['text'] ?? '').toString());
        if (text.isEmpty) continue;
        chars.add(ParsedCharacter(
          name: _nameOr((em['name'] ?? '').toString(), '导入的角色'),
          personaText: _capPersona(text, warnings),
        ));
      }
      if (chars.isEmpty) {
        return const ImportPreview(
            formatLabel: '旧人设文件', unsupported: '这个旧人设文件里没有人设内容，导不了。');
      }
      return ImportPreview(
          formatLabel: '旧人设文件', characters: chars, warnings: warnings);
    }

    // 5) 旧软件记忆文件 {memories:[...]} / {items:[...]} / {localMemories:[...]}
    for (final key in ['memories', 'items', 'localMemories']) {
      if (m[key] is List) {
        final mems = _memoriesFromList(m[key] as List, -1, warnings);
        if (mems.isNotEmpty) {
          return ImportPreview(
              formatLabel: '旧记忆文件',
              memories: mems,
              warnings: [...warnings, '这些记忆会记到当前角色名下']);
        }
      }
    }

    // 6) 单角色 / 单人设 {name, personaText}、{name, text}、{persona:{...}}
    final personaMap = m['persona'] is Map
        ? Map<String, dynamic>.from(m['persona'] as Map)
        : m;
    final single = _characterFromMap(personaMap, warnings);
    if (single != null) {
      return ImportPreview(
          formatLabel: '旧人设文件', characters: [single], warnings: warnings);
    }

    return _unknown();
  }

  static ImportPreview _unknown() => const ImportPreview(
        formatLabel: '看不懂的文件',
        unsupported: '这个文件看不懂，导不了。能导入的是：角色包、完整备份、'
            '旧版备份、旧角色/人设/记忆文件，还有纯文本的人设或记忆。',
      );

  /// 从一个角色形状的 Map 里取角色；取不到人设返回 null。
  static ParsedCharacter? _characterFromMap(
      Map<String, dynamic> m, List<String> warnings,
      {bool fromPack = false}) {
    var persona = (m['personaText'] ?? '').toString();
    if (persona.trim().isEmpty) {
      for (final k in [
        'text',
        'prompt',
        'systemPrompt',
        'persona',
        'instructions'
      ]) {
        final v = m[k];
        if (v is String && v.trim().isNotEmpty) {
          persona = v;
          break;
        }
      }
    }
    if (persona.trim().isEmpty) return null;
    // {name,text} 也可能是别的单条内容：要求至少像人设（有名字或够长）
    final name = (m['name'] ?? '').toString().trim();
    if (!fromPack &&
        name.isEmpty &&
        m['personaText'] == null &&
        persona.trim().length < 20) {
      return null;
    }
    List<int>? avatarBytes;
    var avatarExt = 'png';
    final avatar = m['avatar'];
    if (avatar is Map && (avatar['base64'] ?? '').toString().isNotEmpty) {
      try {
        final bytes = base64Decode((avatar['base64']).toString());
        if (bytes.length <= CharacterPack.maxAvatarBytes &&
            !_looksBinaryAvatar(bytes)) {
          avatarBytes = bytes;
          avatarExt = CharacterPack._extOf(
              (avatar['fileName'] ?? 'avatar.png').toString());
        } else {
          warnings.add('头像图太大了或读不出来，不带头像导入');
        }
      } catch (_) {
        warnings.add('头像图读不出来，不带头像导入');
      }
    } else if ((m['avatarNote'] ?? '').toString().isNotEmpty) {
      warnings.add((m['avatarNote']).toString());
    } else if ((m['avatarPath'] ?? '').toString().isNotEmpty && !fromPack) {
      warnings.add('旧文件里的头像只是个位置、没有图片本身，头像带不过来，导入后可重新选');
    }
    var voiceId = (m['voiceId'] ?? '').toString();
    double? voiceSpeed;
    final voice = m['voice'];
    if (voice is Map) {
      voiceId = (voice['voiceId'] ?? voiceId).toString();
      voiceSpeed = (voice['speed'] as num?)?.toDouble().clamp(0.5, 2.0);
    }
    if (voiceId.isNotEmpty &&
        !const ['system', 'breeze', 'deepseek', 'openai'].contains(voiceId)) {
      warnings.add('带了一个自定义声音，能不能出声要看语音设置');
    }
    return ParsedCharacter(
      name: _nameOr(_clean(name), '导入的角色'),
      templateId: (m['templateId'] ?? 'blank').toString(),
      callUser: _nameOr((m['callUser'] ?? '').toString(), '你'),
      selfCall: _nameOr((m['selfCall'] ?? '').toString(), '我'),
      personaText: _capPersona(_clean(persona), warnings),
      voiceId: voiceId,
      voiceSpeed: voiceSpeed,
      avatarBytes: avatarBytes,
      avatarExt: avatarExt,
    );
  }

  /// 头像必须是真图片（png/jpg/gif/webp 头），不把别的文件写进头像目录。
  static bool _looksBinaryAvatar(List<int> b) {
    if (b.length < 4) return true;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    final jpg = b[0] == 0xFF && b[1] == 0xD8;
    final gif = b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46;
    final webp = b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50;
    return !(png || jpg || gif || webp);
  }

  static List<ParsedMemory> _memoriesFromList(
      List list, int ownerIndex, List<String> warnings) {
    final out = <ParsedMemory>[];
    var skipped = 0;
    for (final e in list) {
      String text;
      var at = 0;
      if (e is String) {
        text = e;
      } else if (e is Map) {
        if (e['deletedAt'] != null) continue; // 旧记忆文件里的已删条目不复活
        text = (e['text'] ?? e['content'] ?? '').toString();
        at = _millis(e['createdAt'] ?? e['at'] ?? e['time']);
      } else {
        continue;
      }
      text = _clean(text);
      if (text.isEmpty) continue;
      if (text.length > 2000) {
        skipped++;
        continue;
      }
      out.add(ParsedMemory(ownerIndex, text, at));
      if (out.length >= 2000) {
        warnings.add('记忆太多了，只导入前 2000 条');
        break;
      }
    }
    if (skipped > 0) warnings.add('有 $skipped 条太长了，没导入');
    return out;
  }

  // ---------------------------------------------------------- 纯文本
  static ImportPreview parseText(String text,
      {String fileName = '', bool? forceAsMemory}) {
    final warnings = <String>[];
    if (_secretValue.hasMatch(text)) {
      warnings.add('文件里有像钥匙的内容，不会导入');
    }
    final asMemory = forceAsMemory ?? _guessAsMemory(fileName, text);
    if (asMemory) {
      final mems = <ParsedMemory>[];
      for (final raw in text.split(RegExp(r'\r?\n'))) {
        var line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        line = line
            .replaceFirst(RegExp(r'^[-*•·]\s*'), '')
            .replaceFirst(RegExp(r'^\d+[.、)]\s*'), '')
            .replaceFirst(RegExp(r'^\[[ xX]\]\s*'), '')
            .trim();
        line = _clean(line);
        if (line.length < 2 || line.length > 2000) continue;
        mems.add(ParsedMemory(-1, line, 0));
        if (mems.length >= 2000) break;
      }
      if (mems.isEmpty) {
        return ImportPreview(
            formatLabel: '文本文件',
            unsupported: '这个文本里没有能当记忆导入的内容。',
            plainText: text,
            plainFileName: fileName,
            plainAsMemory: true);
      }
      return ImportPreview(
        formatLabel: '文本记忆',
        memories: mems,
        warnings: [...warnings, '这些记忆会记到当前角色名下'],
        plainText: text,
        plainFileName: fileName,
        plainAsMemory: true,
      );
    }
    // 当人设：抠名字/称呼，其余整段做人设
    var body = text.trim();
    var name = '';
    var callUser = '你';
    var selfCall = '我';
    // frontmatter
    final fm = RegExp(r'^---\s*\n([\s\S]*?)\n---\s*\n?').firstMatch(body);
    if (fm != null) {
      for (final line in fm.group(1)!.split('\n')) {
        final kv = RegExp(r'^\s*(\w+)\s*[:：]\s*(.+)$').firstMatch(line);
        if (kv == null) continue;
        if (kv.group(1) == 'name') name = kv.group(2)!.trim();
      }
      body = body.substring(fm.end).trim();
    }
    for (final line in body.split('\n').take(12)) {
      final l = line.trim();
      final nameM =
          RegExp(r'^(?:名字|名称|角色名|name)\s*[:：]\s*(.+)$', caseSensitive: false)
              .firstMatch(l);
      if (nameM != null && name.isEmpty) name = nameM.group(1)!.trim();
      final callM = RegExp(r'^(?:称呼你|叫你|对你的称呼)\s*[:：]\s*(.+)$').firstMatch(l);
      if (callM != null) callUser = callM.group(1)!.trim();
      final selfM = RegExp(r'^(?:自称|自称是)\s*[:：]\s*(.+)$').firstMatch(l);
      if (selfM != null) selfCall = selfM.group(1)!.trim();
      final headM = RegExp(r'^#\s+(.+)$').firstMatch(l);
      if (headM != null && name.isEmpty) name = headM.group(1)!.trim();
    }
    if (name.isEmpty) name = _nameFromFileName(fileName);
    body = _clean(body);
    if (body.length < 4) {
      return ImportPreview(
          formatLabel: '文本文件',
          unsupported: '这个文本太短了，看不出人设内容。',
          plainText: text,
          plainFileName: fileName);
    }
    return ImportPreview(
      formatLabel: '文本人设',
      characters: [
        ParsedCharacter(
          name: _nameOr(name, '导入的角色'),
          callUser: callUser,
          selfCall: selfCall,
          personaText: _capPersona(body, warnings),
        )
      ],
      warnings: warnings,
      plainText: text,
      plainFileName: fileName,
    );
  }

  static bool _guessAsMemory(String fileName, String text) {
    final fn = fileName.toLowerCase();
    if (fn.contains('memory') || fn.contains('记忆') || fn.contains('memories')) {
      return true;
    }
    if (fn.contains('persona') ||
        fn.contains('人设') ||
        fn.contains('角色') ||
        fn.contains('soul') ||
        fn.contains('character')) {
      return false;
    }
    if (RegExp(r'你是|名字\s*[:：]|称呼|性格|说话方式').hasMatch(text)) return false;
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (lines.length >= 3) {
      final bullets =
          lines.where((e) => RegExp(r'^[-*•·\d]').hasMatch(e)).length;
      final avgLen = lines.fold<int>(0, (a, e) => a + e.length) / lines.length;
      if (bullets >= lines.length ~/ 2 || avgLen <= 40) return true;
    }
    return false;
  }

  static String _nameFromFileName(String fileName) {
    var stem = fileName.split(RegExp(r'[/\\]')).last;
    stem = stem.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
    const generic = {
      'persona',
      '人设',
      '角色',
      'memory',
      '记忆',
      'soul',
      'character',
      '未命名',
      '新建文本文档',
      'text',
      '文本',
    };
    if (stem.isEmpty || generic.contains(stem.toLowerCase())) return '';
    return stem.length > 20 ? '' : stem;
  }

  // ---------------------------------------------------------- 小工具
  static int _countSecretKeys(dynamic v) {
    var n = 0;
    if (v is Map) {
      for (final e in v.entries) {
        if (_secretKey.hasMatch(e.key.toString())) n++;
        n += _countSecretKeys(e.value);
      }
    } else if (v is List) {
      for (final e in v) {
        n += _countSecretKeys(e);
      }
    }
    return n;
  }

  /// 去掉像钥匙的字符串，其余原样。
  static String _clean(String s) => s.replaceAll(_secretValue, '（已去掉）').trim();

  static String _capPersona(String s, List<String> warnings) {
    if (s.length <= CharacterPack.maxPersonaChars) return s;
    warnings.add('人设太长了，只导入前 ${CharacterPack.maxPersonaChars} 字');
    return s.substring(0, CharacterPack.maxPersonaChars);
  }

  static String _nameOr(String s, String fallback) {
    final t = s.trim();
    if (t.isEmpty) return fallback;
    return t.length > 30 ? t.substring(0, 30) : t;
  }

  static int _millis(dynamic v) {
    if (v is num) return v.toInt();
    if (v is String) {
      return DateTime.tryParse(v)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }
}

/// 把预览真正导入（完整备份不走这里，走合并恢复）。
/// 默认新建角色、不覆盖现有角色；用户选了套用到现有角色时
/// （[applyToExistingId]，如把旧记忆套到汐模板那位身上），
/// 首位导入角色替换那位的人设、记忆记到她名下，不新建。
class ImportApplier {
  static Future<ImportResult> apply(ImportPreview preview,
      {bool switchToFirst = true, String applyToExistingId = ''}) async {
    final warnings = <String>[];
    final newIds = <int, String>{};
    var added = 0;
    var updated = 0;
    String? firstId;
    String? firstName;
    double? firstSpeed;

    for (var i = 0; i < preview.characters.length; i++) {
      final pc = preview.characters[i];
      // 套用到现有角色（如汐模板）：替换她，不新建一位。
      final applyTo = (i == 0 && applyToExistingId.isNotEmpty)
          ? CharacterStore.I.characters
              .where((c) => c.id == applyToExistingId)
              .firstOrNull
          : null;
      // 重复导入同一份旧备份：更新已导入的那位，不再堆一个同名角色。
      final existing = applyTo ??
          CharacterStore.I.characters
              .where(
                  (c) => c.name == pc.name && c.personaText == pc.personaText)
              .firstOrNull;
      final profile = CharacterProfile(
        id: existing?.id ??
            'char_import_${DateTime.now().microsecondsSinceEpoch}_$i',
        templateId: existing?.templateId ?? pc.templateId,
        // 套用时保留现有角色的名字/称呼（如「汐」「哥」），
        // 文件里是默认值就不覆盖；人设和记忆以导入的为准。
        name: applyTo?.name ?? pc.name,
        callUser: (applyTo != null && pc.callUser == '你')
            ? applyTo.callUser
            : pc.callUser,
        selfCall: (applyTo != null && pc.selfCall == '我')
            ? applyTo.selfCall
            : pc.selfCall,
        personaText: pc.personaText,
        voiceId: pc.voiceId.isNotEmpty ? pc.voiceId : (existing?.voiceId ?? ''),
      );
      if (pc.avatarBytes != null) {
        try {
          final dir = Directory('${XiPaths.dir}/avatars');
          await dir.create(recursive: true);
          final file = File('${dir.path}/${profile.id}.${pc.avatarExt}');
          await file.writeAsBytes(pc.avatarBytes!, flush: true);
          if (await file.length() != pc.avatarBytes!.length) {
            throw StateError('avatar write incomplete');
          }
          profile.avatarPath = file.path;
        } catch (_) {
          warnings.add('「${pc.name}」的头像没存上，导入后可重新选');
        }
      }
      // mergeBackup 是现成的落盘入口：新 id 必新增，不动现有角色；
      // 不切换时把当前角色 id 传回去，保持当前不变。
      final keepActive = CharacterStore.I.activeId;
      await CharacterStore.I.mergeBackup(
          [profile], (switchToFirst && i == 0) ? profile.id : keepActive);
      newIds[i] = profile.id;
      if (existing == null) {
        added++;
      } else {
        updated++;
      }
      firstId ??= profile.id;
      firstName ??= pc.name;
      firstSpeed ??= pc.voiceSpeed;
    }

    var memoriesAdded = 0;
    if (preview.memories.isNotEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final items = <LocalMemoryItem>[];
      for (final m in preview.memories) {
        final owner = m.ownerIndex >= 0
            ? (newIds[m.ownerIndex] ?? CharacterStore.I.activeId)
            : CharacterStore.I.activeId;
        items.add(LocalMemoryItem(
          id: '', // 让 mergeBackup 按角色+文字去重，重复导入不翻倍
          characterId: owner,
          text: m.text,
          createdAt: m.createdAt > 0 ? m.createdAt : now,
          updatedAt: m.createdAt > 0 ? m.createdAt : now,
        ));
      }
      memoriesAdded = await LocalMemoryStore.mergeBackup(items);
    }

    String? switchedTo;
    if (switchToFirst && firstId != null) {
      // mergeBackup 已切到首位导入角色；声音语速跟着它走
      if (firstSpeed != null) await AppPrefs.I.setTtsSpeed(firstSpeed);
      switchedTo = firstName;
      await CharacterStore.I.applyToEngine(force: true);
    }
    var chatArchived = 0;
    var chatArchiveSaved = false;
    if (preview.legacyChat.isNotEmpty) {
      final r = await XiBackup.archiveChat({
        'data': {'chat': preview.legacyChat}
      });
      chatArchived = r.count;
      chatArchiveSaved = r.saved;
      if (!r.saved) warnings.add('聊天留档没存上，备份文件先别删');
    }
    return ImportResult(
      chatArchived: chatArchived,
      chatArchiveSaved: chatArchiveSaved,
      charactersAdded: added,
      charactersUpdated: updated,
      memoriesAdded: memoriesAdded,
      characterNames: preview.characters.map((c) => c.name).toList(),
      characterIds: [
        for (var i = 0; i < preview.characters.length; i++)
          if (newIds[i] != null) newIds[i]!
      ],
      switchedToName: switchedTo,
      switchedToId: switchedTo == null ? null : firstId,
      warnings: warnings,
    );
  }
}
