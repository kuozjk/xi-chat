import 'package:flutter/services.dart';

/// 原生选图/选文件，返回 {name, mime, size, base64}。
class XiPicker {
  static const _ch = MethodChannel('xi/audio');

  static Future<Map<String, dynamic>?> pick(String kind) async {
    try {
      final r = await _ch.invokeMethod<Map>('pickFile', {'kind': kind});
      return r == null ? null : Map<String, dynamic>.from(r);
    } catch (_) {
      return null;
    }
  }
}
