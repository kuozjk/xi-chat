import 'package:flutter/services.dart';

/// 原生音频播放（MediaPlayer），走 xi/audio 通道。
class XiAudio {
  static const _ch = MethodChannel('xi/audio');

  static Future<bool> play(String url, {String? cookie}) async {
    try {
      final r = await _ch.invokeMethod<bool>('play', {'url': url, 'cookie': cookie});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }
}
