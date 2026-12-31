import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/api/engine_status.dart';
import 'package:xi_chat/api/key_status.dart';
import 'package:xi_chat/pages/chat_settings_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/key_banner.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  if (Platform.environment['UPDATE_GOLDENS'] != '1') return;
  await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
          '../../goals/xi-chat/files/screenshots-key-reminder/$name.png'));
}

void main() {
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
    final cand = [
      if (root != null)
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}/artifacts/material_fonts/MaterialIcons-Regular.otf'
    ];
    for (final path in cand) {
      final f = File(path);
      if (!await f.exists()) continue;
      final i = FontLoader('MaterialIcons');
      i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
      await i.load();
      break;
    }
  });

  ThemeData theme() => xiTheme(true).copyWith(
      textTheme: xiTheme(true).textTheme.apply(fontFamily: 'NotoSansCJK'));

  testWidgets('引擎已连上没钥匙：常驻提醒写明差钥匙，填好自动消失',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    await tester.pumpWidget(MaterialApp(
        theme: theme(),
        home: const Scaffold(
            body: SafeArea(
                child: Padding(
                    padding: EdgeInsets.all(16),
                    child: KeyReminderBanner())))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('引擎已连上，但还没填钥匙'), findsOneWidget);
    expect(find.text('去填钥匙'), findsOneWidget);
    await _shot(tester, 'key-reminder-banner');
    KeyStatus.I.debugSet(KeyState.ok);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('还没填钥匙'), findsNothing);
  });

  testWidgets('主动找你：引擎已连没钥匙时写明差钥匙，不说引擎未连',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    EngineStatus.I.debugSet(EngineConnection.connected);
    KeyStatus.I.debugSet(KeyState.missing);
    await tester.pumpWidget(
        MaterialApp(theme: theme(), home: const ChatSettingsPage()));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('还没填钥匙'), findsWidgets);
    expect(find.textContaining('还没连上引擎'), findsNothing);
    await _shot(tester, 'chat-settings-key-missing');
    KeyStatus.I.debugSet(KeyState.unknown);
    EngineStatus.I.debugSet(EngineConnection.checking);
  });
}
