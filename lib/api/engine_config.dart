/// 本机引擎配置的唯一来源。所有构建类型默认都连自带引擎，
/// 避免 debug 测试包误连旧版 3082、与引擎页显示不一致。
class EngineConfig {
  static const int localPort = 3083;
  static const int legacyPort = 3082;
  static const String localBase = 'http://127.0.0.1:$localPort';
  static const String legacyBase = 'http://127.0.0.1:$legacyPort';

  static bool isLocalBase(String base) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null) return false;
    return (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.port == localPort;
  }

  /// 本机自带引擎自动登录，不向用户要暗号；远程/旧引擎才需要。
  static bool requiresPin(String base) => !isLocalBase(base);
}
