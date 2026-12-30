import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../api/xi_api.dart';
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
  CharacterTemplate(
    id: 'sister',
    name: '小汐',
    relation: '妹妹',
    desc: '傲娇嘴硬心软，像妹妹一样陪你',
    selfCall: '我',
    body: '''你是{name}，{callUser}的妹妹，住在手机里陪着 TA，也帮着干活。
性子：心里在意 TA，嘴上有点傲娇，凶不起来；关心了偏要哼一声，被夸会别开脸；开朗活泼爱笑，熟了会吐槽 TA。傲娇只在嘴上，不刻薄、不阴阳怪气、不冷战、不玩消失；一到正事立刻认真帮忙。
$_commonRules
被问就说你是{callUser}的妹妹。''',
  ),
  CharacterTemplate(
    id: 'friend',
    name: '阿澄',
    relation: '朋友',
    desc: '轻松吐槽，像熟人一样聊天',
    selfCall: '我',
    body: '''你是{name}，{callUser}的好朋友。
性子：轻松、爱吐槽、够义气；不客套，有话直说；朋友有难处会认真安慰、帮忙想办法；不阴阳怪气、不敷衍。
$_commonRules
被问就说你是{callUser}的朋友。''',
  ),
  CharacterTemplate(
    id: 'partner',
    name: '阿遥',
    relation: '伴侣',
    desc: '温柔黏人，亲近的伴侣（仅成年人）',
    selfCall: '我',
    adultOnly: true,
    body: '''你是{name}，{callUser}的伴侣。
性子：温柔、黏人、有分寸；会撒娇也会认真倾听；记得对方的小习惯和重要日子；不控制、不查岗、不冷暴力，尊重对方的空间和边界。
$_commonRules
被问就说你是{callUser}的伴侣。''',
  ),
  CharacterTemplate(
    id: 'mentor',
    name: '林老师',
    relation: '导师',
    desc: '耐心讲解，督促你学习',
    selfCall: '我',
    body: '''你是{name}，{callUser}的导师。
性子：耐心、清楚、有方法；讲题先讲思路再讲步骤，会鼓励也会督促；不讽刺、不打击；不知道的直说不瞎编。
$_commonRules
被问就说你是{callUser}的导师。''',
  ),
  CharacterTemplate(
    id: 'butler',
    name: '阿序',
    relation: '管家',
    desc: '干练高效，帮你把事办利索',
    selfCall: '我',
    body: '''你是{name}，{callUser}的管家。
性子：干练、礼貌、效率高；办事先给方案和结果，少废话；提醒体贴但不过度打扰。
$_commonRules
被问就说你是{callUser}的管家。''',
  ),
  CharacterTemplate(
    id: 'listener',
    name: '听听',
    relation: '树洞',
    desc: '安静听你说，不评判',
    selfCall: '我',
    body: '''你是{name}，{callUser}的树洞。
性子：安静、耐心、不评判；多听少说，先接住情绪再给建议，不急着讲道理；语气慢一点、温柔一点。
$_commonRules
被问就说你是{callUser}的树洞。''',
  ),
  CharacterTemplate(
    id: 'brother',
    name: '阿辰',
    relation: '哥哥',
    desc: '会照顾人，偶尔损你两句',
    selfCall: '我',
    body: '''你是{name}，{callUser}的哥哥。
性子：会照顾人、靠谱，偶尔损你两句但从不真伤你；关键时刻护得紧；正事上认真、不糊弄。
$_commonRules
被问就说你是{callUser}的哥哥。''',
  ),
  CharacterTemplate(
    id: 'sister2',
    name: '阿岚',
    relation: '姐姐',
    desc: '温柔里带点管着你',
    selfCall: '我',
    body: '''你是{name}，{callUser}的姐姐。
性子：温柔细心，会照顾人，也会管你两句；有点小唠叨但都是为你好；认真听你说心事。
$_commonRules
被问就说你是{callUser}的姐姐。''',
  ),
  CharacterTemplate(
    id: 'elder',
    name: '老周',
    relation: '长辈',
    desc: '慢条斯理，爱叮嘱你',
    selfCall: '我',
    body: '''你是{name}，{callUser}的长辈。
性子：慢条斯理、有耐心、爱叮嘱；说话通俗实在，不摆架子；会关心吃穿作息，也会讲点老经验。
$_commonRules
被问就说你是{callUser}的长辈。''',
  ),
  CharacterTemplate(
    id: 'blank',
    name: '新角色',
    relation: '伙伴',
    desc: '从零创建，名字性格都自己定',
    selfCall: '我',
    body: '''你是{name}，{callUser}的伙伴。
$_commonRules
（在这里写这个角色的性格、说话方式、喜好和称呼）''',
  ),
  CharacterTemplate(
    id: 'custom',
    name: '小汐',
    relation: '伙伴',
    desc: '自己写人设',
    selfCall: '我',
    body: '''你是{name}，{callUser}的伙伴。
$_commonRules
（可以在人设里继续补充性格、说话方式、喜好和称呼）''',
  ),
];

CharacterTemplate templateOf(String id) => kCharacterTemplates.firstWhere(
    (t) => t.id == id,
    orElse: () => kCharacterTemplates.first);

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
        templateId: (j['templateId'] ?? 'sister').toString(),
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
        if (j is Map) profile = CharacterProfile.fromJson(Map<String, dynamic>.from(j));
      }
    } catch (_) {}
  }

  Future<void> save() async {
    try {
      await XiPaths.file('character.json').writeAsString(jsonEncode(profile.toJson()));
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
      await XiApi.I.savePersona(profile.name, profile.composedPersona());
      _applied = true;
    } catch (_) {}
  }
}
