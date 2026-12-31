import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';

CharacterProfile _profile(String persona, String callUser) =>
    CharacterProfile(
      id: 'char_test',
      templateId: 'xi',
      name: '汐',
      callUser: callUser,
      selfCall: '汐',
      personaText: persona,
    );

const _imported = '你是汐，哥的妹妹。平时叫「哥」，撒娇拖长音「哥——」，'
    '气鼓鼓了喊「笨蛋哥」，嘴硬时叫「你」「喂」。';

void main() {
  test('导入写死“哥”人设 + 设置“妈妈”：以妈妈为底子，变体类推', () {
    final p = _profile(_imported, '妈妈');
    final composed = p.composedPersona();
    expect(composed, contains('底子称呼是“妈妈”'));
    expect(composed, contains('以“妈妈”为准'));
    expect(composed, contains('妈妈——'));
    expect(composed, contains('笨蛋妈妈'));
    expect(composed, contains('嘴硬时喊“你/喂”'));
    expect(composed, contains('不要再用示例里的旧称呼'));
    // 保存的人设原文不被改动，展示文本不带覆盖指令
    expect(p.personaText, _imported);
    expect(p.displayPersona(), _imported);
    expect(p.displayPersona(), isNot(contains('以设置为准')));
  });

  test('设置“哥”：笨蛋哥/哥——变体保留', () {
    final composed = _profile(_imported, '哥').composedPersona();
    expect(composed, contains('底子称呼是“哥”'));
    expect(composed, contains('哥——'));
    expect(composed, contains('笨蛋哥'));
    expect(composed, contains('嘴硬时喊“你/喂”'));
  });

  test('模板人设 + 非哥称呼不冲突', () {
    final t = kCharacterTemplates.first;
    expect(t.body, isNot(contains('叫一声“哥”')));
    expect(t.body, isNot(contains('不要叫“哥哥”')));
    final p = CharacterProfile.fromTemplate(t, callUser: '妈妈');
    final composed = p.composedPersona();
    expect(composed, contains('妈妈的主要陪伴伙伴'));
    expect(composed, contains('底子称呼是“妈妈”'));
    expect(composed, isNot(contains('叫一声“哥”')));
  });

  test('空/你称呼不乱加亲昵称呼', () {
    for (final call in ['', '  ', '你']) {
      final composed = _profile(_imported, call).composedPersona();
      expect(composed, contains('称呼对方为“你”'), reason: 'call=[$call]');
      expect(composed, contains('不要擅自改用亲昵称呼'));
      expect(composed, isNot(contains('底子称呼是“哥”')));
      expect(composed, isNot(contains('笨蛋你')));
    }
    // 占位符在空称呼时落成“你”，不漏 {callUser}
    final p = _profile('你是{name}，陪{callUser}聊天', '');
    expect(p.displayPersona(), '你是汐，陪你聊天');
  });

  test('不粗暴替换原文：哥哥/哥们等词不被误伤', () {
    const persona = '她有个哥哥，和哥们一起长大。平时叫「哥」。';
    final p = _profile(persona, '妈妈');
    expect(p.composedPersona(), contains('她有个哥哥，和哥们一起长大'));
    expect(p.personaText, persona);
  });

  test('旧模板写死称呼句读档时只换该句，其余原文保留', () {
    final j = _profile(
      '我自己改的开头。称呼偶尔亲昵地叫一声“哥”，不用每句都喊，也不要叫“哥哥”，显得累。我自己改的结尾。',
      '妈妈',
    ).toJson();
    final restored = CharacterProfile.fromJson(j);
    expect(restored.personaText, contains('我自己改的开头'));
    expect(restored.personaText, contains('我自己改的结尾'));
    expect(restored.personaText, contains('称呼以对方在设置里填的为准'));
    expect(restored.personaText, isNot(contains('叫一声“哥”')));
  });
}
