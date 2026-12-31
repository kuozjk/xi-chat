import '../widgets/tr_text.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../character/character.dart';
import '../widgets/glass.dart';

class PersonaPage extends StatefulWidget {
  const PersonaPage({super.key});

  @override
  State<PersonaPage> createState() => _PersonaPageState();
}

class _PersonaPageState extends State<PersonaPage> {
  String _name = '';
  String _callUser = '';
  String _text = ''; // 已替换占位符的展示文本，永不把 {name} 之类漏给用户
  String _mode = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    // 人设以当前角色本地档案为准（隔离），引擎只是被推送的一份副本
    final ch = CharacterStore.I.profile;
    if (!mounted) return;
    setState(() {
      _name = ch.name;
      _callUser = ch.callUser;
      _text = ch.composedPersona();
      _mode = ch.template.name;
    });
  }

  Future<void> _edit() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonaEditPage(name: _name, text: _text),
      ),
    );
    if (result == null) return;
    try {
      final ch = CharacterStore.I.profile;
      if (result != ch.composedPersona()) ch.personaText = result;
      await CharacterStore.I.save();
      _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('改好了，下一条回复就按新的来')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没改成：$e')));
      }
    }
  }

  /// 把人设按段拆开：带「说话：/生活：」这类小标题的段单独成组，
  /// 没有标题的段归到「定位」。自定义人设同样适用，不强求格式。
  List<(String, String)> _sections(String text) {
    final out = <(String, String)>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final i = line.indexOf('：');
      if (i > 0 && i <= 6) {
        out.add((line.substring(0, i), line.substring(i + 1).trim()));
      } else if (out.isEmpty) {
        out.add(('定位', line));
      } else {
        final last = out.removeLast();
        out.add((last.$1, '${last.$2}\n$line'));
      }
    }
    if (out.isEmpty) out.add(('定位', '还没写人设，点下面「改人设」写几句吧。'));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final sections = _sections(_text);
    return GlassRoot(
        child: Scaffold(
      appBar: AppBar(title: const Text('人设')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // 身份卡：一眼看清这是谁的人设
          TideCard(
            radius: 30,
            padding: const EdgeInsets.fromLTRB(18, 18, 16, 18),
            child: Row(children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [xi.primary, xi.accent]),
                ),
                child: Text(initialOf(_name),
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_name.isEmpty ? '（没设置）' : _name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 20,
                              height: 1.15,
                              fontWeight: FontWeight.w700,
                              color: xi.text)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        TideCapsuleTag('模板 · $_mode', filled: true),
                        if (_callUser.isNotEmpty)
                          TideCapsuleTag('称呼你 · $_callUser'),
                      ]),
                    ]),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          // 人设内容：按段分组，每组一张卡 + 胶囊小标题
          for (final s in sections) ...[
            TideCard(
              radius: 30,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TideCapsuleTag(s.$1, filled: true),
                    const SizedBox(height: 10),
                    SelectableText(s.$2,
                        style: TextStyle(
                            fontSize: 14, height: 1.65, color: xi.text)),
                  ]),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 6),
          TidePillButton(label: '改人设', onTap: _edit),
          const SizedBox(height: 12),
          Center(
            child: Text('改完下一条回复起生效，只影响当前角色',
                style: TextStyle(fontSize: 12, color: xi.muted)),
          ),
        ],
      ),
    ));
  }
}


class PersonaEditPage extends StatefulWidget {
  final String name;
  final String text;
  const PersonaEditPage({super.key, required this.name, required this.text});
  @override
  State<PersonaEditPage> createState() => _PersonaEditPageState();
}

class _PersonaEditPageState extends State<PersonaEditPage> {
  static const _defs = [
    ('定位', '她是谁', '比如：温柔陪伴，像熟悉的朋友一样自然相处'),
    ('说话', '怎么说话', '比如：简短自然，先接住情绪，不说空话'),
    ('生活', '日常习惯', '比如：记得吃饭休息，主动关心具体小事'),
    ('干活', '帮忙做事', '比如：先说清步骤，认真自查，不糊弄'),
  ];
  final _ctls = <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    final values = {for (final d in _defs) d.$1: <String>[]};
    var current = '定位';
    for (final raw in widget.text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final i = line.indexOf('：');
      final head = i > 0 && i <= 6 ? line.substring(0, i) : '';
      if (values.containsKey(head)) {
        current = head;
        final rest = line.substring(i + 1).trim();
        if (rest.isNotEmpty) values[current]!.add(rest);
      } else {
        values[current]!.add(line);
      }
    }
    for (final d in _defs) {
      _ctls[d.$1] = TextEditingController(text: values[d.$1]!.join('\n'));
    }
  }

  @override
  void dispose() {
    for (final c in _ctls.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _compose() => _defs
      .map((d) => (d.$1, _ctls[d.$1]!.text.trim()))
      .where((e) => e.$2.isNotEmpty)
      .map((e) => '${e.$1}：${e.$2}')
      .join('\n');

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: Text('改${widget.name}的人设')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            for (final d in _defs) ...[
              TideCard(
                radius: 30,
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.$2, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: xi.text)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _ctls[d.$1],
                    minLines: 3,
                    maxLines: 6,
                    decoration: InputDecoration(hintText: d.$3),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
            ],
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(children: [
            Expanded(child: TidePillButton(label: '算了', primary: false, onTap: () => Navigator.pop(context))),
            const SizedBox(width: 12),
            Expanded(flex: 2, child: TidePillButton(label: '保存人设', onTap: () => Navigator.pop(context, _compose()))),
          ]),
        ),
      ),
    );
  }
}
