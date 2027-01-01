import 'package:flutter/services.dart';

/// 选文件失败（文件过大、读不到等）的人话错误。
/// 调用方必须 catch 后弹给用户；取消选择仍返回 null，不抛错。
/// 以前 pick 把 PlatformException 全吞成 null，用户选了个大文件
/// 界面毫无反应，和取消一模一样。
class XiPickerException implements Exception {
  final String message;
  const XiPickerException(this.message);
  @override
  String toString() => message;
}

/// 原生选图/选文件，返回 {name, mime, size, base64}。
/// 取消返回 null；失败抛 [XiPickerException]（含原生给的原因，
/// 如「文件超过 30MB，选个小一点的」）。
class XiPicker {
  static const _ch = MethodChannel('xi/audio');

  static Future<Map<String, dynamic>?> pick(String kind) async {
    try {
      final r = await _ch.invokeMethod<Map>('pickFile', {'kind': kind});
      return r == null ? null : Map<String, dynamic>.from(r);
    } on PlatformException catch (e) {
      throw XiPickerException(
          (e.message != null && e.message!.trim().isNotEmpty)
              ? e.message!.trim()
              : switch (e.code) {
                  'too_large' => '文件超过 30MB，选个小一点的',
                  _ => '这个文件没选上，再试一次',
                });
    } on MissingPluginException {
      throw const XiPickerException('这个版本还不能选文件');
    }
  }
}
