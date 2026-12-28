import 'package:flutter/services.dart';

/// 原生音频播放/录音（MediaPlayer / AudioRecord），走 xi/audio 通道。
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

  static Future<bool> playEffect(String name) async {
    try {
      final r = await _ch.invokeMethod<bool>('playEffect', {'name': name});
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

  static Future<bool> startRecord() async {
    try {
      final r = await _ch.invokeMethod<bool>('startRecord');
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setSpeaker(bool on) async {
    try {
      await _ch.invokeMethod('setSpeaker', {'on': on});
    } catch (_) {}
  }

  static Future<bool> openUrl(String url) async {
    try {
      final r = await _ch.invokeMethod<bool>('openUrl', {'url': url});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> saveBytes(String name, String mime, String base64) async {
    try {
      final r = await _ch.invokeMethod<bool>('saveBytes', {'name': name, 'mime': mime, 'base64': base64});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> speakSystem(String text) async {
    try {
      final r = await _ch.invokeMethod<bool>('ttsSpeak', {'text': text});
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopSystem() async {
    try {
      await _ch.invokeMethod('ttsStop');
    } catch (_) {}
  }

  static Future<String?> stopRecord() async {
    try {
      return await _ch.invokeMethod<String>('stopRecord');
    } catch (_) {
      return null;
    }
  }
}
