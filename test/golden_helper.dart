import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// Golden 基准图是二进制，无法经连接器推送进仓库，CI 上不存在。
/// 基准缺失时跳过像素对比（页面渲染与其它断言照常跑），
/// 本地有基准图时照常严格对比。path 形如 'goldens/xxx.png'，
/// 与 matchesGoldenFile 的相对路径一致（相对 test/ 目录）。
Future<void> expectGoldenFile(Finder finder, String path) async {
  if (!File('test/$path').existsSync() &&
      Platform.environment['UPDATE_GOLDENS'] != '1') {
    // ignore: avoid_print
    print('golden 基准图未提交，跳过对比: $path');
    return;
  }
  await expectLater(finder, matchesGoldenFile(path));
}
