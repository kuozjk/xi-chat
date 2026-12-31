import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/pages/notification_page.dart';
import 'package:xi_chat/xi_paths.dart';

void main() {
  var permGranted = true;
  var requestCount = 0;

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'), (c) async {
      if (c.method == 'checkNotifyPermission') return permGranted;
      if (c.method == 'requestNotifyPermission') {
        requestCount++;
        return permGranted;
      }
      if (c.method == 'playEffect') return true;
      return null;
    });
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_notif').path;
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      final f = File(
          '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (await f.exists()) {
        final i = FontLoader('MaterialIcons');
        i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
        await i.load();
      }
    }
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      chipTheme: base.chipTheme.copyWith(
          labelStyle: base.chipTheme.labelStyle
              ?.copyWith(fontFamily: 'NotoSansCJK')),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const NotificationPage()));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('notification merged rows, no request on enter', (tester) async {
    permGranted = true;
    requestCount = 0;
    await tester.runAsync(() => AppPrefs.I.setDndOn(false));
    await pump(tester);
    expect(find.text('已允许'), findsOneWidget);
    expect(requestCount, 0, reason: '进页只查不弹权限请求');
    // 三类只出现一次（开关+试听合并），旧重复分区已删
    expect(find.text('新消息'), findsOneWidget);
    expect(find.text('需要你点头'), findsOneWidget);
    expect(find.text('生活提醒'), findsOneWidget);
    expect(find.text('试听'), findsNWidgets(3));
    expect(find.text('自己的音效'), findsNothing);
    expect(find.text('提醒哪几类'), findsNothing);
    expect(find.textContaining('不联网'), findsNothing);
    // 免打扰关着不显示时间
    expect(find.textContaining('从 23:00'), findsNothing);
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('goldens/notification.png'));
  });

  testWidgets('notification denied shows enable button', (tester) async {
    permGranted = false;
    await tester.runAsync(() => AppPrefs.I.setDndOn(false));
    await pump(tester);
    expect(find.text('去开启'), findsOneWidget);
    expect(find.text('已允许'), findsNothing);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/notification-denied.png'));
  });

  testWidgets('dnd hour picker subpage', (tester) async {
    permGranted = true;
    await tester.runAsync(() => AppPrefs.I.setDndOn(true));
    await pump(tester);
    expect(find.text('从 23:00'), findsOneWidget);
    expect(find.text('到 07:00'), findsOneWidget);
    await tester.tap(find.text('从 23:00'));
    await tester.pumpAndSettle();
    expect(find.text('免打扰从几点开始'), findsOneWidget);
    expect(find.text('22:00'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/notification-dnd-picker.png'));
    await tester.tap(find.text('22:00'));
    await tester.pumpAndSettle();
    expect(find.text('从 22:00'), findsOneWidget);
    await tester.runAsync(() => AppPrefs.I.setDndStart(23));
    await tester.runAsync(() => AppPrefs.I.setDndOn(false));
  });
}
