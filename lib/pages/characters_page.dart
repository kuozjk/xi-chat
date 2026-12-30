import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../picker/xi_picker.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../xi_paths.dart';

/// 角色头像：有图用图，没有用首字渐变圆。
class CharacterAvatar extends StatelessWidget {
  final CharacterProfile character;
  final double size;
  const CharacterAvatar({super.key, required this.character, this.size = 52});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final path = character.avatarPath;
    final hasImage = path.isNotEmpty && File(path).existsSync();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: hasImage ? null : LinearGradient(colors: [xi.primary, xi.accent]),
        image: hasImage
            ? DecorationImage(image: FileImage(File(path)), fit: BoxFit.cover)
            : null,
        border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.5),
      ),
      child: hasImage
          ? null
          : Text(character.initial,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.4,
                  fontWeight: FontWeight.w700)),
    );
  }
}

class CharactersPage extends StatelessWidget {
  const CharactersPage({super.key});

  Future<void> _create(BuildContext context) async {
    final created = await showGlassSheet<CharacterProfile>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _CreateCharacterSheet(),
    );
    if (created != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已创建并切换到「${created.name}」')));
    }
  }

  Future<void> _edit(BuildContext context, CharacterProfile ch) async {
    await showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EditCharacterSheet(character: ch),
    );
  }

  Future<void> _delete(BuildContext context, CharacterProfile ch) async {
    if (CharacterStore.I.characters.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('至少保留一个角色')));
      return;
    }
    final first = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${ch.name}」？'),
        content: const Text('角色档案会被删掉；它的记忆和聊天记录不会被删，之后也找不回这个角色。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('继续')),
        ],
      ),
    );
    if (first != true || !context.mounted) return;
    final second = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('再确认一次'),
        content: Text('真的删除「${ch.name}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('不删了')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确认删除')),
        ],
      ),
    );
    if (second != true) return;
    final wasActive = CharacterStore.I.profile.id == ch.id;
    final ok = await CharacterStore.I.delete(ch.id);
    if (ok && wasActive) {
      await switchCharacter(CharacterStore.I.profile.id);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok ? '已删除「${ch.name}」' : '至少保留一个角色')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('我的角色')),
        body: AnimatedBuilder(
          animation: CharacterStore.I,
          builder: (context, _) {
            final chars = CharacterStore.I.characters;
            final activeId = CharacterStore.I.profile.id;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('选一个角色陪你，或新建一个',
                          style: TextStyle(fontSize: 13, color: xi.muted)),
                    ),
                    TideCapsuleTag('共 ${chars.length} 个'),
                  ],
                ),
                const SizedBox(height: 12),
                for (final ch in chars)
                  TideCard(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    radius: 24,
                    onTap: ch.id == activeId
                        ? null
                        : () async {
                            await switchCharacter(ch.id);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('已切换到「${ch.name}」')));
                            }
                          },
                    child: Row(
                      children: [
                        CharacterAvatar(character: ch),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(ch.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      color: xi.text)),
                              const SizedBox(height: 6),
                              Wrap(spacing: 6, runSpacing: 4, children: [
                                if (ch.id == activeId)
                                  const TideCapsuleTag('当前角色',
                                      filled: true, icon: Icons.check_rounded),
                                TideCapsuleTag(ch.template.name),
                                TideCapsuleTag(voiceLabelOf(ch.voiceId),
                                    icon: Icons.graphic_eq_rounded),
                              ]),
                            ],
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: '角色操作',
                          onSelected: (v) async {
                            if (v == 'switch') await switchCharacter(ch.id);
                            if (v == 'edit' && context.mounted) await _edit(context, ch);
                            if (v == 'duplicate') {
                              final copy = await CharacterStore.I.duplicate(ch.id);
                              if (copy != null && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('已复制为「${copy.name}」')));
                              }
                            }
                            if (v == 'delete' && context.mounted) {
                              await _delete(context, ch);
                            }
                          },
                          itemBuilder: (_) => [
                            if (ch.id != activeId)
                              const PopupMenuItem(value: 'switch', child: Text('切换到这个角色')),
                            const PopupMenuItem(value: 'edit', child: Text('编辑（名字/头像/声音）')),
                            const PopupMenuItem(value: 'duplicate', child: Text('复制一份')),
                            const PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                TidePillButton(
                  label: '＋ 新建角色',
                  onTap: () => _create(context),
                ),
                const SizedBox(height: 10),
                Text('每个角色的人设、记忆、聊天、动态、头像和声音都分开存，切换不会弄丢原来的。',
                    style: TextStyle(fontSize: 11, height: 1.5, color: xi.muted)),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CreateCharacterSheet extends StatefulWidget {
  const _CreateCharacterSheet();
  @override
  State<_CreateCharacterSheet> createState() => _CreateCharacterSheetState();
}

class _CreateCharacterSheetState extends State<_CreateCharacterSheet> {
  CharacterTemplate _tpl = kCharacterTemplates.first;
  final _nameCtl = TextEditingController(text: kCharacterTemplates.first.name);
  final _callCtl = TextEditingController(text: '你');
  bool _nameEdited = false;
  bool _busy = false;

  @override
  void dispose() {
    _nameCtl.dispose();
    _callCtl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final name = _nameCtl.text.trim().isEmpty ? _tpl.name : _nameCtl.text.trim();
    final created = await CharacterStore.I.createFromTemplate(_tpl,
        name: name, callUser: _callCtl.text.trim().isEmpty ? '你' : _callCtl.text.trim());
    await switchCharacter(created.id);
    if (mounted) Navigator.pop(context, created);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('新建角色',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: xi.text)),
            const SizedBox(height: 4),
            Text('先选一个模板打底，名字可以自己起，之后都能改。',
                style: TextStyle(fontSize: 12, color: xi.muted)),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in kCharacterTemplates)
                GestureDetector(
                  onTap: () => setState(() {
                    _tpl = t;
                    if (!_nameEdited) _nameCtl.text = t.name;
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      gradient: t.id == _tpl.id
                          ? LinearGradient(colors: [xi.primary, xi.accent])
                          : null,
                      color: t.id == _tpl.id ? null : xi.soft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: xi.line, width: 0.7),
                    ),
                    child: Text(t.id == 'blank' ? '空白创建' : t.name,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.id == _tpl.id ? Colors.white : xi.text)),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            Text(_tpl.desc, style: TextStyle(fontSize: 12, color: xi.muted)),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtl,
              onChanged: (_) => _nameEdited = true,
              decoration: const InputDecoration(labelText: '角色名字', hintText: '给它起个名字'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _callCtl,
              decoration: const InputDecoration(labelText: '它怎么称呼你', hintText: '你'),
            ),
            const SizedBox(height: 16),
            TidePillButton(label: _busy ? '创建中…' : '创建并切换', onTap: _busy ? null : _submit),
          ],
        ),
      ),
    );
  }
}

class _EditCharacterSheet extends StatefulWidget {
  final CharacterProfile character;
  const _EditCharacterSheet({required this.character});
  @override
  State<_EditCharacterSheet> createState() => _EditCharacterSheetState();
}

class _EditCharacterSheetState extends State<_EditCharacterSheet> {
  late final _nameCtl = TextEditingController(text: widget.character.name);
  late final _callCtl = TextEditingController(text: widget.character.callUser);
  late final _voiceCtl = TextEditingController(text: widget.character.voiceId);
  late String _voiceId = widget.character.voiceId;
  bool _busy = false;

  @override
  void dispose() {
    _nameCtl.dispose();
    _callCtl.dispose();
    _voiceCtl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final picked = await XiPicker.pick('image');
    final b64 = (picked?['base64'] ?? '').toString();
    if (b64.isEmpty) return;
    try {
      final dir = Directory('${XiPaths.dir}/avatars');
      await dir.create(recursive: true);
      final name = (picked?['name'] ?? 'avatar.png').toString();
      final ext = name.contains('.') ? name.split('.').last : 'png';
      final file = File('${dir.path}/${widget.character.id}.$ext');
      await file.writeAsBytes(base64Decode(b64), flush: true);
      widget.character.avatarPath = file.path;
      await CharacterStore.I.persistOnly();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('头像没存上，再试一次')));
      }
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ch = widget.character;
    if (_nameCtl.text.trim().isNotEmpty) ch.name = _nameCtl.text.trim();
    if (_callCtl.text.trim().isNotEmpty) ch.callUser = _callCtl.text.trim();
    ch.voiceId = _voiceCtl.text.trim().isNotEmpty && !kVoiceOptions.any((v) => v.$1 == _voiceId)
        ? _voiceCtl.text.trim()
        : _voiceId;
    await CharacterStore.I.save();
    if (CharacterStore.I.profile.id == ch.id &&
        kVoiceOptions.any((v) => v.$1 == ch.voiceId)) {
      await AppPrefs.I.setTtsMode(ch.voiceId);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = widget.character;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              CharacterAvatar(character: ch, size: 56),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('编辑角色',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: xi.text)),
                  const SizedBox(height: 4),
                  TideCapsuleTag(ch.template.name),
                ]),
              ),
              TidePillButton(label: '换头像', small: true, primary: false, onTap: _pickAvatar),
            ]),
            const SizedBox(height: 16),
            TextField(controller: _nameCtl, decoration: const InputDecoration(labelText: '角色名字')),
            const SizedBox(height: 10),
            TextField(controller: _callCtl, decoration: const InputDecoration(labelText: '它怎么称呼你')),
            const SizedBox(height: 16),
            Text('这个角色的声音', style: TextStyle(fontSize: 12, color: xi.muted)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final v in kVoiceOptions)
                GestureDetector(
                  onTap: () => setState(() {
                    _voiceId = v.$1;
                    _voiceCtl.text = v.$1;
                  }),
                  child: TideCapsuleTag(v.$2, filled: _voiceId == v.$1),
                ),
            ]),
            const SizedBox(height: 10),
            TextField(
              controller: _voiceCtl,
              onChanged: (v) => setState(() => _voiceId = v.trim()),
              decoration: const InputDecoration(
                  labelText: '声音标识（voiceId）', hintText: '选上面的，或填自定义标识'),
            ),
            const SizedBox(height: 16),
            TidePillButton(label: _busy ? '保存中…' : '保存', onTap: _busy ? null : _save),
          ],
        ),
      ),
    );
  }
}
