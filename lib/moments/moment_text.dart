import '../widgets/tr_text.dart';
import '../theme/tokens.dart';
import '../widgets/tide_markdown.dart';

/// 动态正文折叠阈值：超过就先露一段，明示「展开全文」，
/// 不静默截断、也不让一条长动态把整屏占满。
const int kMomentCollapseChars = 180;
const int kMomentCollapseLines = 6;

bool momentNeedsExpand(String text) {
  final t = text.trim();
  return t.length > kMomentCollapseChars ||
      '\n'.allMatches(t).length >= kMomentCollapseLines;
}

/// 折叠预览：尽量在段落/句末处断，断口加省略号明示没显示完。
String momentPreview(String text) {
  final t = text.trim();
  if (!momentNeedsExpand(t)) return t;
  var cut = t.length < kMomentCollapseChars ? t.length : kMomentCollapseChars;
  // 行数超限但字数没超：只露前几行。
  final lines = t.split('\n');
  if (lines.length > kMomentCollapseLines) {
    final head = lines.take(kMomentCollapseLines).join('\n');
    if (head.length < cut) cut = head.length;
  }
  final head = t.substring(0, cut);
  final brk = head.lastIndexOf(RegExp(r'[\n。！？!?；;]'));
  final body = (brk >= cut ~/ 2 ? head.substring(0, brk + 1) : head).trimRight();
  return '$body…';
}

/// 动态正文/评论：长文折叠 + 展开/收起，短文原样显示。
class MomentText extends StatefulWidget {
  final String text;
  final double fontSize;
  const MomentText(this.text, {super.key, this.fontSize = 15});

  @override
  State<MomentText> createState() => _MomentTextState();
}

class _MomentTextState extends State<MomentText> {
  bool _expanded = false;

  @override
  void didUpdateWidget(MomentText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final text = widget.text;
    if (!momentNeedsExpand(text)) {
      return TideMarkdown(text,
          fontSize: widget.fontSize, color: xi.text, linkifyBareUrls: true);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TideMarkdown(_expanded ? text : momentPreview(text),
            fontSize: widget.fontSize, color: xi.text, linkifyBareUrls: true),
        Semantics(
          button: true,
          label: _expanded ? '收起这条动态' : '展开全文，共 ${text.trim().length} 字',
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    _expanded
                        ? '收起'
                        : '展开全文（共 ${text.trim().length} 字）',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: xi.primary)),
                Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: xi.primary),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}
