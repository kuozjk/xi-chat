import 'package:flutter/material.dart' as m;
import '../theme/app_prefs.dart';
import '../l10n/zh_tw_data.dart';
import '../l10n/en_data.dart';

export 'package:flutter/material.dart' hide Text;

/// 界面文字翻译：简体直接用；繁體用简繁映射；English 查常用词典（缺失回退中文）。
String tr(String s) {
  final lang = AppPrefs.I.language;
  if (s.isEmpty) return s;
  if (lang == 'zh_TW') {
    final phrase = kZhTwPhrases[s];
    if (phrase != null) return phrase;
    final sb = StringBuffer();
    for (final rune in s.runes) {
      final c = String.fromCharCode(rune);
      sb.write(kZhTwChars[c] ?? c);
    }
    return sb.toString();
  }
  if (lang == 'en') {
    final en = kEn[s];
    if (en != null) return en;
    // 带变量的句子按前缀匹配不现实，回退原文
    return s;
  }
  return s;
}

/// 全局 Text 包装：所有界面文字自动按所选语言显示（同时保留 const 构造）。
class Text extends m.StatelessWidget {
  final String? data;
  final m.InlineSpan? textSpan;
  final m.TextStyle? style;
  final m.TextAlign? textAlign;
  final m.TextDirection? textDirection;
  final bool? softWrap;
  final m.TextOverflow? overflow;
  final int? maxLines;
  final String? semanticsLabel;
  final m.Locale? locale;
  final m.TextScaler? textScaler;
  final m.TextHeightBehavior? textHeightBehavior;
  final m.TextWidthBasis? textWidthBasis;
  final m.StrutStyle? strutStyle;
  final m.Color? selectionColor;

  const Text(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.semanticsLabel,
    this.locale,
    this.textScaler,
    this.textHeightBehavior,
    this.textWidthBasis,
    this.strutStyle,
    this.selectionColor,
  }) : textSpan = null;

  const Text.rich(
    this.textSpan, {
    super.key,
    this.style,
    this.textAlign,
    this.textDirection,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.semanticsLabel,
    this.locale,
    this.textScaler,
    this.textHeightBehavior,
    this.textWidthBasis,
    this.strutStyle,
    this.selectionColor,
  }) : data = null;

  /// 富文本逐段翻译：以前 Text.rich 整段原样显示，选了英文/繁體
  /// 混排的那几处还是简体。只翻纯文本段，样式/手势原样保留。
  static m.InlineSpan _trSpan(m.InlineSpan span) {
    if (span is m.TextSpan) {
      return m.TextSpan(
        text: span.text == null ? null : tr(span.text!),
        children: span.children?.map(_trSpan).toList(),
        style: span.style,
        recognizer: span.recognizer,
        mouseCursor: span.mouseCursor,
        onEnter: span.onEnter,
        onExit: span.onExit,
        semanticsLabel:
            span.semanticsLabel == null ? null : tr(span.semanticsLabel!),
        locale: span.locale,
        spellOut: span.spellOut,
      );
    }
    return span;
  }

  @override
  m.Widget build(m.BuildContext context) {
    if (textSpan != null) {
      return m.Text.rich(
        _trSpan(textSpan!),
        style: style,
        textAlign: textAlign,
        textDirection: textDirection,
        softWrap: softWrap,
        overflow: overflow,
        maxLines: maxLines,
        semanticsLabel: semanticsLabel == null ? null : tr(semanticsLabel!),
        locale: locale,
        textScaler: textScaler,
        textHeightBehavior: textHeightBehavior,
        textWidthBasis: textWidthBasis,
        strutStyle: strutStyle,
        selectionColor: selectionColor,
      );
    }
    return m.Text(
      tr(data ?? ''),
      style: style,
      textAlign: textAlign,
      textDirection: textDirection,
      softWrap: softWrap,
      overflow: overflow,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel == null ? null : tr(semanticsLabel!),
      locale: locale,
      textScaler: textScaler,
      textHeightBehavior: textHeightBehavior,
      textWidthBasis: textWidthBasis,
      strutStyle: strutStyle,
      selectionColor: selectionColor,
    );
  }
}
