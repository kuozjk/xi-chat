import 'package:flutter/services.dart';
import '../theme/app_prefs.dart';

/// 原生音频播放/录音（MediaPlayer / AudioRecord），走 xi/audio 通道。
///
/// 播放语义（真状态，不假报）：
/// - [play] / [speakSystem] 的 Future 在**播完**时完成（true），
///   出错/被系统拒绝时 false；主动 [stop] 也会让它完成（true，不算失败）。
/// - [stop] 同时停音频播放和系统 TTS（静音/插话/试听停止都靠它）。
/// - 语速用设置里保存的 [AppPrefs.ttsSpeed]：系统 TTS 直接 setSpeechRate；
///   Breeze/DeepSeek 合成不带语速，播放时变速；自定义服务合成时已带语速，
///   播放不再叠加，避免双倍。
class XiAudio {
  static const _ch = MethodChannel('xi/audio');

  static Future<bool> play(String url, {String? cookie, double? rate}) async {
    final mode = AppPrefs.I.ttsMode;
    final effective = rate ??
        ((mode == 'breeze' || mode == 'deepseek')
            ? AppPrefs.I.ttsSpeed
            : 1.0);
    try {
      final r = await _ch.invokeMethod<bool>(
          'play', {'url': url, 'cookie': cookie, 'rate': effective});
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

  /// 停掉一切朗读（音频 + 系统 TTS），未播完的 Future 随之完成。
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

  /// 跳系统应用设置页（权限被拒后去手动开）。
  static Future<void> openAppSettings() async {
    try {
      await _ch.invokeMethod('openAppSettings');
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

  /// 系统 TTS 朗读：播完才返回 true；引擎初始化失败/语言不支持/
  /// 被系统拒绝返回 false（不再无条件报成功）。语速默认用保存的设置。
  static Future<bool> speakSystem(String text, {double? rate}) async {
    try {
      final r = await _ch.invokeMethod<bool>(
          'ttsSpeak', {'text': text, 'rate': rate ?? AppPrefs.I.ttsSpeed});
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

  /// 设备时区 IANA 名（如 Asia/Shanghai），拿不到返回空串，引擎用自己的设备时区兜底。
  static Future<String> deviceTimeZone() async {
    try {
      return (await _ch.invokeMethod<String>('deviceTimeZone')) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 手机自带语音识别（引擎识别插件不在、没配自定义识别时的兜底，
  /// 不用钥匙）。start 后松手调 stopSpeech 拿文字，拿不到回 null。
  static Future<bool> speechAvailable() async {
    try {
      return await _ch.invokeMethod<bool>('speechAvailable') == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> startSpeech({String lang = 'zh-CN'}) async {
    try {
      return await _ch.invokeMethod<bool>('startSpeech', {'lang': lang}) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> stopSpeech() async {
    try {
      final t = await _ch.invokeMethod<String>('stopSpeech');
      return (t == null || t.trim().isEmpty) ? null : t.trim();
    } catch (_) {
      return null;
    }
  }

  /// 流式识别：边说边拿当前文字（partial results）。
  static Future<String> speechPartial() async {
    try { return (await _ch.invokeMethod<String>('speechPartial')) ?? ''; } catch (_) { return ''; }
  }
  /// 下载系统离线识别包（Android 12+ 系统支持时真触发下载）。
  static Future<bool> downloadSpeechModel() async {
    try { return await _ch.invokeMethod<bool>('downloadSpeechModel') == true; } catch (_) { return false; }
  }
  static Future<bool> overlayAllowed() async {
    try { return await _ch.invokeMethod<bool>('overlayAllowed') == true; } catch (_) { return false; }
  }
  static Future<void> requestOverlay() async {
    try { await _ch.invokeMethod('requestOverlay'); } catch (_) {}
  }

  static Future<void> cancelSpeech() async {
    try {
      await _ch.invokeMethod('cancelSpeech');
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
