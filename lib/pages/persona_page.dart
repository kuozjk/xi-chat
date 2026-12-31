import 'dart:convert';
import '../widgets/tr_text.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../character/character_switch.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../character/character.dart';
import '../widgets/glass.dart';
import '../xi_paths.dart';
import 'characters_page.dart' show CharacterAvatar;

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
  // 名字/称呼/声音与角色编辑、语音页同一份数据：名字称呼存角色档案，
  // 声音三选一存角色 voiceId 并同步全局朗读方式，不新增第二份状态。
  final _nameCtl = TextEditingController();
  final _callCtl = TextEditingController();
  final _customVoiceCtl = TextEditingController();
  String _voiceChoice = 'system';
  bool _savingBasic = false;
  String _basicError = '';

  @override
  void initState() {
    super.initState();
    CharacterStore.I.addListener(_onCharacterChanged);
    _load();
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    _nameCtl.dispose();
    _callCtl.dispose();
    _customVoiceCtl.dispose();
    super.dispose();
  }

  void _onCharacterChanged() {
    // 切了角色就换成新角色的资料，不把上一个的名字声音串过来。
    if (mounted && CharacterStore.I.profile.id != _loadedCharacterId) {
      _load();
    }
  }

  String _choiceOf(String voiceId) {
    if (voiceId == 'deepseek') return 'deepseek';
    if (voiceId == 'openai' || voiceId == 'breeze' || isCustomVoiceId(voiceId)) {
      return 'openai';
    }
    if (voiceId == 'system') return 'system';
    // 还没给这个角色选过声音：显示语音页当前正在用的那一种。
    final mode = AppPrefs.I.ttsMode;
    return mode == 'breeze' ? 'openai' : mode;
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
      _nameCtl.text = ch.name;
      _callCtl.text = ch.callUser;
      _voiceChoice = _choiceOf(ch.voiceId);
      _customVoiceCtl.text = isCustomVoiceId(ch.voiceId) ? ch.voiceId : '';
      _basicError = '';
    });
  }

  /// 保存后读回本机文件验一遍：角色档案和全局声音都对得上才算存好。
  Future<bool> _verifySaved(String characterId, String name, String callUser,
      String voiceId) async {
    try {
      final j = jsonDecode(
          await XiPaths.file('characters.json').readAsString());
      final list = j is Map ? j['characters'] : null;
      if (list is! List) return false;
      Map? entry;
      for (final e in list) {
        if (e is Map && (e['id'] ?? '').toString() == characterId) entry = e;
      }
      if (entry == null ||
          (entry['name'] ?? '').toString() != name ||
          (entry['callUser'] ?? '').toString() != callUser ||
          (entry['voiceId'] ?? '').toString() != voiceId) {
        return false;
      }
      final prefs = jsonDecode(
          await XiPaths.file('xi_prefs.json').readAsString());
      return prefs is Map &&
          (prefs['ttsMode'] ?? '').toString() == ttsModeForVoiceId(voiceId);
    } catch (_) {
      return false;
    }
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// 推引擎的结果说人话：推成了、离线待同步、推失败，三种不混。
  Future<String> _engineNote(String okText) async {
    if (!EngineStatus.I.isConnected || !XiApi.I.loggedIn) {
      return '已存在本机；引擎还没连上，连上后下一条回复会带上新的设置';
    }
    final pushed = await CharacterStore.I.applyToEngine(force: true);
    return pushed
        ? okText
        : '已存在本机，但这次没同步到引擎；下一条发送前会自动再同步，没同步前可能还是旧的';
  }

  Future<void> _saveBasic() async {
    if (_savingBasic) return;
    final name = _nameCtl.text.trim();
    final callUser = _callCtl.text.trim();
    if (name.isEmpty || callUser.isEmpty) {
      setState(() => _basicError =
          name.isEmpty ? '名字不能空着，给它起个名字吧' : '称呼不能空着，比如填「你」');
      return;
    }
    final ch = CharacterStore.I.profile;
    final oldName = ch.name, oldCall = ch.callUser, oldVoice = ch.voiceId;
    final custom = _customVoiceCtl.text.trim();
    // 原来用自己添加的 Breeze 声音、又没填自定义音色名：保持原样不抹掉。
    final voiceId = _voiceChoice == 'openai'
        ? (custom.isNotEmpty
            ? custom
            : (oldVoice == 'breeze' ? 'breeze' : 'openai'))
        : _voiceChoice;
    setState(() {
      _savingBasic = true;
      _basicError = '';
    });
    ch.name = name;
    ch.callUser = callUser;
    ch.voiceId = voiceId;
    final saved = await CharacterStore.I.save();
    await applyCharacterVoice(ch);
    final verified =
        saved && await _verifySaved(ch.id, name, callUser, voiceId);
    if (!mounted) return;
    setState(() => _savingBasic = false);
    if (!verified) {
      // 没落盘就不假报：把界面和档案都退回旧值。
      ch.name = oldName;
      ch.callUser = oldCall;
      ch.voiceId = oldVoice;
      await CharacterStore.I.persistOnly();
      await applyCharacterVoice(ch);
      _load();
      _snack('没存上，刚才的修改没生效，再试一次');
      return;
    }
    _load();
    _snack(await _engineNote('已保存，下一条回复就按新的名字、称呼和声音来'));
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

  /// 与角色编辑同一套声音胶囊：选中渐变+对勾，不用系统 Chip 的动画。
  Widget _voiceCapsule(BuildContext context, (String, String) v) {
    final xi = context.xi;
    final selected = _voiceChoice == v.$1;
    return GestureDetector(
      onTap: () => setState(() => _voiceChoice = v.$1),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient:
              selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: selected ? Colors.transparent : xi.line, width: 0.8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (selected) ...[
            const Icon(Icons.check_rounded, size: 16, color: Colors.white),
            const SizedBox(width: 4),
          ],
          Flexible(
              child: Text(
              switch (v.$1) {
                'system' => '手机自带',
                'deepseek' => 'DeepSeek',
                _ => '自定义声音',
              },
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? xi.onMine : xi.text),
              maxLines: 1,
              overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }

  Widget _basicCard(BuildContext context) {
    final xi = context.xi;
    final ch = CharacterStore.I.profile;
    return TideCard(
      radius: 30,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('名字、称呼和声音',
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w700, color: xi.text)),
        const SizedBox(height: 6),
        Text('和「全部角色」里编辑、语音页选声音是同一处设置，在哪改都一样。',
            style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        const SizedBox(height: 14),
        TextField(
          controller: _nameCtl,
          decoration: const InputDecoration(
              labelText: '角色名字', hintText: '给它起个名字'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _callCtl,
          decoration: const InputDecoration(
              labelText: '它怎么称呼你', hintText: '比如：你'),
        ),
        const SizedBox(height: 16),
        Text('这个角色用什么声音',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: xi.text)),
        const SizedBox(height: 8),
        Row(children: [
          for (var i = 0; i < kVoiceOptions.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: _voiceCapsule(context, kVoiceOptions[i])),
          ],
        ]),
        const SizedBox(height: 8),
        Text(
            _voiceChoice == 'system'
                ? '手机自带只能把回复念出来，不能发语音条。'
                : (_voiceChoice == 'deepseek'
                    ? '能发语音条；没配好时去「我的 → 语音」里看。'
                    : (ch.voiceId == 'breeze' &&
                            _customVoiceCtl.text.trim().isEmpty
                        ? '正在用你自己添加的声音；改地址或钥匙去「我的 → 语音」。'
                        : '用你自己的声音服务；没配好时去「我的 → 语音」里填。')),
            style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        if (_voiceChoice == 'openai') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _customVoiceCtl,
            decoration: const InputDecoration(
                labelText: '自定义音色名（不懂就别填）',
                hintText: '服务商给的音色名；留空就用默认声音'),
          ),
        ],
        if (_basicError.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(_basicError,
              style: TextStyle(fontSize: 12, color: xi.danger)),
        ],
        const SizedBox(height: 16),
        TidePillButton(
            label: _savingBasic ? '保存中…' : '保存名字、称呼和声音',
            onTap: _savingBasic ? null : _saveBasic),
      ]),
    );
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
              CharacterAvatar(
                  character: CharacterStore.I.profile, size: 56),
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
                        TideCapsuleTag(
                            '声音 · ${voiceLabelOf(CharacterStore.I.profile.voiceId)}'),
                      ]),
                    ]),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          _basicCard(context),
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
