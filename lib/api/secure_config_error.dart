import 'package:flutter/services.dart';

/// 本机加密配置（模型钥匙 / 云同步账号 / 引擎 PIN）读坏了。
///
/// 原生层读坏时会抛 PlatformException('secure_config', …) 并保留
/// 坏文件和备份；Dart 调用方以前 catch 全吞、回空配置，用户只会
/// 看到「钥匙没了 / 云同步没填」却不知道为什么，还可能重新填的
/// 时候把状态搅乱。现在统一抛这个异常，界面必须显给用户：
/// 说明读坏了、原文件已保留、重新填写保存即可恢复使用。
class SecureConfigException implements Exception {
  final String message;
  const SecureConfigException(this.message);
  @override
  String toString() => message;
}

/// 把原生/解析错误翻成人话。[what] 是哪一份配置，如「模型钥匙」。
SecureConfigException secureConfigError(Object e, String what) {
  final detail = e is PlatformException
      ? (e.message ?? '').trim()
      : e is FormatException
          ? '内容格式看不懂'
          : '';
  return SecureConfigException(
      '$what的加密配置读坏了${detail.isEmpty ? '' : '（$detail）'}。'
      '原文件已保留、没有被清掉；重新填一遍保存就能继续用。');
}

/// 是不是「加密配置读坏」这类必须显给用户的错。
/// MissingPluginException（非安卓/测试环境没原生层）不算，
/// 那种情况回空配置是诚实的。
bool isSecureConfigError(Object e) =>
    e is SecureConfigException ||
    (e is PlatformException && e.code == 'secure_config') ||
    e is FormatException;
