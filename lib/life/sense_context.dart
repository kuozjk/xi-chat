import 'dart:convert';

import 'package:flutter/services.dart';

import '../theme/app_prefs.dart';

/// 日常感知 → 角色：使用时长/通知摘要开关开着时，发送前刷新一份
/// 简短摘要拼进人设，角色才真的「知道」；以前只在生活助手页展示，
/// 角色根本看不到。开关关着/没权限就什么都不喂，也不留旧摘要。
/// 通知摘要走原生已过滤的记录（验证码、银行、支付已跳过）。
class SenseContext {
  static const _ch = MethodChannel('xi/audio');
  static String _cached = '';
  static DateTime? _at;
  static String _key = '';

  /// 测试/关开关时清掉缓存，下一次发送重新按开关取。
  static void invalidate() {
    _cached = '';
    _at = null;
    _key = '';
  }

  static Future<String> promptText({bool force = false}) async {
    final p = AppPrefs.I;
    if (!p.usageStats && !p.notifyDigest) {
      invalidate();
      return '';
    }
    final now = DateTime.now();
    final key = '${p.usageStats}/${p.notifyDigest}';
    if (!force &&
        key == _key &&
        _at != null &&
        now.difference(_at!) < const Duration(minutes: 10)) {
      return _cached;
    }
    final lines = <String>[];
    if (p.usageStats) {
      try {
        final granted =
            await _ch.invokeMethod<bool>('usageGranted') == true;
        if (granted) {
          final r = await _ch.invokeMethod<List>('usageToday');
          final rows = (r ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((e) =>
                  (e['app'] ?? '').toString().trim().isNotEmpty &&
                  ((e['minutes'] as num?) ?? 0) > 0)
              .toList()
            ..sort((a, b) => ((b['minutes'] as num?) ?? 0)
                .compareTo((a['minutes'] as num?) ?? 0));
          if (rows.isNotEmpty) {
            lines.add(
                '今天应用使用时长：${rows.take(5).map((e) => '${e['app']} ${e['minutes']}分钟').join('、')}');
          }
        }
      } catch (_) {}
    }
    if (p.notifyDigest) {
      try {
        final granted =
            await _ch.invokeMethod<bool>('notifAccessGranted') == true;
        if (granted) {
          final raw = await _ch.invokeMethod<String>('notifRecent');
          final list = raw == null ? const [] : jsonDecode(raw) as List;
          final items = list
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .take(5)
              .map((e) =>
                  '${e['app'] ?? ''}：${e['title'] ?? ''}${(e['text'] ?? '').toString().isEmpty ? '' : ' ${e['text']}'}')
              .where((s) => s.trim().length > 1)
              .toList();
          if (items.isNotEmpty) {
            lines.add('最近的通知（已跳过验证码/银行/支付）：${items.join('；')}');
          }
        }
      } catch (_) {}
    }
    _cached = lines.isEmpty
        ? ''
        : '\n\n【日常感知，用户在设置里允许你知道的，仅供自然关心，别逐条复述】\n${lines.join('\n')}';
    _at = now;
    _key = key;
    return _cached;
  }
}
