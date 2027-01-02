import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 模板头像：普通图片资源直接显示；`.b64` 资源（AI娘生成图，
/// 以文本形式进仓库）解码后显示，解码结果缓存不重复算。
class TemplateAvatar extends StatelessWidget {
  final String asset;
  final double size;
  final String? semanticLabel;
  const TemplateAvatar(
      {super.key, required this.asset, required this.size, this.semanticLabel});

  static final Map<String, Future<Uint8List>> _cache = {};

  static Future<Uint8List> _decode(String asset) =>
      _cache.putIfAbsent(asset, () async => base64Decode(
          // 仓库里的 .b64 是按行折过的（每行约 76 字），Dart 的
          // base64Decode 不接受换行/空白，不去掉会直接抛错，
          // FutureBuilder 拿到 error 就一直显示空位（真机头像全空白）。
          (await rootBundle.loadString(asset)).replaceAll(RegExp(r'\s+'), '')));

  Widget _fallback() => SizedBox(
        width: size,
        height: size,
        child: Icon(Icons.person_rounded, size: size * 0.6),
      );

  @override
  Widget build(BuildContext context) {
    if (!asset.endsWith('.b64')) {
      return Image.asset(asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
          semanticLabel: semanticLabel,
          frameBuilder: (_, child, frame, __) =>
              frame == null ? _fallback() : child,
          errorBuilder: (_, __, ___) => _fallback());
    }
    return FutureBuilder<Uint8List>(
      future: _decode(asset),
      builder: (context, snap) {
        if (snap.hasError) return _fallback();
        if (!snap.hasData) return _fallback();
        return Image.memory(snap.data!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * 3).round(),
            semanticLabel: semanticLabel,
            frameBuilder: (_, child, frame, __) =>
                frame == null ? _fallback() : child,
            errorBuilder: (_, __, ___) => _fallback());
      },
    );
  }
}
