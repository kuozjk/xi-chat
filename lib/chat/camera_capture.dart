import 'package:flutter/services.dart';

/// 拍照失败的人话错误。取消拍照返回 null，不抛错（同选图口径）。
/// [denied] 为真表示相机被拒/没给权限，界面要给退路（去相册选）。
class XiCameraException implements Exception {
  final String message;
  final bool denied;
  const XiCameraException(this.message, {this.denied = false});
  @override
  String toString() => message;
}

/// 调系统相机拍一张，返回与选图同形状的 {name, mime, size, base64}，
/// 后续压缩/上传/待发流程与相册选图完全共用。
///
/// 原生契约（MainActivity，xi/audio 通道，方法 takePhoto）：
/// - 用 ACTION_IMAGE_CAPTURE 调系统相机（FileProvider 给临时文件），
///   委托系统相机不需要 CAMERA 权限，也不申请；
/// - 拍完读文件回 {name, mime, size, base64}，超 30MB 回
///   error('too_large', '文件超过 30MB，选个小一点的')；
/// - 用户取消回 null；没有相机应用回 error('no_camera', …)；
/// - 相机被系统/权限拦截回 error('camera_denied', …)。
/// 原生还没接上时（MissingPluginException）如实报「这个版本还不能
/// 拍照」，界面给去相册的退路，不假装拍成了。
class XiCamera {
  static const _ch = MethodChannel('xi/audio');

  static Future<Map<String, dynamic>?> takePhoto() async {
    try {
      final r = await _ch.invokeMethod<Map>('takePhoto');
      return r == null ? null : Map<String, dynamic>.from(r);
    } on PlatformException catch (e) {
      final msg = (e.message != null && e.message!.trim().isNotEmpty)
          ? e.message!.trim()
          : null;
      throw switch (e.code) {
        'camera_denied' =>
          XiCameraException(msg ?? '相机没打开，可能是被系统拦了。可以去相册选一张', denied: true),
        'no_camera' =>
          XiCameraException(msg ?? '这台手机没找到相机应用。可以去相册选一张', denied: true),
        'too_large' => const XiCameraException('文件超过 30MB，选个小一点的'),
        'busy' => const XiCameraException('正在拍照，等一下'),
        _ => XiCameraException(msg ?? '没拍成，再试一次，或者去相册选一张'),
      };
    } on MissingPluginException {
      throw const XiCameraException('这个版本还不能拍照，先去相册选一张', denied: true);
    }
  }
}
