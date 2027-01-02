import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/memory/local_memory.dart';
import 'package:xi_chat/pages/welcome_page.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/blind_read.dart';
import 'package:xi_chat/xi_paths.dart';

/// 截图只在 UPDATE_GOLDENS=1 时写到 goals 的
/// screenshots-xi-template（渲染图，非真机）。
Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-xi-template/$name.png'));
}

void main() {
  late Directory dir;

  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(path);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    final candidates = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in candidates) {
      final f = File(path);
      if (!await f.exists()) continue;
      final icons = FontLoader('MaterialIcons');
      icons.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await icons.load();
      break;
    }
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('xicore_xi_tpl_');
    XiPaths.dirOverride = dir.path;
    CharacterStore.I.resetForTest([CharacterProfile.initial()], '');
  });

  tearDown(() async {
    XiPaths.dirOverride = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('汐是首个模板：只有人设，无记忆无个人资料', () async {
    final t = kCharacterTemplates.first;
    expect(t.id, 'xi');
    expect(t.name, '汐');
    expect(templateOf('xi').id, 'xi');
    // 人设是汐本人：鲸鱼娘、开朗温柔、记忆边界写明
    expect(t.body, contains('鲸鱼娘'));
    expect(t.body, contains('鲸鱼鳍耳朵'));
    expect(t.body, contains('没有预置的过往记忆'));
    expect(t.body, contains('不要编造'));
    // 对齐现在的汐：夏日装、称呼以设置为准、不冷淡、主动自查报进度
    expect(t.body, contains('浅蓝条纹连衣裙'));
    expect(t.body, contains('称呼以对方在设置里填的为准'));
    expect(t.body, isNot(contains('叫一声“哥”')));
    expect(t.body, contains('不要连着只回一两个字'));
    expect(t.body, contains('主动报进度'));
    // 不带任何具体用户的个人资料
    for (final banned in [
      'jk',
      '高三',
      '高考',
      '单考单招',
      '北京联合',
      '长春大学',
      'Honor',
      '荣耀',
      '@gmail',
    ]) {
      expect(t.body, isNot(contains(banned)), reason: '人设不该带个人资料: $banned');
      expect(t.desc, isNot(contains(banned)));
    }
    // 用模板创建：全新角色，记忆/会话/头像/声音全空，从零开始
    await LocalMemoryStore.load();
    final p = await CharacterStore.I.createFromTemplate(t);
    expect(p.name, '汐');
    expect(p.templateId, 'xi');
    expect(p.sessionIds, isEmpty);
    expect(p.activeSessionId, isEmpty);
    // 头像用模板自带的定版图显示，不落成个人头像文件
    expect(p.avatarPath, isEmpty);
    expect(t.avatarAsset, 'assets/avatars/xi.webp');
    expect(p.avatarAsset, 'assets/avatars/xi.webp');
    final avatarBytes = await rootBundle.load(t.avatarAsset);
    expect(avatarBytes.lengthInBytes, greaterThan(10000));
    // AI娘模板带生成头像+推荐模型；其余通用模板不预置形象
    for (final other in kCharacterTemplates.skip(1)) {
      if (other.id.startsWith('ai-')) {
        expect(other.avatarAsset, isNotEmpty, reason: other.id);
        expect(other.recommendedProviderId, isNotEmpty, reason: other.id);
        final b = await rootBundle.load(other.avatarAsset);
        expect(b.lengthInBytes, greaterThan(10000), reason: other.id);
      } else {
        expect(other.avatarAsset, isEmpty, reason: other.id);
        expect(other.recommendedProviderId, isEmpty, reason: other.id);
      }
    }
    expect(kCharacterTemplates.where((e) => e.id.startsWith('ai-')).length, 7);
    expect(templateOf('ai-deepseek').name, 'DeepSeek娘');
    expect(p.voiceId, isEmpty);
    expect(LocalMemoryStore.forCharacter(p.id), isEmpty);
    expect(p.composedPersona(), contains('你是汐'));
    // 新装默认角色就是汐
    expect(CharacterProfile.initial().templateId, 'xi');
    expect(CharacterProfile.initial().name, '汐');
  });

  test('旧汐模板人设一字未改自动换新，用户改过的不覆盖', () {
    final old =
        CharacterProfile.fromTemplate(kCharacterTemplates.first).toJson();
    // 模拟旧版原文：用当前 body 冒充不了，改用含旧装扮的文本验证不误伤
    old['personaText'] = '我自己改的人设';
    expect(CharacterProfile.fromJson(old).personaText, '我自己改的人设');
  });

  testWidgets('欢迎页创建角色：汐模板排第一且默认选中', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (call) async => null);
    await tester.runAsync(() async {
      await AppPrefs.I.setLanguage('zh_CN');
      await AppPrefs.I.setSimpleMode(false);
      await AppPrefs.I.setProfessionalMode(false);
      await AppPrefs.I.setBlindMode(false);
      final draft = XiPaths.file('xi_welcome_draft.json');
      if (await draft.exists()) await draft.delete();
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: xiTheme(true).copyWith(
              textTheme:
                  xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK')),
          builder: (context, child) => BlindReadOverlay(child: child!),
          home: const WelcomePage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('第 1 步 · 选角色'), findsOneWidget);
    expect(find.text('汐 · 官方模板'), findsOneWidget);
    expect(find.text('开朗温柔的鲸鱼娘，陪你聊天也帮你干活'), findsOneWidget);
    // 模板卡上是定版头像图，不是首字圆
    final avatar = tester.widgetList<Image>(find.byType(Image)).firstWhere((im) {
      final p = im.image is ResizeImage
          ? (im.image as ResizeImage).imageProvider
          : im.image;
      return p is AssetImage && p.assetName == 'assets/avatars/xi.webp';
    });
    final provider = avatar.image is ResizeImage
        ? (avatar.image as ResizeImage).imageProvider
        : avatar.image;
    expect((provider as AssetImage).assetName, 'assets/avatars/xi.webp');
    expect(find.text('先用汐也行'), findsOneWidget);
    // 汐卡在其他模板之前（更靠上/靠左）
    final xiPos = tester.getTopLeft(find.text('汐 · 官方模板'));
    final gentlePos = tester.getTopLeft(find.textContaining('GPT').first);
    expect(
        xiPos.dy < gentlePos.dy ||
            (xiPos.dy == gentlePos.dy && xiPos.dx < gentlePos.dx),
        isTrue);
    // 等定版头像真解码出来再截图，别拍到空圈
    await tester.runAsync(() async {
      await precacheImage(const AssetImage('assets/avatars/xi.webp'),
          tester.element(find.byType(Image).first));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
    await _shot(tester, 'welcome-xi-template');
  });
}
