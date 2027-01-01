import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/app_prefs.dart';
import 'package:xi_chat/theme/theme_controller.dart';
import 'package:xi_chat/xi_paths.dart';

/// AppPrefs / ThemeController 保存语义回归：
/// 先内存后落盘可以，但没落盘必须回滚内存并通知，
/// 界面看到的永远和重启后读到的一致；失败原因可查 lastPersistError。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  File prefsFile() => File('${dir.path}/xi_prefs.json');
  Map prefsJson() => jsonDecode(prefsFile().readAsStringSync()) as Map;

  // 把临时文件路径占成目录，写盘必失败（模拟磁盘满/只读等落盘失败）。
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
    dir = Directory.systemTemp.createTempSync('xicore_prefs');
    XiPaths.dirOverride = dir.path;
  });

  tearDown(() {
    XiPaths.dirOverride = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('首次保存就失败：回滚到默认值，磁盘不留半成品', () async {
    await AppPrefs.I.load();
    blockPrefsWrite();
    final ok = await AppPrefs.I.setLanguage('en');
    expect(ok, isFalse);
    expect(AppPrefs.I.language, 'zh_CN', reason: '没落盘的改动不能留在内存里');
    expect(AppPrefs.I.lastSaveOk, isFalse);
    expect(AppPrefs.I.lastPersistError, isNotNull);
    expect(prefsFile().existsSync(), isFalse);

    unblockPrefsWrite();
    expect(await AppPrefs.I.setLanguage('en'), isTrue);
    expect(AppPrefs.I.language, 'en');
    expect(AppPrefs.I.lastSaveOk, isTrue);
    expect(AppPrefs.I.lastPersistError, isNull, reason: '成功后清掉失败原因');
    expect(prefsJson()['language'], 'en');
  });

  test('保存验落盘 + 重启不丢（load 读磁盘为准）', () async {
    await AppPrefs.I.load();
    expect(await AppPrefs.I.setLanguage('en'), isTrue);
    expect(await AppPrefs.I.setTextScale(1.3), isTrue);
    expect(await AppPrefs.I.setNotifyNew(false), isTrue);
    expect(prefsJson()['language'], 'en');
    expect(prefsJson()['textScale'], 1.3);
    expect(prefsJson()['notifyNew'], isFalse);

    // 模拟重启：磁盘上换一份，load 后内存必须跟磁盘走。
    final j = prefsJson();
    j['language'] = 'zh_TW';
    j['textScale'] = 1.1;
    prefsFile().writeAsStringSync(jsonEncode(j));
    await AppPrefs.I.load();
    expect(AppPrefs.I.language, 'zh_TW');
    expect(AppPrefs.I.textScale, 1.1);
    expect(AppPrefs.I.notifyNew, isFalse);
  });

  test('落盘失败回滚内存并通知，文件保持旧值', () async {
    await AppPrefs.I.load();
    expect(await AppPrefs.I.setLanguage('en'), isTrue);

    var notified = 0;
    void listener() => notified++;
    AppPrefs.I.addListener(listener);
    addTearDown(() => AppPrefs.I.removeListener(listener));

    blockPrefsWrite();
    final ok = await AppPrefs.I.setLanguage('zh_TW');
    expect(ok, isFalse);
    expect(AppPrefs.I.language, 'en', reason: '失败后退回已落盘的值');
    expect(notified, greaterThanOrEqualTo(2),
        reason: '乐观更新通知一次、回滚再通知一次，界面才不会停在假值');
    expect(AppPrefs.I.lastPersistError, isNotNull);
    expect(prefsJson()['language'], 'en');

    unblockPrefsWrite();
    expect(await AppPrefs.I.setLanguage('zh_TW'), isTrue);
    expect(AppPrefs.I.language, 'zh_TW');
    expect(prefsJson()['language'], 'zh_TW');
  });

  test('连着改几个开关全失败：一次性退回落盘基线，不退中间值', () async {
    await AppPrefs.I.load();
    expect(await AppPrefs.I.setLanguage('zh_TW'), isTrue);
    expect(await AppPrefs.I.setNotifyNew(true), isTrue);

    blockPrefsWrite();
    final f1 = AppPrefs.I.setLanguage('en');
    final f2 = AppPrefs.I.setNotifyNew(false);
    expect(await f1, isFalse);
    expect(await f2, isFalse);
    expect(AppPrefs.I.language, 'zh_TW');
    expect(AppPrefs.I.notifyNew, isTrue);
    expect(prefsJson()['language'], 'zh_TW');
    expect(prefsJson()['notifyNew'], isTrue);
    unblockPrefsWrite();
  });

  test('连着改串行落盘成功：磁盘与内存都是最后一份', () async {
    await AppPrefs.I.load();
    final results = await Future.wait([
      AppPrefs.I.setTextScale(1.2),
      AppPrefs.I.setTextScale(1.4),
      AppPrefs.I.setLanguage('en'),
    ]);
    expect(results, [isTrue, isTrue, isTrue]);
    expect(AppPrefs.I.textScale, 1.4);
    expect(prefsJson()['textScale'], 1.4);
    expect(prefsJson()['language'], 'en');
  });

  test('importSettings 落盘失败同样回滚', () async {
    await AppPrefs.I.load();
    expect(await AppPrefs.I.setLanguage('en'), isTrue);
    expect(await AppPrefs.I.setTextScale(1.0), isTrue);

    blockPrefsWrite();
    final ok = await AppPrefs.I
        .importSettings({'language': 'zh_TW', 'textScale': 1.4});
    expect(ok, isFalse);
    expect(AppPrefs.I.language, 'en');
    expect(AppPrefs.I.textScale, 1.0);
    expect(AppPrefs.I.lastPersistError, isNotNull);
    unblockPrefsWrite();
  });

  test('ThemeController：失败回滚+通知，连切串行落盘', () async {
    await ThemeController.I.load();
    expect(await ThemeController.I.set(ThemeMode.light), isTrue);
    expect(
        jsonDecode(File('${dir.path}/xi_theme.json').readAsStringSync()),
        {'mode': 'light', 'v': 3});

    var notified = 0;
    void listener() => notified++;
    ThemeController.I.addListener(listener);
    addTearDown(() => ThemeController.I.removeListener(listener));

    Directory('${dir.path}/xi_theme.json.tmp').createSync();
    expect(await ThemeController.I.set(ThemeMode.dark), isFalse);
    expect(ThemeController.I.mode, ThemeMode.light,
        reason: '没落盘的主题不能留在内存里');
    expect(notified, greaterThanOrEqualTo(2));
    expect(ThemeController.I.lastSaveOk, isFalse);
    expect(ThemeController.I.lastPersistError, isNotNull);
    Directory('${dir.path}/xi_theme.json.tmp').deleteSync();

    final results = await Future.wait([
      ThemeController.I.set(ThemeMode.system),
      ThemeController.I.set(ThemeMode.dark),
    ]);
    expect(results, [isTrue, isTrue]);
    expect(ThemeController.I.mode, ThemeMode.dark);
    expect(ThemeController.I.lastPersistError, isNull);
    expect(
        jsonDecode(File('${dir.path}/xi_theme.json').readAsStringSync()),
        {'mode': 'dark', 'v': 3});

    await ThemeController.I.load();
    expect(ThemeController.I.mode, ThemeMode.dark, reason: '重启读回落盘值');
  });
}
