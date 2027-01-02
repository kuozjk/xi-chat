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

  static Future<Uint8List> _decode(String asset) => _cache.putIfAbsent(
      asset,
      () async =>
          base64Decode((await rootBundle.loadString(asset)).trim()));

  @override
  Widget build(BuildContext context) {
    if (!asset.endsWith('.b64')) {
      return Image.asset(asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
          semanticLabel: semanticLabel);
    }
    return FutureBuilder<Uint8List>(
      future: _decode(asset),
      builder: (context, snap) {
        if (!snap.hasData) return SizedBox(width: size, height: size);
        return Image.memory(snap.data!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * 3).round(),
            semanticLabel: semanticLabel);
      },
    );
  }
}
