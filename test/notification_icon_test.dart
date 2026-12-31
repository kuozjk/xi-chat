import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

// 通知图标统一潮汐X：真机反馈通知栏左边还是蓝色水滴。
// 根因是那块是系统显示的应用图标（旧水滴），不是通知小图标——
// 小图标/大图标当时已经是潮汐X（截图右下角圆圈X）。
// 这里守住：应用图标换新资源名+各密度图、五类通知小图标单色潮汐X、
// 大图标彩色潮汐X、渠道升版并删旧渠道（旧通知自动清掉不用重装）。
void main() {
  String read(String path) => File(path).readAsStringSync();

  test('应用图标是潮汐X新资源名，旧水滴资源不存在', () {
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('android:icon="@mipmap/ic_tide_x_launcher"'));
    expect(
        manifest, contains('android:roundIcon="@mipmap/ic_tide_x_launcher"'));
    expect(manifest, isNot(contains('ic_launcher')));

    final adaptive = read(
        'android/app/src/main/res/mipmap-anydpi-v26/ic_tide_x_launcher.xml');
    expect(adaptive, contains('@drawable/ic_tide_x_foreground'));
    expect(adaptive, contains('@drawable/ic_tide_x_monochrome'));

    for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      final f =
          File('android/app/src/main/res/mipmap-$d/ic_tide_x_launcher.png');
      expect(f.existsSync(), isTrue, reason: d);
      expect(f.readAsBytesSync().sublist(0, 4), [0x89, 0x50, 0x4E, 0x47],
          reason: d);
    }

    // 旧水滴图标的资源名和画法都不许再出现
    final res = Directory('android/app/src/main/res');
    for (final e in res.listSync(recursive: true).whereType<File>()) {
      expect(e.path, isNot(contains('ic_launcher')), reason: e.path);
      if (e.path.endsWith('.xml')) {
        final s = e.readAsStringSync();
        expect(s, isNot(contains('#7FB8E6')), reason: e.path);
        expect(s, isNot(contains('#1F4E79')), reason: e.path);
      }
    }
  });

  test('五类通知小图标单色潮汐X，大图标彩色潮汐X，渠道已升版清旧', () {
    final stat = read('android/app/src/main/res/drawable/ic_stat_tide_x.xml');
    // Android 小图标只认透明度：必须纯白单色，不能带彩色/底色
    final colors = RegExp(r'#[0-9A-Fa-f]{6,8}')
        .allMatches(stat)
        .map((m) => m.group(0)!.toUpperCase())
        .toSet();
    expect(colors, {'#FFFFFF', '#00000000'});

    final sites = <String, List<String>>{
      // 新消息 / 需要点头 / 生活提醒
      'android/app/src/main/kotlin/cn/xiaoxi/chat/MainActivity.kt': [
        'xi-msg-v3',
        'xi-alert-v3',
        'xi-remind-v3',
        'deleteNotificationChannel',
      ],
      // 运行环境常驻通知
      'android/app/src/main/kotlin/cn/xiaoxi/chat/EngineService.kt': [
        'xi-engine-v3',
        'deleteNotificationChannel',
      ],
      // 生活提醒到点通知
      'android/app/src/main/kotlin/cn/xiaoxi/chat/ReminderReceiver.kt': [
        'xi-remind-v3',
        'deleteNotificationChannel',
      ],
      // 手机操控提示
      'android/app/src/main/java/cn/xiaoxi/chat/PhoneBridge.java': [
        'xiaoxi-phone-control-v3',
        'deleteNotificationChannel',
      ],
    };
    for (final entry in sites.entries) {
      final s = read(entry.key);
      expect(s, contains('setSmallIcon(R.drawable.ic_stat_tide_x)'),
          reason: entry.key);
      expect(s, contains('R.drawable.ic_tide_x_foreground'), reason: entry.key);
      expect(s, isNot(contains('ic_launcher')), reason: entry.key);
      for (final needle in entry.value) {
        expect(s, contains(needle), reason: '${entry.key} $needle');
      }
    }
  });
}
