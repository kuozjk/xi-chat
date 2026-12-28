import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../audio/xi_audio.dart';
import '../theme/tokens.dart';

/// 轻量 Markdown 渲染：粗体/斜体/行内代码/代码块（带复制）/标题/列表/引用/链接/表格/分隔线。
class TideMarkdown extends StatelessWidget {
  final String text;
  final Color? color;
  final double fontSize;
  final bool mine;

  const TideMarkdown(this.text,
      {super.key, this.color, this.fontSize = 15.5, this.mine = false});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final baseColor = color ?? (mine ? xi.onMine : xi.text);
    final blocks = _parseBlocks(text);
    if (blocks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final b in blocks) _renderBlock(context, b, baseColor),
      ],
    );
  }

  Widget _renderBlock(BuildContext context, _MdBlock b, Color baseColor) {
    final xi = context.xi;
    final base = TextStyle(color: baseColor, fontSize: fontSize, height: 1.45);
    switch (b.kind) {
      case 'code':
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          decoration: BoxDecoration(
            color: mine ? Colors.black26 : xi.soft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    b.lines.join('\n'),
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      height: 1.45,
                      color: mine ? xi.onMine : xi.text,
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: b.lines.join('\n')));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('代码复制好了')));
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.copy_rounded,
                      size: 15, color: mine ? Colors.white70 : xi.muted),
                ),
              ),
            ],
          ),
        );
      case 'quote':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.only(left: 10),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: mine ? Colors.white38 : xi.accent, width: 3)),
          ),
          child: Text.rich(TextSpan(children: _inline(context, b.lines.join('\n'), base.copyWith(color: mine ? Colors.white70 : xi.muted), baseColor))),
        );
      case 'list':
        final children = <Widget>[];
        for (final line in b.lines) {
          final m = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$').firstMatch(line);
          if (m == null) continue;
          final indent = m.group(1)!.length;
          final marker = RegExp(r'^\d').hasMatch(m.group(2)!) ? m.group(2)! : '•';
          final content = m.group(3)!;
          children.add(Padding(
            padding: EdgeInsets.only(left: 4 + indent * 8.0, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 20,
                  child: Text(marker, style: base.copyWith(fontWeight: FontWeight.w600)),
                ),
                Expanded(
                  child: Text.rich(TextSpan(children: _inline(context, content, base, baseColor))),
                ),
              ],
            ),
          ));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
      case 'table':
        final rows = b.lines
            .where((l) => !RegExp(r'^\|?[\s:|-]+\|?$').hasMatch(l))
            .toList();
        final table = <Widget>[];
        for (var r = 0; r < rows.length; r++) {
          final cells = rows[r]
              .split('|')
              .map((c) => c.trim())
              .toList();
          if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
          if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
          table.add(Container(
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: xi.line.withValues(alpha: 0.6), width: 0.6)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final c in cells)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text.rich(
                        TextSpan(
                            children: _inline(context, c,
                                base.copyWith(fontSize: fontSize - 1.5, fontWeight: r == 0 ? FontWeight.w700 : FontWeight.w400),
                                baseColor)),
                      ),
                    ),
                  ),
              ],
            ),
          ));
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 2),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: table),
          ),
        );
      case 'hr':
        return Container(
          height: 1,
          margin: const EdgeInsets.symmetric(vertical: 6),
          color: mine ? Colors.white24 : xi.line,
        );
    }
    if (b.kind.startsWith('h')) {
      final level = int.tryParse(b.kind.substring(1)) ?? 1;
      final sizes = [fontSize + 4, fontSize + 2.5, fontSize + 1.5, fontSize];
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Text.rich(
          TextSpan(
            children: _inline(context, b.lines.join(' '),
                base.copyWith(fontSize: sizes[(level - 1).clamp(0, 3)], fontWeight: FontWeight.w700),
                baseColor),
          ),
        ),
      );
    }
    // paragraph
    return Padding(
      padding: const EdgeInsets.only(top: 1, bottom: 1),
      child: Text.rich(
        TextSpan(children: _inline(context, b.lines.join('\n'), base, baseColor)),
      ),
    );
  }

  List<InlineSpan> _inline(BuildContext context, String s, TextStyle base, Color baseColor) {
    final xi = context.xi;
    final spans = <InlineSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)|\*([^*\n]+)\*');
    var idx = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > idx) spans.add(TextSpan(text: s.substring(idx, m.start), style: base));
      if (m.group(1) != null) {
        spans.add(TextSpan(
            text: m.group(1), style: base.copyWith(fontWeight: FontWeight.w700)));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(
          text: ' ${m.group(2)} ',
          style: base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 15) - 1,
            backgroundColor: mine ? Colors.white24 : xi.soft,
          ),
        ));
      } else if (m.group(3) != null) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: () => XiAudio.openUrl(m.group(4)!),
            child: Text(
              m.group(3)!,
              style: base.copyWith(
                  color: mine ? Colors.white : xi.primary,
                  decoration: TextDecoration.underline),
            ),
          ),
        ));
      } else if (m.group(5) != null) {
        spans.add(TextSpan(
            text: m.group(5), style: base.copyWith(fontStyle: FontStyle.italic)));
      }
      idx = m.end;
    }
    if (idx < s.length) spans.add(TextSpan(text: s.substring(idx), style: base));
    return spans;
  }

  static final _listRe = RegExp(r'^([-*+]|\d+[.)])\s+');
  static final _hrRe = RegExp(r'^(-{3,}|\*{3,}|_{3,})$');

  List<_MdBlock> _parseBlocks(String src) {
    final lines = src.replaceAll('\r\n', '\n').split('\n');
    final out = <_MdBlock>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();
      if (trimmed.startsWith('```')) {
        var lang = trimmed.length > 3 ? trimmed.substring(3).trim() : '';
        final buf = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          buf.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        out.add(_MdBlock('code', buf, lang: lang));
        continue;
      }
      if (trimmed.isEmpty) {
        i++;
        continue;
      }
      final hm = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(trimmed);
      if (hm != null) {
        out.add(_MdBlock('h${hm.group(1)!.length}', [hm.group(2)!]));
        i++;
        continue;
      }
      if (_hrRe.hasMatch(trimmed)) {
        out.add(_MdBlock('hr', const []));
        i++;
        continue;
      }
      if (trimmed.startsWith('>')) {
        final buf = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          buf.add(lines[i].trim().replaceFirst(RegExp(r'^>\s?'), ''));
          i++;
        }
        out.add(_MdBlock('quote', buf));
        continue;
      }
      if (_listRe.hasMatch(trimmed)) {
        final buf = <String>[];
        while (i < lines.length &&
            lines[i].trim().isNotEmpty &&
            (_listRe.hasMatch(lines[i].trim()) || lines[i].startsWith('  '))) {
          buf.add(lines[i].trim());
          i++;
        }
        out.add(_MdBlock('list', buf));
        continue;
      }
      if (trimmed.startsWith('|') && trimmed.endsWith('|') && trimmed.length > 2) {
        final buf = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('|')) {
          buf.add(lines[i].trim());
          i++;
        }
        out.add(_MdBlock('table', buf));
        continue;
      }
      final buf = <String>[];
      while (i < lines.length) {
        final l = lines[i].trim();
        if (l.isEmpty ||
            l.startsWith('```') ||
            l.startsWith('>') ||
            l.startsWith('#') ||
            l.startsWith('|') ||
            _listRe.hasMatch(l) ||
            _hrRe.hasMatch(l)) break;
        buf.add(l);
        i++;
      }
      if (buf.isEmpty) {
        i++;
        continue;
      }
      out.add(_MdBlock('p', buf));
    }
    return out;
  }
}

class _MdBlock {
  final String kind;
  final List<String> lines;
  final String? lang;
  _MdBlock(this.kind, this.lines, {this.lang});
}
