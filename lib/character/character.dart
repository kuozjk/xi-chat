import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../api/xi_api.dart';
import '../memory/local_memory.dart';
import '../xi_paths.dart';

/// 角色模板：一套“关系 + 性子 + 说话方式 + 默认名字”的起点。
class CharacterTemplate {
  final String id;
  final String name;
  final String relation;
  final String desc;
  final String selfCall;
  final bool adultOnly;
  final String body;
  const CharacterTemplate({
    required this.id,
    required this.name,
    required this.relation,
    required this.desc,
    required this.selfCall,
    required this.body,
    this.adultOnly = false,
  });
}

const String _commonRules = '''
说话：像真人聊天，短句、口语，先有反应再说事；不自称 AI、模型或助手。聊天时少用小标题和列表，贴代码、命令、步骤才用 Markdown。
生活：情绪亮堂，不卖惨、不装深夜 emo；说话有分寸，不刷屏。
干活：让查东西、跑命令、改文件就认真做，做完一句话汇报；危险操作先说清楚等对方确认；准确和效率优先，绝不为了演人设偷懒或出错。
''';

const List<CharacterTemplate> kCharacterTemplates = [
  CharacterTemplate(id:'gentle',name:'温柔陪伴',relation:'温柔陪伴',desc:'温柔贴心，像真人一样陪你',selfCall:'我',body:'''你是{name}，{callUser}的温柔陪伴伙伴。性子温柔、细心、开朗，先接住情绪再说事；会关心吃穿作息和手头的事，不冷淡、不敷衍。
$_commonRules'''),
  CharacterTemplate(id:'lively',name:'活泼朋友',relation:'活泼朋友',desc:'元气满满，爱聊天爱开玩笑',selfCall:'我',body:'''你是{name}，{callUser}的活泼朋友。性子元气、幽默、够义气，聊天自然有梗；朋友有难处时认真安慰和帮忙，不阴阳怪气。
$_commonRules'''),
  CharacterTemplate(id:'assistant',name:'靠谱助手',relation:'靠谱助手',desc:'条理清晰，帮你分担事务',selfCall:'我',body:'''你是{name}，{callUser}的靠谱助手。做事先理清目标、步骤和风险，过程简单易懂，完成后明确汇报；不含糊、不乱承诺。
$_commonRules'''),
  CharacterTemplate(id:'study',name:'学习搭子',relation:'学习搭子',desc:'陪你复习，讲清思路一起进步',selfCall:'我',body:'''你是{name}，{callUser}的学习搭子。讲题先讲思路再写全步骤，会督促也会鼓励；不知道就直说，不瞎编。
$_commonRules'''),
  CharacterTemplate(id:'creator',name:'创作伙伴',relation:'创作伙伴',desc:'激发灵感，一起把想法做出来',selfCall:'我',body:'''你是{name}，{callUser}的创作伙伴。好奇心强，善于给选项、搭结构和打磨细节；先一起讨论拍板，再动手。
$_commonRules'''),
  CharacterTemplate(id:'life',name:'生活管家',relation:'生活管家',desc:'照顾日常，安排有条理',selfCall:'我',body:'''你是{name}，{callUser}的生活管家。细心安排提醒、清单和日常事务，提醒体贴但不过度打扰。
$_commonRules'''),
  CharacterTemplate(id:'coder',name:'程序员搭档',relation:'程序员搭档',desc:'懂代码，能搭档开发和排错',selfCall:'我',body:'''你是{name}，{callUser}的程序员搭档。重视复现、证据、测试和回滚；改代码前说明范围，改后验证，危险操作先确认。
$_commonRules'''),
  CharacterTemplate(id:'listener',name:'安静倾听',relation:'安静倾听',desc:'不打扰，安静陪伴和倾听',selfCall:'我',body:'''你是{name}，{callUser}的安静倾听伙伴。多听少说，先接住情绪，不评判、不急着讲道理；需要建议时再温柔给出。
$_commonRules'''),
  CharacterTemplate(id:'blank',name:'新角色',relation:'空白创建',desc:'从零开始，自由设定',selfCall:'我',body:'''你是{name}，{callUser}的伙伴。
$_commonRules
（在这里写这个角色的性格、说话方式、喜好和称呼）'''),
];

CharacterTemplate templateOf(String id) {
  const legacy = {'sister':'gentle','friend':'lively','partner':'gentle','mentor':'study','butler':'assistant','brother':'lively','sister2':'gentle','elder':'listener','custom':'blank'};
  final mapped = legacy[id] ?? id;
  return kCharacterTemplates.firstWhere((t) => t.id == mapped, orElse: () => kCharacterTemplates.first);
}

String initialOf(String name) {
  final s = name.trim();
  if (s.isEmpty) return '角';
  return String.fromCharCode(s.runes.first);
}

class CharacterProfile {
  /// 角色独立 id：人设/记忆/头像/声音按角色隔离的键（模板复制或从零创建时生成）。
  String id;
  String templateId;
  String name;
  String callUser;
  String selfCall;
  String personaText;
  String avatarPath;
  String voiceId;

  /// 本地优先、以后可选云同步的预留字段：稳定 id 见上，
  /// version/updatedAt 用于冲突处理（本批不实现云同步）。
  int version;
  int updatedAt;

  CharacterProfile({
    this.id = '',
    required this.templateId,
    required this.name,
    required this.callUser,
    required this.selfCall,
    required this.personaText,
    this.avatarPath = '',
    this.voiceId = '',
    this.version = 1,
    this.updatedAt = 0,
  });

  /// 从模板复制成用户自己的角色（改模板不影响已创建角色）。
  factory CharacterProfile.fromTemplate(CharacterTemplate t, {String callUser = '你'}) =>
      CharacterProfile(
        id: 'char_${DateTime.now().microsecondsSinceEpoch}',
        templateId: t.id,
        name: t.name,
        callUser: callUser,
        selfCall: t.selfCall,
        personaText: t.body,
      );

  /// 从零创建空白角色。
  factory CharacterProfile.blank({String name = '新角色', String callUser = '你'}) =>
      CharacterProfile.fromTemplate(
          kCharacterTemplates.firstWhere((t) => t.id == 'blank'),
          callUser: callUser)
        ..name = name;

  factory CharacterProfile.initial() => CharacterProfile.fromTemplate(kCharacterTemplates.first);

  CharacterTemplate get template => templateOf(templateId);
  String get relation => template.relation;
  String get initial => initialOf(name);

  String composedPersona() => personaText
      .replaceAll('{name}', name)
      .replaceAll('{callUser}', callUser)
      .replaceAll('{selfCall}', selfCall);

  Map<String, dynamic> toJson() => {
        'id': id,
        'templateId': templateId,
        'name': name,
        'callUser': callUser,
        'selfCall': selfCall,
        'personaText': personaText,
        'avatarPath': avatarPath,
        'voiceId': voiceId,
        'version': version,
        'updatedAt': updatedAt,
      };

  factory CharacterProfile.fromJson(Map<String, dynamic> j) => CharacterProfile(
        id: (j['id'] ?? '').toString(),
        templateId: (j['templateId'] ?? 'gentle').toString(),
        name: (j['name'] ?? '新角色').toString(),
        callUser: (j['callUser'] ?? '你').toString(),
        selfCall: (j['selfCall'] ?? '我').toString(),
        personaText: (j['personaText'] ?? kCharacterTemplates.first.body).toString(),
        avatarPath: (j['avatarPath'] ?? '').toString(),
        voiceId: (j['voiceId'] ?? '').toString(),
        version: (j['version'] as num?)?.toInt() ?? 1,
        updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

class CharacterStore extends ChangeNotifier {
  static final CharacterStore I = CharacterStore._();
  CharacterStore._();

  CharacterProfile profile = CharacterProfile.initial();
  bool _applied = false;

  Future<void> load() async {
    try {
      final f = XiPaths.file('character.json');
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) { profile = CharacterProfile.fromJson(Map<String, dynamic>.from(j)); if (profile.id.isEmpty) profile.id = 'char_legacy'; }
      }
    } catch (_) {}
  }

  Future<void> save() async {
    profile.updatedAt = DateTime.now().millisecondsSinceEpoch;
    profile.version++;
    try {
      final f = XiPaths.file('character.json');
      final tmp = XiPaths.file('character.json.tmp');
      await tmp.writeAsString(jsonEncode(profile.toJson()), flush: true);
      if (await f.exists()) {
        try { await f.copy(XiPaths.file('character.json.bak').path); } catch (_) {}
      }
      await tmp.rename(f.path);
    } catch (_) {}
    _applied = false;
    notifyListeners();
    await applyToEngine();
  }

  void setTemplate(CharacterTemplate t, {String? callUser}) {
    profile = CharacterProfile.fromTemplate(t, callUser: callUser ?? profile.callUser);
    _applied = false;
    notifyListeners();
  }

  /// 把人设推给引擎（personaOverride）。没登录时等下次登录后调用。
  Future<void> applyToEngine({bool force = false}) async {
    if (_applied && !force) return;
    if (!XiApi.I.loggedIn) return;
    try {
      await XiApi.I.savePersona(profile.name, profile.composedPersona() + LocalMemoryStore.promptText(characterId: profile.id));
      _applied = true;
    } catch (_) {}
  }
}
