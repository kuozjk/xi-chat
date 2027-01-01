import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/widgets/prefs_save.dart';
import 'package:xi_chat/xi_paths.dart';

/// 偏好开关保存失败回归：setter 回 false 时必须明说+可重试，
/// 不许开关自己弹回去、用户还以为改好了。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  void blockPrefsWrite() =>
      Directory('${dir.path}/xi_prefs.json.tmp').createSync();
  void unblockPrefsWrite() =>
      Directory('${dir.path}/xi_prefs.json.tmp').deleteSync();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('xi/audio'), (c) async => null);
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('xicore_prefs_save');
    XiPaths.dirOverride = dir.path;
  });

  tearDown(() {
    XiPaths.dirOverride = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  testWidgets('保存失败弹提示带重试，重试成功才算改好', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => savePrefOrTell(
              context,
              () async => ++attempts > 1,
              what: '简单模式',
            ),
            child: const Text('开简单模式'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('开简单模式'));
    await tester.pump();
    expect(find.text('简单模式没存上，还是原来的'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byType(SnackBarAction));
    await tester.pump();
    expect(attempts, 2);
    // 成功后提示消失，不再假报失败。
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('简单模式没存上，还是原来的'), findsNothing);
  });

  testWidgets('prefToggle 保存抛错也明说，不吞', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => prefToggle(
              context,
              (v) async => throw StateError('disk'),
              what: '免打扰时段',
            )(true),
            child: const Text('开免打扰'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('开免打扰'));
    await tester.pump();
    expect(find.text('免打扰时段没存上，还是原来的'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  test('欢迎页偏好一次落盘：失败全退回，成功全存上', () async {
    await AppPrefs.I.load();
    expect(
        await AppPrefs.I.setWelcomePrefs(
            notifyNew: true,
            simple: false,
            professional: false,
            blind: false,
            ttsMode: 'system'),
        isTrue);

    blockPrefsWrite();
    final ok = await AppPrefs.I.setWelcomePrefs(
        notifyNew: false,
        simple: true,
        professional: false,
        blind: true,
        ttsMode: 'deepseek');
    expect(ok, isFalse);
    // 一件都没改成：不许模式存了、通知没存这种半新半旧。
    expect(AppPrefs.I.notifyNew, isTrue);
    expect(AppPrefs.I.simpleMode, isFalse);
    expect(AppPrefs.I.blindMode, isFalse);
    expect(AppPrefs.I.ttsMode, 'system');

    unblockPrefsWrite();
    expect(
        await AppPrefs.I.setWelcomePrefs(
            notifyNew: false,
            simple: true,
            professional: false,
            blind: true,
            ttsMode: 'deepseek'),
        isTrue);
    final j = jsonDecode(File('${dir.path}/xi_prefs.json').readAsStringSync())
        as Map;
    expect(j['notifyNew'], isFalse);
    expect(j['simpleMode'], isTrue);
    expect(j['blindMode'], isTrue);
    expect(j['ttsMode'], 'deepseek');
  });
}
