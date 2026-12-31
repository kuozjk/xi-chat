import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../memory/local_memory.dart';
import '../picker/xi_picker.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../backup/import_export_ui.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../xi_paths.dart';

/// 角色头像：用户自己的图优先；没有时用模板自带头像
/// （官方模板「汐」的定版图）；再没有用首字渐变圆。
/// 文件在不在只查一次（别每次重绘同步查磁盘），图按显示尺寸解码。
class CharacterAvatar extends StatefulWidget {
  final CharacterProfile character;
  final double size;
  const CharacterAvatar({super.key, required this.character, this.size = 52});

  @override
  State<CharacterAvatar> createState() => _CharacterAvatarState();
}

class _CharacterAvatarState extends State<CharacterAvatar> {
  bool _hasImage = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(CharacterAvatar old) {
    super.didUpdateWidget(old);
    if (old.character.avatarPath != widget.character.avatarPath ||
        old.character.templateId != widget.character.templateId) {
      _check();
    }
  }

  void _check() {
    final path = widget.character.avatarPath;
    _hasImage = path.isNotEmpty && File(path).existsSync();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final size = widget.size;
    final path = widget.character.avatarPath;
    // 模板自带头像只在用户没设自己的头像时用；
    // 设了但文件没了就回退首字，不拿官方图冒充。
    final asset = path.isEmpty ? widget.character.avatarAsset : '';
    final hasImage = _hasImage || asset.isNotEmpty;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient:
            hasImage ? null : LinearGradient(colors: [xi.primary, xi.accent]),
        image: hasImage
            ? DecorationImage(
                image: ResizeImage(
                    _hasImage
                        ? FileImage(File(path))
                        : AssetImage(asset) as ImageProvider,
                    width: (size * 3).round()),
                fit: BoxFit.cover,
                onError: (_, __) {
                  if (mounted && _hasImage) setState(() => _hasImage = false);
                })
            : null,
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.9), width: 1.5),
      ),
      child: hasImage
          ? null
          : Text(widget.character.initial,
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
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已创建并切换到「${created.name}」')));
    }
  }

  Future<void> _edit(BuildContext context, CharacterProfile ch) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CharacterEditPage(character: ch)),
    );
  }

  Future<void> _delete(BuildContext context, CharacterProfile ch) async {
    if (CharacterStore.I.characters.length <= 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('至少保留一个角色')));
      return;
    }
    final first = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.person_remove_outlined,
        danger: true,
        title: Text('删除「${ch.name}」？'),
        content: const Text('角色档案、本机记忆、头像和它的动态缓存都会一起删掉，删了找不回。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('继续')),
        ],
      ),
    );
    if (first != true || !context.mounted) return;
    final second = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.warning_amber_rounded,
        danger: true,
        title: const Text('再确认一次'),
        content: Text('真的删除「${ch.name}」吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('不删了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认删除')),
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
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ok ? '已删除「${ch.name}」' : '至少保留一个角色')));
    }
  }

  Future<void> _switch(BuildContext context, CharacterProfile ch) async {
    if (CharacterStore.I.profile.id == ch.id) return;
    await switchCharacter(ch.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已切换到「${ch.name}」')));
    }
  }

  Future<void> _setMain(BuildContext context, CharacterProfile ch) async {
    final ok = await CharacterStore.I.setMain(ch.id);
    if (ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已设为主要：打开应用默认就是「${ch.name}」，列表里也置顶')));
    }
  }

  Future<void> _onMenu(
      BuildContext context, CharacterProfile ch, String v) async {
    if (v == 'switch') await _switch(context, ch);
    if (v == 'main' && context.mounted) await _setMain(context, ch);
    if (v == 'edit' && context.mounted) await _edit(context, ch);
    if (v == 'duplicate') {
      final copy = await CharacterStore.I.duplicate(ch.id);
      if (copy != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已复制为「${copy.name}」，记忆和头像都是独立一份')));
      }
    }
    if (v == 'export' && context.mounted) {
      await ImportExportUi.exportCharacterPack(context, ch);
    }
    if (v == 'import' && context.mounted) {
      await ImportExportUi.importFromFile(context);
    }
    if (v == 'delete' && context.mounted) await _delete(context, ch);
  }

  Widget _menuButton(BuildContext context, CharacterProfile ch,
      {required bool isActive}) {
    final xi = context.xi;
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (v) => _onMenu(context, ch, v),
      // 切换行内已有胶囊、当前角色已有「编辑资料」胶囊，
      // 菜单不再重复，只留复制/删除（非当前角色的编辑保留）。
      itemBuilder: (_) => [
        if (!CharacterStore.I.isMain(ch.id))
          xiPopupMenuItem(
              value: 'main', icon: Icons.star_rounded, label: '设为主要'),
        if (!isActive)
          xiPopupMenuItem(
              value: 'edit', icon: Icons.edit_outlined, label: '编辑资料'),
        xiPopupMenuItem(
            value: 'duplicate', icon: Icons.copy_outlined, label: '复制一份'),
        xiPopupMenuItem(
            value: 'export', icon: Icons.ios_share_rounded, label: '导出角色包'),
        xiPopupMenuItem(
            value: 'delete',
            icon: Icons.delete_outline_rounded,
            label: '删除角色',
            danger: true),
      ],
      child: Container(
        width: 38,
        height: 38,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: xi.soft,
          shape: BoxShape.circle,
          border: Border.all(color: xi.line, width: 0.7),
        ),
        child: Icon(Icons.more_horiz_rounded, size: 20, color: xi.muted),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, String? trailing) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                    color: xi.muted)),
          ),
          if (trailing != null)
            Text(trailing, style: TextStyle(fontSize: 12, color: xi.muted)),
        ],
      ),
    );
  }

  String _metaOf(CharacterProfile ch) {
    final memory = '记忆 ${LocalMemoryStore.forCharacter(ch.id).length} 条';
    return ch.templateId == 'blank'
        ? '${voiceLabelOf(ch.voiceId)} · $memory'
        : '${ch.template.name} · ${voiceLabelOf(ch.voiceId)} · $memory';
  }

  Widget _activeCard(BuildContext context, CharacterProfile ch) {
    final xi = context.xi;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [XiBrand.mineDeep, XiBrand.deepSea2]
              : const [XiBrand.glassFillLight, Color(0xC7E8F3FA)],
        ),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
            color: xi.primary.withValues(alpha: dark ? 0.55 : 0.35), width: 1),
        boxShadow: [
          BoxShadow(
            color: xi.primary.withValues(alpha: dark ? 0.22 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CharacterAvatar(character: ch, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 2),
                    Text(ch.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 21,
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 4),
                    Text(_metaOf(ch),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ],
                ),
              ),
              _menuButton(context, ch, isActive: true),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const TideCapsuleTag('当前角色',
                  filled: true, icon: Icons.check_rounded),
              const SizedBox(width: 8),
              if (CharacterStore.I.isMain(ch.id))
                const TideCapsuleTag('主角色', icon: Icons.star_rounded)
              else
                TidePillButton(
                  label: '设为主要',
                  small: true,
                  primary: false,
                  onTap: () => _setMain(context, ch),
                ),
              const Spacer(),
              TidePillButton(
                label: '编辑资料',
                small: true,
                primary: false,
                onTap: () => _edit(context, ch),
              ),
            ],
          ),
          if (CharacterStore.I.isMain(ch.id)) ...[
            const SizedBox(height: 10),
            Text('主要就是他：打开应用默认是他，技能和记忆都全；其他角色是辅助。',
                style: TextStyle(fontSize: 11, height: 1.5, color: xi.muted)),
          ],
        ],
      ),
    );
  }

  Widget _otherRow(BuildContext context, CharacterProfile ch,
      {required bool showDivider}) {
    final xi = context.xi;
    return Column(
      children: [
        InkWell(
          onTap: () => _switch(context, ch),
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                CharacterAvatar(character: ch, size: 46),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                          child: Text(ch.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: xi.text)),
                        ),
                        if (CharacterStore.I.isMain(ch.id)) ...[
                          const SizedBox(width: 8),
                          const TideCapsuleTag('主角色',
                              small: true, icon: Icons.star_rounded),
                        ],
                      ]),
                      const SizedBox(height: 4),
                      Text(_metaOf(ch),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: xi.muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                TidePillButton(
                  label: '切换',
                  small: true,
                  primary: false,
                  onTap: () => _switch(context, ch),
                ),
                const SizedBox(width: 6),
                _menuButton(context, ch, isActive: false),
              ],
            ),
          ),
        ),
        if (showDivider)
          Padding(
            padding: const EdgeInsets.only(left: 72, right: 16),
            child: Divider(height: 1, color: xi.line),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('全部角色')),
        body: AnimatedBuilder(
          animation: CharacterStore.I,
          builder: (context, _) {
            final chars = CharacterStore.I.characters;
            final active = CharacterStore.I.profile;
            final others = chars.where((c) => c.id != active.id).toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                _sectionHeader(context, '正在陪伴', '共 ${chars.length} 个'),
                _activeCard(context, active),
                const SizedBox(height: 24),
                _sectionHeader(context, '其他角色',
                    others.isEmpty ? null : '${others.length} 个'),
                if (others.isEmpty)
                  TideCard(
                    radius: 30,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 18),
                    child: Row(
                      children: [
                        Icon(Icons.people_outline_rounded,
                            size: 22, color: xi.muted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('还没有其他角色，新建一个就能随时切换。',
                              style: TextStyle(
                                  fontSize: 13, height: 1.45, color: xi.muted)),
                        ),
                      ],
                    ),
                  )
                else
                  TideCard(
                    radius: 30,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        for (var i = 0; i < others.length; i++)
                          _otherRow(context, others[i],
                              showDivider: i != others.length - 1),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),
                TideCard(
                  radius: 30,
                  padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                  onTap: () => _create(context),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient:
                              LinearGradient(colors: [xi.primary, xi.accent]),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.add_rounded,
                            size: 24, color: Colors.white),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('＋ 新建角色',
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: xi.text)),
                            const SizedBox(height: 4),
                            Text('选模板打底，或从零创建',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 22, color: xi.muted),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                TideCard(
                  radius: 30,
                  padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                  onTap: () => ImportExportUi.importFromFile(context),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: xi.soft,
                          shape: BoxShape.circle,
                          border: Border.all(color: xi.line, width: 0.7),
                        ),
                        child: Icon(Icons.file_download_outlined,
                            size: 22, color: xi.primary),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('导入角色 / 记忆',
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: xi.text)),
                            const SizedBox(height: 4),
                            Text('选文件先预览，角色包、旧备份、旧人设都能导',
                                style:
                                    TextStyle(fontSize: 12, color: xi.muted)),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded,
                          size: 22, color: xi.muted),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                      '主角色置顶、打开应用默认就是他；每个角色的人设、记忆、聊天和动态都分开保存，切换不会弄丢原来的。',
                      style: TextStyle(
                          fontSize: 11, height: 1.5, color: xi.muted)),
                ),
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
    final name =
        _nameCtl.text.trim().isEmpty ? _tpl.name : _nameCtl.text.trim();
    final created = await CharacterStore.I.createFromTemplate(_tpl,
        name: name,
        callUser: _callCtl.text.trim().isEmpty ? '你' : _callCtl.text.trim());
    await switchCharacter(created.id);
    if (mounted) Navigator.pop(context, created);
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 8, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [xi.primary, xi.accent]),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.person_add_alt_1_outlined,
                    size: 18, color: xi.onMine),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('新建角色',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 2),
                    Text('先选一个模板打底，名字可以自己起，之后都能改。',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in kCharacterTemplates)
                GestureDetector(
                  onTap: () => setState(() {
                    _tpl = t;
                    if (!_nameEdited) _nameCtl.text = t.name;
                  }),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    decoration: BoxDecoration(
                      gradient: t.id == _tpl.id
                          ? LinearGradient(colors: [xi.primary, xi.accent])
                          : null,
                      color: t.id == _tpl.id ? null : xi.soft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: xi.line, width: 0.7),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (t.avatarAsset.isNotEmpty) ...[
                        ClipOval(
                          child: Image.asset(t.avatarAsset,
                              width: 20,
                              height: 20,
                              fit: BoxFit.cover,
                              cacheWidth: 60,
                              semanticLabel: '${t.name}头像'),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (t.id == _tpl.id) ...[
                        Icon(Icons.check_rounded, size: 15, color: xi.onMine),
                        const SizedBox(width: 4),
                      ],
                      Text(t.id == 'blank' ? '空白创建' : t.name,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: t.id == _tpl.id ? xi.onMine : xi.text)),
                    ]),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            Text(_tpl.desc, style: TextStyle(fontSize: 12, color: xi.muted)),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtl,
              onChanged: (_) => _nameEdited = true,
              decoration:
                  const InputDecoration(labelText: '角色名字', hintText: '给它起个名字'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _callCtl,
              decoration:
                  const InputDecoration(labelText: '它怎么称呼你', hintText: '你'),
            ),
            const SizedBox(height: 16),
            TidePillButton(
                label: _busy ? '创建中…' : '创建并切换', onTap: _busy ? null : _submit),
          ],
        ),
      ),
    );
  }
}

/// 当前角色编辑页：入口直达编辑，不再重复角色列表。
class CharacterEditPage extends StatelessWidget {
  final CharacterProfile? character;
  const CharacterEditPage({super.key, this.character});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: AppBar(title: const Text('编辑当前角色')),
        body: AnimatedBuilder(
          animation: CharacterStore.I,
          builder: (context, _) {
            final ch = character ?? CharacterStore.I.profile;
            final isActive = CharacterStore.I.profile.id == ch.id;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                CharacterEditForm(
                  key: ValueKey(ch.id),
                  character: ch,
                  onSaved: () => ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('已保存'))),
                ),
                const SizedBox(height: 22),
                if (!isActive)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('这是其他角色的资料；切换到它之后，在「我的」里编辑它的人设和记忆。',
                        style: TextStyle(
                            fontSize: 12, height: 1.5, color: xi.muted)),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class CharacterEditForm extends StatefulWidget {
  final CharacterProfile character;
  final VoidCallback? onSaved;
  const CharacterEditForm({super.key, required this.character, this.onSaved});
  @override
  State<CharacterEditForm> createState() => _CharacterEditFormState();
}

class _CharacterEditFormState extends State<CharacterEditForm> {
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
    ch.voiceId = _voiceCtl.text.trim().isNotEmpty &&
            !kVoiceOptions.any((v) => v.$1 == _voiceId)
        ? _voiceCtl.text.trim()
        : _voiceId;
    final saved = await CharacterStore.I.save();
    // 当前角色保存后立刻应用，包括自定义音色标识（走自定义服务）
    if (CharacterStore.I.profile.id == ch.id) {
      await applyCharacterVoice(ch);
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!saved) {
      // 没落盘不假报、也不关页面，用户改的内容还在。
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('没存上，刚才的修改没生效，再试一次')));
      return;
    }
    if (CharacterStore.I.profile.id == ch.id &&
        EngineStatus.I.isConnected &&
        XiApi.I.loggedIn) {
      final pushed = await CharacterStore.I.applyToEngine(force: true);
      if (!pushed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('已存在本机，但这次没同步到引擎；下一条发送前会自动再同步')));
      }
    }
    if (!mounted) return;
    if (widget.onSaved != null) {
      widget.onSaved!();
    } else {
      Navigator.pop(context);
    }
  }

  Widget _label(BuildContext context, String text) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(text,
          style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: xi.muted)),
    );
  }

  Widget _voiceCapsule(BuildContext context, (String, String) v) {
    final xi = context.xi;
    final selected = _voiceId == v.$1 || (_voiceId == 'breeze' && v.$1 == 'openai');
    return GestureDetector(
      onTap: () => setState(() {
        _voiceId = v.$1;
        _voiceCtl.text = v.$1;
      }),
      child: Container(
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient:
              selected ? LinearGradient(colors: [xi.primary, xi.accent]) : null,
          color: selected ? null : xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: selected ? Colors.transparent : xi.line, width: 0.8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              const Icon(Icons.check_rounded, size: 16, color: Colors.white),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(switch (v.$1) {'system' => '手机自带','deepseek' => 'DeepSeek','openai' => '自定义声音',_ => v.$2},
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: selected ? xi.onMine : xi.text)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = widget.character;
    final showVoiceId =
        _voiceId == 'openai' || !kVoiceOptions.any((v) => v.$1 == _voiceId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 身份卡：只放头像、名字和换头像，一眼看清在改谁。
        TideCard(
          radius: 30,
          padding: const EdgeInsets.fromLTRB(18, 18, 16, 18),
          child: Row(children: [
            CharacterAvatar(character: ch, size: 64),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ch.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 20,
                            height: 1.15,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 8),
                    TideCapsuleTag(ch.template.name),
                  ]),
            ),
            const SizedBox(width: 8),
            TidePillButton(
                label: '换头像', small: true, primary: false, onTap: _pickAvatar),
          ]),
        ),
        const SizedBox(height: 22),
        TideSectionTitle('基本资料',
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
        TideCard(
          radius: 30,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _label(context, '角色名字'),
              TextField(
                  controller: _nameCtl,
                  decoration: const InputDecoration(hintText: '给它起个名字')),
              const SizedBox(height: 16),
              _label(context, '它怎么称呼你'),
              TextField(
                  controller: _callCtl,
                  decoration: const InputDecoration(hintText: '你')),
            ],
          ),
        ),
        const SizedBox(height: 22),
        TideSectionTitle('这个角色用什么声音', padding: const EdgeInsets.fromLTRB(8, 0, 8, 8)),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Text('手机自带只能把回复念出来；DeepSeek 和自定义声音还能在聊天里发语音条。没配好时去「我的 → 语音」里选。',
              style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        ),
        TideCard(
          radius: 30,
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 3.4,
                children: [
                  for (final v in kVoiceOptions) _voiceCapsule(context, v),
                ],
              ),
              if (showVoiceId) ...[
                const SizedBox(height: 16),
                _label(context, '自定义音色名（不懂就别填）'),
                TextField(
                  controller: _voiceCtl,
                  onChanged: (v) => setState(() => _voiceId = v.trim()),
                  decoration: const InputDecoration(
                      hintText: '服务商给的音色名，如 alloy；留空就用默认声音'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        TidePillButton(
            label: _busy ? '保存中…' : '保存修改', onTap: _busy ? null : _save),
      ],
    );
  }
}
