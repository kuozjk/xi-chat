import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// Golden 基准图是二进制，无法经连接器推送进仓库，CI 上不存在。
/// 基准缺失时跳过像素对比（页面渲染与其它断言照常跑），
/// 本地有基准图时照常严格对比。path 形如 'goldens/xxx.png'，
/// 与 matchesGoldenFile 的相对路径一致（相对 test/ 目录）。
Future<void> expectGoldenFile(Finder finder, String path) async {
  // test/goldens/ 之外的路径是存给人看的截图（如 goals 目录），
  // 不是像素基准：平时不拿它对比（图会随 UI 演进过期），
  // 只在 UPDATE_GOLDENS=1 时重新生成。
  if (!path.startsWith('goldens/') &&
      Platform.environment['UPDATE_GOLDENS'] != '1') {
    return;
  }
  if (!File('test/$path').existsSync() &&
      Platform.environment['UPDATE_GOLDENS'] != '1') {
    // ignore: avoid_print
    print('golden 基准图未提交，跳过对比: $path');
    return;
  }
  await expectLater(finder, matchesGoldenFile(path));
}
