import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/pages/voice_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/xi_paths.dart';

// 回归（2027-01-02）：自定义声音（如 Breeze）只能填钥匙、没处调音色。
// 钉住：Breeze 官方地址自动填好藏高级设置、只填钥匙+音色编号、
// 小白说明在、服务来回切不丢已填的、
// 「让角色帮我调」入口在、Breeze 音色 ID 与 OpenAI 音色名分开存不互覆盖。
// 追加（2027-01-02）：所有自定义声音/识别渠道统一简单——预置服务
// （OpenAI/硅基流动/Breeze）地址+模型自动填好藏高级设置，只填
// 钥匙+音色；选「其他服务」才展开地址模型。
void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_custom_voice').path;
  });

  test('savedBreezeVoice 与 savedCustomVoice 分开往返不互覆盖', () {
    final ch = CharacterProfile(
      templateId: 'gentle',
      name: '汐',
      callUser: '哥',
      selfCall: '我',
      personaText: '人设',
      voiceId: 'breeze',
      savedCustomVoice: 'alloy',
      savedBreezeVoice: 'breeze-voice-1',
    );
    final back = CharacterProfile.fromJson(ch.toJson());
    expect(back.savedCustomVoice, 'alloy');
    expect(back.savedBreezeVoice, 'breeze-voice-1');
    expect(ch.clone().savedBreezeVoice, 'breeze-voice-1');
    // 旧数据没有这个字段也不崩
    final old = CharacterProfile.fromJson({'templateId': 'gentle'});
    expect(old.savedBreezeVoice, '');
  });

  test('persistOnly 落盘含 savedBreezeVoice', () async {
    final ch = CharacterProfile(
      id: 'c-breeze',
      templateId: 'gentle',
      name: '汐',
      callUser: '哥',
      selfCall: '我',
      personaText: '人设',
      voiceId: 'breeze',
      savedBreezeVoice: 'breeze-voice-9',
    );
    CharacterStore.I.resetForTest([ch], 'c-breeze');
    expect(await CharacterStore.I.persistOnly(), isTrue);
    final chars =
        jsonDecode(File('${XiPaths.dir}/characters.json').readAsStringSync())
            as Map;
    final entry = (chars['characters'] as List).single as Map;
    expect(entry['savedBreezeVoice'], 'breeze-voice-9');
  });

  test('声音/识别预置表：真实地址模型，服务判定不串', () {
    expect(kVoiceTtsPresets.map((e) => e.name), ['OpenAI', '硅基流动', 'Breeze']);
    final oai = voicePresetNamed('tts', 'OpenAI')!;
    expect(oai.baseUrl, 'https://api.openai.com/v1');
    expect(oai.model, 'tts-1');
    expect(oai.voice, 'alloy');
    final sf = voicePresetNamed('tts', '硅基流动')!;
    expect(sf.baseUrl, 'https://api.siliconflow.cn/v1');
    expect(sf.model, 'FunAudioLLM/CosyVoice2-0.5B');
    expect(sf.voice, 'FunAudioLLM/CosyVoice2-0.5B:alex',
        reason: '硅基音色是模型:名字格式，不能默认成 alloy');
    final brz = voicePresetNamed('tts', 'Breeze')!;
    expect(brz.baseUrl, breezeOfficialBaseUrl);
    expect(brz.model, '', reason: 'Breeze 官方模型名未核实，不写死');
    expect(brz.voice, '', reason: 'Breeze 音色必须用户填自己的编号');
    expect(voicePresetNamed('asr', 'OpenAI')!.model, 'whisper-1');
    expect(
        voicePresetNamed('asr', '硅基流动')!.model, 'FunAudioLLM/SenseVoiceSmall');
    expect(voicePresetNamed('asr', 'Breeze'), isNull);
    expect(voiceServiceNameFor('tts', 'openai', oai.baseUrl), 'OpenAI');
    expect(voiceServiceNameFor('tts', 'openai', sf.baseUrl), '硅基流动');
    expect(voiceServiceNameFor('tts', 'breeze', 'https://x.example/tts'),
        'Breeze');
    expect(voiceServiceNameFor('tts', 'openai', 'https://x.example/v1'),
        voiceOtherService);
    expect(voiceServiceNameFor('asr', 'openai', ''), '');
  });

  test('Breeze 官方地址常量与判定', () {
    expect(breezeOfficialBaseUrl, 'https://api.breeze.blue');
    expect(isBreezeOfficialUrl(breezeOfficialBaseUrl), isTrue);
    expect(isBreezeOfficialUrl('https://api.breeze.blue/v1'), isTrue);
    expect(isBreezeOfficialUrl('https://my-server.example/tts'), isFalse);
    expect(isBreezeOfficialUrl(''), isFalse);
  });

  Future<void> pumpVoice(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true),
          home: const VoicePage()));
      await Future.delayed(const Duration(milliseconds: 800));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('自定义声音弹窗：Breeze 能填音色ID/模型，切服务不丢', (tester) async {
    await pumpVoice(tester);
    expect(find.text('让角色帮我调'), findsOneWidget);
    await tester.tap(find.text('自定义声音'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('添加自定义声音'), findsOneWidget);
    // 默认 OpenAI 预置：地址模型藏高级设置，只剩钥匙+音色（默认已填）
    expect(find.text('音色（已填好默认，可换）'), findsOneWidget);
    expect(find.text('钥匙'), findsOneWidget);
    expect(find.text('服务地址'), findsNothing, reason: '预置地址不露出来');
    expect(find.text('模型'), findsNothing, reason: '预置模型不露出来');
    expect(find.textContaining('高级设置'), findsOneWidget);
    expect(find.textContaining('地址和模型已经自动填好'), findsOneWidget);
    expect(find.text('粘贴'), findsOneWidget);
    expect(find.text('试听一句（真合成）'), findsOneWidget);

    // 硅基流动预置同样只填钥匙+音色，默认音色是它自己的格式不是 alloy
    await tester.tap(find.text('硅基流动'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('服务地址'), findsNothing);
    expect(find.text('模型'), findsNothing);
    expect(find.text('FunAudioLLM/CosyVoice2-0.5B:alex'), findsOneWidget);

    // 选「其他服务」才展开地址+模型自己填
    await tester.tap(find.text('其他服务'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('服务地址'), findsOneWidget);
    expect(find.text('模型'), findsOneWidget);
    expect(find.text('音色 ID（可不填）'), findsOneWidget);
    expect(find.textContaining('高级设置'), findsNothing);

    // 切回预置又藏回去
    await tester.tap(find.text('OpenAI'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('服务地址'), findsNothing);
    expect(find.text('模型'), findsNothing);

    // 切到 Breeze：官方地址自动填好并藏进高级设置，只剩钥匙+音色编号
    await tester.tap(find.text('Breeze'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('官方地址已经自动填好了'), findsOneWidget);
    expect(find.text('音色编号'), findsOneWidget);
    expect(find.text('钥匙'), findsOneWidget);
    expect(find.text('服务地址'), findsNothing, reason: '地址默认不露出来吓小白');
    expect(find.text('模型（可不填）'), findsNothing);
    expect(find.textContaining('高级设置'), findsOneWidget);

    // 没填音色编号点试听：明说还差什么，不发请求假报
    // （角色身上可能存着旧编号，先清空再验）
    await tester.enterText(find.widgetWithText(TextField, '粘贴 voc_ 开头的编号'), '');
    await tester.pump();
    await tester.ensureVisible(find.text('试听一句（真合成）'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('试听一句（真合成）'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('还差音色编号'), findsOneWidget);

    // 展开高级设置：官方地址已预填，可改自备地址
    await tester.ensureVisible(find.textContaining('高级设置'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.textContaining('高级设置'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('服务地址'), findsOneWidget);
    expect(find.text(breezeOfficialBaseUrl), findsOneWidget,
        reason: '官方地址自动填好');
    expect(find.text('模型（可不填）'), findsOneWidget);

    // 在 Breeze 填音色编号，切走再切回不丢
    final voiceField = find.widgetWithText(TextField, '粘贴 voc_ 开头的编号');
    await tester.ensureVisible(voiceField);
    await tester.enterText(voiceField, 'voc_myvoice1');
    await tester.pump();
    await tester.tap(find.text('OpenAI'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Breeze'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('voc_myvoice1'), findsOneWidget, reason: '切换服务不丢已填音色编号');
  });
}
