import '../widgets/tr_text.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../character/character_switch.dart';
import '../theme/tokens.dart';
import '../character/character.dart';
import '../widgets/glass.dart';
import 'characters_page.dart' show CharacterAvatar, CharacterEditForm;
import 'voice_page.dart';
import 'role_model_ui.dart';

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
  String _loadedCharacterId = '';
  // 人设只在这里改；名字/称呼/头像在「全部角色 → 编辑资料」，
  // 声音在「聊天设置 → 声音」，这里只展示并给入口，不再重复编辑。

  @override
  void initState() {
    super.initState();
    CharacterStore.I.addListener(_onCharacterChanged);
    _load();
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    super.dispose();
  }

  void _onCharacterChanged() {
    // 切了角色就换成新角色的资料，不把上一个的名字声音串过来。
    if (mounted && CharacterStore.I.profile.id != _loadedCharacterId) {
      _load();
    }
  }

  void _load() {
    // 人设以当前角色本地档案为准（隔离），引擎只是被推送的一份副本
    final ch = CharacterStore.I.profile;
    if (!mounted) return;
    setState(() {
      _loadedCharacterId = ch.id;
      _name = ch.name;
      _callUser = ch.callUser;
      _text = ch.displayPersona();
      _mode = ch.template.name;
    });
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 推引擎的结果说人话：推成了、离线待同步、推失败，三种不混。
  Future<String> _engineNote(String okText) async {
    if (!EngineStatus.I.isConnected || !XiApi.I.loggedIn) {
      return '已存在本机；引擎还没连上，连上后下一条回复会带上新的设置';
    }
    final pushed = await CharacterStore.I.applyToEngine(force: true);
    return pushed ? okText : '已存在本机，但这次没同步到引擎；下一条发送前会自动再同步，没同步前可能还是旧的';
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
      final oldText = ch.personaText;
      if (result != ch.displayPersona()) ch.personaText = result;
      final saved = await CharacterStore.I.save();
      if (!saved) {
        ch.personaText = oldText;
        await CharacterStore.I.persistOnly();
        _load();
        _snack('没存上，人设还是旧的，再试一次');
        return;
      }
      _load();
      _snack(await _engineNote('改好了，下一条回复就按新的来'));
    } catch (_) {
      _snack('没改成，人设还是旧的，再试一次');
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

  /// 身份信息只展示：改名字/称呼/头像去编辑资料，改声音去声音设置，
  /// 每样只有一个地方能改，不再几处互相覆盖。
  Widget _identityCard(BuildContext context) {
    final ch = CharacterStore.I.profile;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Xi3Card(
        tier: Xi3Tier.row,
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, size: 18, color: context.xi.muted),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('名字、称呼和声音',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: context.xi.text)),
              const SizedBox(height: 3),
              Text(
                  '现在叫「${ch.name}」，称呼你「${ch.callUser}」，声音是${voiceLabelOf(ch.voiceId)}。人设只在这一页改；名字、称呼、头像在编辑资料里改，声音在声音设置里改。',
                  style: TextStyle(
                      fontSize: 12.5, height: 1.5, color: context.xi.muted)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: Xi3SecondaryButton(
            label: '编辑资料',
            icon: Icons.badge_outlined,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute(
                // 必须带 GlassRoot：主题 scaffoldBackgroundColor 是
                // 透明的，裸 Scaffold 推出来就是纯黑底。
                builder: (ctx) => GlassRoot(
                  child: Scaffold(
                    appBar: const Xi3Header(
                        title: '编辑资料', subtitle: '名字、称呼和头像在这里改'),
                    body: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                      children: [
                        CharacterEditForm(
                          character: CharacterStore.I.profile,
                          onSaved: () => Navigator.of(ctx).pop(),
                        ),
                      ],
                    ),
                  ),
                ),
              ));
              _load();
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Xi3SecondaryButton(
            label: '声音设置',
            icon: Icons.graphic_eq_rounded,
            onTap: () async {
              await Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const VoicePage()));
              _load();
            },
          ),
        ),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final sections = _sections(_text);
    // 成品图四段标题；自定义段名原样显示，不编造内容。
    const titles = {
      '定位': '她是什么样的人',
      '说话': '说话方式',
      '生活': '生活习惯',
      '干活': '做事方式',
    };
    return GlassRoot(
        child: Scaffold(
      appBar: const Xi3Header(title: '人设', subtitle: '改完下一条回复起生效，只影响当前角色'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
        children: [
          Xi3Card(
            tier: Xi3Tier.hero,
            padding: const EdgeInsets.fromLTRB(18, 16, 16, 16),
            child: Row(children: [
              Stack(clipBehavior: Clip.none, children: [
                CharacterAvatar(character: CharacterStore.I.profile, size: 56),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: XiBrand.mint,
                      border: Border.all(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? XiBrand.deepSea
                              : Colors.white,
                          width: 2.5),
                    ),
                  ),
                ),
              ]),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_name.isEmpty ? '（没设置）的人设' : '$_name 的人设',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 19,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: xi.text)),
                      const SizedBox(height: 5),
                      Text('名字、称呼和声音不在这里改',
                          style: TextStyle(fontSize: 12.5, color: xi.muted)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        Xi3Pill('模板 · $_mode', kind: Xi3PillKind.outline),
                        if (_callUser.isNotEmpty) Xi3Pill('称呼你 · $_callUser'),
                      ]),
                    ]),
              ),
              const SizedBox(width: 8),
              const Xi3Pill('当前角色', kind: Xi3PillKind.outline),
            ]),
          ),
          const Xi3Section('人设四段', trailing: '点铅笔改'),
          for (final sec in sections) ...[
            Xi3Card(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              onTap: _edit,
              semanticLabel: '改${sec.$1}',
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Xi3Pill(sec.$1, kind: Xi3PillKind.outline),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(titles[sec.$1] ?? sec.$1,
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: xi.text)),
                        const SizedBox(height: 4),
                        SelectableText(sec.$2,
                            style: TextStyle(
                                fontSize: 13.5, height: 1.6, color: xi.muted)),
                      ]),
                ),
                const SizedBox(width: 6),
                Icon(Icons.edit_outlined, size: 18, color: xi.muted),
              ]),
            ),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 8),
          _identityCard(context),
          const SizedBox(height: 22),
          Xi3PrimaryButton(
              label: '改人设', icon: Icons.edit_outlined, onTap: _edit),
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
        appBar:
            Xi3Header(title: '改${widget.name}的人设', subtitle: '分四段写，改完保存就生效'),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            for (final d in _defs) ...[
              Xi3Card(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Xi3Pill(d.$1, kind: Xi3PillKind.outline),
                        const SizedBox(width: 10),
                        Text(d.$2,
                            style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: xi.text)),
                      ]),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _ctls[d.$1],
                        minLines: 3,
                        maxLines: 6,
                        decoration: xi3Input(context, hint: d.$3),
                      ),
                    ]),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(children: [
            Expanded(
                child: Xi3SecondaryButton(
                    label: '算了', onTap: () => Navigator.pop(context))),
            const SizedBox(width: 12),
            Expanded(
                flex: 2,
                child: Xi3PrimaryButton(
                    label: '保存人设',
                    onTap: () => Navigator.pop(context, _compose()))),
          ]),
        ),
      ),
    );
  }
}
