import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/camera_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('xi/audio');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('拍照成功：返回与选图同形状的 map', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'takePhoto');
      return {
        'name': 'photo.jpg',
        'mime': 'image/jpeg',
        'size': 3,
        'base64': 'abc'
      };
    });
    final r = await XiCamera.takePhoto();
    expect(r?['name'], 'photo.jpg');
    expect(r?['mime'], 'image/jpeg');
  });

  test('取消拍照返回 null，不抛错', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    expect(await XiCamera.takePhoto(), isNull);
  });

  test('相机被拒：denied=true，界面给去相册退路', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'camera_denied');
    });
    await expectLater(
      XiCamera.takePhoto(),
      throwsA(isA<XiCameraException>()
          .having((e) => e.denied, 'denied', isTrue)
          .having((e) => e.message, 'message', contains('相册'))),
    );
  });

  test('没有相机应用：denied=true', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'no_camera');
    });
    await expectLater(
      XiCamera.takePhoto(),
      throwsA(
          isA<XiCameraException>().having((e) => e.denied, 'denied', isTrue)),
    );
  });

  test('原生没接上（MissingPlugin）：如实报不能拍照，不假装成功', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(
      XiCamera.takePhoto(),
      throwsA(isA<XiCameraException>()
          .having((e) => e.message, 'message', contains('还不能拍照'))),
    );
  });
}
