import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../audio/xi_audio.dart';
import '../chat/chat_extras.dart';
import '../theme/tokens.dart';
import 'glass.dart';

/// 链接打开前先看清真域名和风险（Markdown 链接、动态链接都走这里，
/// 不再点一下直接跳出去）。不自动打开、不联网抓预览。
Future<void> showLinkRiskDialog(BuildContext context, String url) async {
  final (host, warnings) = LinkSafety.assess(url);
  await showGlassDialog<void>(
    context: context,
    builder: (ctx) => XiDialog(
      icon: warnings.isEmpty ? Icons.link_rounded : Icons.warning_amber_rounded,
      danger: warnings.isNotEmpty,
      title: Text(warnings.isEmpty ? '打开这个链接？' : '这个链接有点可疑'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('真域名：$host',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: warnings.isEmpty ? ctx.xi.text : ctx.xi.danger)),
          const SizedBox(height: 6),
          SelectableText(url,
              style: TextStyle(fontSize: 11, color: ctx.xi.muted)),
          for (final w in warnings)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('⚠ $w',
                  style: TextStyle(fontSize: 12, color: ctx.xi.danger)),
            ),
          if (warnings.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('没看出明显问题，但不等于保证安全；要输密码/验证码的页面先停一下。',
                  style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('不打开')),
        TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              Navigator.pop(ctx);
            },
            child: const Text('复制链接')),
        FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final ok = await XiAudio.openUrl(url);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('没打开成，可以复制链接自己粘贴')));
              }
            },
            child: const Text('打开')),
      ],
    ),
  );
}

/// 正文 Markdown 图片：只自动加载 https；http（不加密）先占位、点一下才加载；
/// file/data/本地路径一律不加载，只显示说明文字，防正文塞本地文件或追踪图。
class _MdImage extends StatefulWidget {
  final String alt;
  final String url;
  final bool mine;
  const _MdImage({required this.alt, required this.url, this.mine = false});

  @override
  State<_MdImage> createState() => _MdImageState();
}

class _MdImageState extends State<_MdImage> {
  bool _loadHttp = false;

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final uri = Uri.tryParse(widget.url);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    final label = widget.alt.trim().isEmpty ? '图片' : widget.alt.trim();
    Widget placeholder(String text, {VoidCallback? onTap}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: widget.mine ? Colors.white24 : xi.soft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: xi.line, width: 0.7),
            ),
            child: Row(children: [
              Icon(Icons.image_outlined,
                  size: 18, color: widget.mine ? Colors.white70 : xi.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text,
                    style: TextStyle(
                        fontSize: 12,
                        color: widget.mine ? Colors.white70 : xi.muted)),
              ),
            ]),
          ),
        );
    if (scheme != 'https' && scheme != 'http') {
      return placeholder('$label（这个图片地址不安全，没加载）');
    }
    if (scheme == 'http' && !_loadHttp) {
      return placeholder('$label（http 图片不加密，点一下再加载）',
          onTap: () => setState(() => _loadHttp = true));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: Image.network(
          widget.url,
          width: double.infinity,
          fit: BoxFit.cover,
          cacheWidth: 900,
          semanticLabel: label,
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : SizedBox(
                  height: 120,
                  child: Center(
                      child: CircularProgressIndicator(
                          color: xi.primary, strokeWidth: 2))),
          errorBuilder: (_, __, ___) => placeholder('$label（图片没加载出来）'),
        ),
      ),
    );
  }
}

/// 轻量 Markdown 渲染：粗体/斜体/行内代码/代码块（带复制）/标题/列表/引用/链接/图片/表格/分隔线。
class TideMarkdown extends StatelessWidget {
  final String text;
  final Color? color;
  final double fontSize;
  final bool mine;

  /// 裸链接（没写 Markdown 语法）也变可点。聊天里有域名风险条，
  /// 默认关；动态正文没有风险条，打开后点开同样先走风险提示。
  final bool linkifyBareUrls;

  const TideMarkdown(this.text,
      {super.key,
      this.color,
      this.fontSize = 15.5,
      this.mine = false,
      this.linkifyBareUrls = false});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final baseColor = color ?? (mine ? xi.onMine : xi.text);
    final blocks = _parseBlocksCached(text);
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
      case 'image':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: _MdImage(
              alt: b.lines.isNotEmpty ? b.lines[0] : '',
              url: b.lines.length > 1 ? b.lines[1] : '',
              mine: mine),
        );
      case 'code':
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          decoration: BoxDecoration(
            color: mine ? Colors.black26 : xi.soft,
            borderRadius: BorderRadius.circular(14),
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
                      fontSize: 12,
                      height: 1.45,
                      color: mine ? xi.onMine : xi.text,
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () async {
                  await Clipboard.setData(
                      ClipboardData(text: b.lines.join('\n')));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('代码复制好了')));
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.copy_rounded,
                      size: 16, color: mine ? Colors.white70 : xi.muted),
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
            border: Border(
                left: BorderSide(
                    color: mine ? Colors.white38 : xi.accent, width: 3)),
          ),
          child: Text.rich(TextSpan(
              children: _inline(
                  context,
                  b.lines.join('\n'),
                  base.copyWith(color: mine ? Colors.white70 : xi.muted),
                  baseColor))),
        );
      case 'list':
        final children = <Widget>[];
        for (final line in b.lines) {
          final m = _listItemRe.firstMatch(line);
          if (m == null) continue;
          final indent = m.group(1)!.length;
          final marker = (m.group(2)!.codeUnitAt(0) >= 48 &&
                  m.group(2)!.codeUnitAt(0) <= 57)
              ? m.group(2)!
              : '•';
          final content = m.group(3)!;
          children.add(Padding(
            padding: EdgeInsets.only(left: 4 + indent * 8.0, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 20,
                  child: Text(marker,
                      style: base.copyWith(fontWeight: FontWeight.w600)),
                ),
                Expanded(
                  child: Text.rich(TextSpan(
                      children: _inline(context, content, base, baseColor))),
                ),
              ],
            ),
          ));
        }
        return Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: children);
      case 'table':
        final rows = b.lines.where((l) => !_tableSepRe.hasMatch(l)).toList();
        final table = <Widget>[];
        for (var r = 0; r < rows.length; r++) {
          final cells = rows[r].split('|').map((c) => c.trim()).toList();
          if (cells.isNotEmpty && cells.first.isEmpty) cells.removeAt(0);
          if (cells.isNotEmpty && cells.last.isEmpty) cells.removeLast();
          table.add(Container(
            padding: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              border: Border(
                  bottom: BorderSide(
                      color: xi.line.withValues(alpha: 0.6), width: 0.6)),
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
                            children: _inline(
                                context,
                                c,
                                base.copyWith(
                                    fontSize: fontSize - 1.5,
                                    fontWeight: r == 0
                                        ? FontWeight.w700
                                        : FontWeight.w400),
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
            constraints:
                BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 2),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: table),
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
            children: _inline(
                context,
                b.lines.join(' '),
                base.copyWith(
                    fontSize: sizes[(level - 1).clamp(0, 3)],
                    fontWeight: FontWeight.w700),
                baseColor),
          ),
        ),
      );
    }
    // paragraph
    return Padding(
      padding: const EdgeInsets.only(top: 1, bottom: 1),
      child: Text.rich(
        TextSpan(
            children: _inline(context, b.lines.join('\n'), base, baseColor)),
      ),
    );
  }

  List<InlineSpan> _inline(
      BuildContext context, String s, TextStyle base, Color baseColor) {
    final xi = context.xi;
    // 纯文字快路：没有行内标记就不跑正则（绝大多数气泡走这里），
    // 流式/滚动重建时每条气泡省一次全文正则扫描。
    if (!s.contains('*') &&
        !s.contains('`') &&
        !s.contains('[') &&
        !s.contains('!') &&
        !(linkifyBareUrls && s.contains('://'))) {
      return s.isEmpty ? const [] : [TextSpan(text: s, style: base)];
    }
    final spans = <InlineSpan>[];
    // 组：1/2 图片 alt/url，3 粗体，4 代码，5/6 链接文字/url，7 斜体，8 裸链接
    // 正则只编译一次（静态）：以前每个气泡每次重建都现编译一遍。
    WidgetSpan linkSpan(String label, String url) => WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            // 先风险提示再打开，不直接跳
            onTap: () => showLinkRiskDialog(context, url),
            child: Text(
              label,
              style: base.copyWith(
                  color: mine ? Colors.white : xi.primary,
                  decoration: TextDecoration.underline),
            ),
          ),
        );
    var idx = 0;
    for (final m
        in (linkifyBareUrls ? _inlineLinkRe : _inlineRe).allMatches(s)) {
      if (m.start > idx) {
        spans.add(TextSpan(text: s.substring(idx, m.start), style: base));
      }
      if (m.group(2) != null) {
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child:
                _MdImage(alt: m.group(1) ?? '', url: m.group(2)!, mine: mine),
          ),
        ));
      } else if (m.group(3) != null) {
        spans.add(TextSpan(
            text: m.group(3),
            style: base.copyWith(fontWeight: FontWeight.w700)));
      } else if (m.group(4) != null) {
        spans.add(TextSpan(
          text: ' ${m.group(4)} ',
          style: base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 15) - 1,
            backgroundColor: mine ? Colors.white24 : xi.soft,
          ),
        ));
      } else if (m.group(5) != null) {
        spans.add(linkSpan(m.group(5)!, m.group(6)!));
      } else if (m.group(7) != null) {
        spans.add(TextSpan(
            text: m.group(7),
            style: base.copyWith(fontStyle: FontStyle.italic)));
      } else if (linkifyBareUrls && m.group(8) != null) {
        var url = m.group(8)!;
        // 句尾标点不算链接的一部分
        final trail = _trailPunctRe.firstMatch(url);
        var suffix = '';
        if (trail != null) {
          suffix = trail.group(0)!;
          url = url.substring(0, url.length - suffix.length);
        }
        spans.add(linkSpan(url, url));
        if (suffix.isNotEmpty) spans.add(TextSpan(text: suffix, style: base));
      }
      idx = m.end;
    }
    if (idx < s.length) {
      spans.add(TextSpan(text: s.substring(idx), style: base));
    }
    return spans;
  }

  static final _listRe = RegExp(r'^([-*+]|\d+[.)])\s+');
  static final _hrRe = RegExp(r'^(-{3,}|\*{3,}|_{3,})$');
  static final _inlineRe = RegExp(
      r'!\[([^\]]*)\]\(([^)\s]+)\)|\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)|\*([^*\n]+)\*');
  static final _inlineLinkRe = RegExp(
      r'!\[([^\]]*)\]\(([^)\s]+)\)|\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)|\*([^*\n]+)\*|(https?:\/\/[^\s<>"，。；：、）】」』]+)');
  static final _imgLineRe = RegExp(r'^!\[([^\]]*)\]\(([^)\s]+)\)$');
  static final _headingRe = RegExp(r'^(#{1,4})\s+(.*)$');
  static final _listItemRe = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$');
  static final _tableSepRe = RegExp(r'^\|?[\s:|-]+\|?$');
  static final _quoteMarkRe = RegExp(r'^>\s?');
  static final _trailPunctRe = RegExp(r'[.,;:!?]+$');

  /// 解析结果缓存：聊天流式回复时整页 setState，可见气泡全部重建，
  /// 以前每帧把每条消息重新切块解析。文本不变就直接用上次的块
  /// （块只读、渲染不改它）。LRU 上限 320 条：打开聊天一次拉 100 条
  /// 历史、拆段后块数常超旧上限 160，整表清空会反复全量重解析；
  /// 现在满了只淘汰最久没用的一条，可见气泡的块一直留着。
  static final _blockCache = <String, List<_MdBlock>>{};

  List<_MdBlock> _parseBlocksCached(String src) {
    final hit = _blockCache.remove(src);
    if (hit != null) {
      _blockCache[src] = hit; // 刷新 LRU 顺序
      return hit;
    }
    if (_blockCache.length >= 320) {
      _blockCache.remove(_blockCache.keys.first);
    }
    final parsed = _parseBlocks(src);
    _blockCache[src] = parsed;
    return parsed;
  }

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
      final img = _imgLineRe.firstMatch(trimmed);
      if (img != null) {
        out.add(_MdBlock('image', [img.group(1) ?? '', img.group(2)!]));
        i++;
        continue;
      }
      final hm = _headingRe.firstMatch(trimmed);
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
          buf.add(lines[i].trim().replaceFirst(_quoteMarkRe, ''));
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
      if (trimmed.startsWith('|') &&
          trimmed.endsWith('|') &&
          trimmed.length > 2) {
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
            _imgLineRe.hasMatch(l) ||
            l.startsWith('```') ||
            l.startsWith('>') ||
            l.startsWith('#') ||
            l.startsWith('|') ||
            _listRe.hasMatch(l) ||
            _hrRe.hasMatch(l)) {
          break;
        }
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
