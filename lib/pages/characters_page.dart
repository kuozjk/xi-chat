import 'dart:convert';
import 'dart:io';
import '../widgets/tr_text.dart';
import '../character/character.dart';
import '../character/template_model_choice.dart';
import '../character/template_avatar.dart';
import 'model_page.dart';
import '../character/character_switch.dart';
import '../memory/local_memory.dart';
import '../memory/memory_merge.dart';
import '../our_days/our_days_cache.dart';
import '../picker/xi_picker.dart';
import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../backup/import_export_ui.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../xi_paths.dart';
import 'voice_page.dart';
import 'role_model_ui.dart';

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
    if (!_hasImage && asset.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: XiGlass.selectedBorder, width: 1.2),
        ),
        child: ClipOval(child: TemplateAvatar(asset: asset, size: size)),
      );
    }
    final hasImage = _hasImage;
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
                image: ResizeImage(FileImage(File(path)),
                    width: (size * 3).round()),
                fit: BoxFit.cover,
                onError: (_, __) {
                  if (mounted && _hasImage) setState(() => _hasImage = false);
                })
            : null,
        border: Border.all(color: XiGlass.selectedBorder, width: 1.2),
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
      child: SizedBox(
        width: 36,
        height: 36,
        child: Icon(Icons.more_horiz_rounded, size: 20, color: xi.muted),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title, String? trailing) =>
      Xi3Section(title,
          trailing: trailing, padding: const EdgeInsets.fromLTRB(2, 0, 2, 10));

  String _metaOf(CharacterProfile ch) {
    // 与记忆页同一口径：本机 + 上次拉到的引擎缓存去重，
    // 不再只数本机（引擎里 162 条时这里曾显示 0 条）。
    final memory =
        '记忆 ${unifiedMemoryCount(LocalMemoryStore.forCharacter(ch.id).map((e) => e.text), OurDaysCache.loadSync(ch.id).map((e) => (e['text'] ?? '').toString()))} 条';
    return ch.templateId == 'blank'
        ? '${voiceLabelOf(ch.voiceId)} · $memory'
        : '${ch.template.name} · ${voiceLabelOf(ch.voiceId)} · $memory';
  }

  Widget _activeCard(BuildContext context, CharacterProfile ch) {
    final xi = context.xi;
    final isMain = CharacterStore.I.isMain(ch.id);
    return Xi3Card(
      tier: Xi3Tier.hero,
      padding: const EdgeInsets.fromLTRB(18, 18, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(clipBehavior: Clip.none, children: [
                CharacterAvatar(character: ch, size: 64),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 15,
                    height: 15,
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
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 21,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                                color: xi.text)),
                        if (isMain)
                          const Xi3Pill('主角色', kind: Xi3PillKind.filled),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(_metaOf(ch),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12.5, height: 1.4, color: xi.muted)),
                  ],
                ),
              ),
              _menuButton(context, ch, isActive: true),
            ],
          ),
          if (isMain) ...[
            const SizedBox(height: 12),
            Text('主要就是他：打开应用默认是他，技能和记忆都全；其他角色是辅助。',
                style: TextStyle(fontSize: 12, height: 1.5, color: xi.muted)),
          ],
          const SizedBox(height: 14),
          // 成品图三胶囊：编辑资料 / 复制一份 / 导出角色包；
          // 当前角色标记与设为主要同排，大字号挤不下就换行不截断。
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Xi3Pill('当前角色',
                  kind: Xi3PillKind.outline, icon: Icons.check_rounded),
              if (!isMain)
                Xi3Pill('设为主要',
                    kind: Xi3PillKind.outline,
                    icon: Icons.star_outline_rounded,
                    onTap: () => _setMain(context, ch)),
              Xi3Pill('编辑资料',
                  icon: Icons.badge_outlined, onTap: () => _edit(context, ch)),
              Xi3Pill('复制一份',
                  icon: Icons.copy_outlined,
                  onTap: () => _onMenu(context, ch, 'duplicate')),
              Xi3Pill('导出角色包',
                  icon: Icons.ios_share_rounded,
                  onTap: () => _onMenu(context, ch, 'export')),
            ],
          ),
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
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 10, 13),
            child: Row(
              children: [
                CharacterAvatar(character: ch, size: 48),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(ch.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: xi.text)),
                            if (CharacterStore.I.isMain(ch.id))
                              const Xi3Pill('主角色', kind: Xi3PillKind.outline),
                          ]),
                      const SizedBox(height: 3),
                      Text(_metaOf(ch),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: xi.muted)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Xi3Pill('切换',
                    kind: Xi3PillKind.outline,
                    onTap: () => _switch(context, ch)),
                _menuButton(context, ch, isActive: false),
              ],
            ),
          ),
        ),
        if (showDivider) xi3Divider(context, indent: 77),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        appBar: const Xi3Header(title: '全部角色', subtitle: '主角色置顶，切换不弄丢原来的'),
        body: AnimatedBuilder(
          animation: CharacterStore.I,
          builder: (context, _) {
            final chars = CharacterStore.I.characters;
            final active = CharacterStore.I.profile;
            final others = chars.where((c) => c.id != active.id).toList();
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
              children: [
                _sectionHeader(context, '正在陪伴', '共 ${chars.length} 个'),
                _activeCard(context, active),
                const SizedBox(height: 22),
                _sectionHeader(
                    context, '其他角色', others.isEmpty ? null : '点切换随时换'),
                if (others.isEmpty)
                  Xi3Card(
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
                  Xi3Card(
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
                // 导入只有一个权威入口：设置 → 导入 / 从备份恢复。
                // 这里只指路，不再重复放一个导入动作。
                const Xi3Note(
                    '每个角色的人设、记忆、聊天和动态都分开保存。导入角色 / 记忆在「设置 → 导入 / 从备份恢复」，选文件先预览。'),
                const SizedBox(height: 22),
                Xi3PrimaryButton(
                    label: '＋ 新建角色', onTap: () => _create(context)),
                const SizedBox(height: 9),
                Center(
                  child: Text('选模板打底，或从零创建',
                      style: TextStyle(fontSize: 12, color: xi.muted)),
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
    // AI娘模板先二选一：绑定推荐模型 / 继续使用当前模型
    final bind = await askTemplateModelChoice(context, _tpl);
    if (bind == null || !mounted) return;
    setState(() => _busy = true);
    final name =
        _nameCtl.text.trim().isEmpty ? _tpl.name : _nameCtl.text.trim();
    final created = await CharacterStore.I.createFromTemplate(_tpl,
        name: name,
        callUser: _callCtl.text.trim().isEmpty ? '你' : _callCtl.text.trim());
    await switchCharacter(created.id);
    var needKey = false;
    if (bind) needKey = !await bindRecommendedModel(_tpl);
    if (!mounted) return;
    Navigator.pop(context, created);
    if (needKey) {
      // 还没那家的钥匙：去模型页填，不假装已经绑好
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ModelPage()));
    }
  }

  Widget _templateCard(CharacterTemplate t, double width) {
    final xi = context.xi;
    final selected = t.id == _tpl.id;
    return SizedBox(
      width: width,
      child: Xi3Card(
        tier: selected ? Xi3Tier.selected : Xi3Tier.group,
        radius: 20,
        padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
        semanticLabel: t.name,
        onTap: () => setState(() {
          _tpl = t;
          if (!_nameEdited) _nameCtl.text = t.name;
        }),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (t.avatarAsset.isNotEmpty)
              ClipOval(
                child: TemplateAvatar(
                    asset: t.avatarAsset,
                    size: 30,
                    semanticLabel: '${t.name}头像'),
              )
            else
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: xi.soft,
                  shape: BoxShape.circle,
                  border: Border.all(color: xi.line, width: 0.7),
                ),
                child: Text(t.name.characters.first,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: xi.text)),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(t.relation.isEmpty ? t.name : t.relation,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: xi.text)),
            ),
            if (selected)
              Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      colors: [XiBrand.primaryGradA, XiBrand.primaryGradB]),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded,
                    size: 14, color: XiBrand.onPrimary),
              ),
          ]),
          const SizedBox(height: 8),
          Text(t.desc,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final blank = kCharacterTemplates.where((t) => t.id == 'blank').firstOrNull;
    final templates =
        kCharacterTemplates.where((t) => t.id != 'blank').toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 4, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('新建角色',
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: xi.text)),
                    const SizedBox(height: 3),
                    Text('先选模板打底，名字之后都能改',
                        style: TextStyle(fontSize: 12.5, color: xi.muted)),
                  ],
                ),
              ),
              const Xi3LogoMark(size: 36),
            ]),
            const Xi3Section('选模板', padding: EdgeInsets.fromLTRB(2, 18, 2, 10)),
            LayoutBuilder(builder: (context, c) {
              final w = (c.maxWidth - 10) / 2;
              return Wrap(spacing: 10, runSpacing: 10, children: [
                for (final t in templates) _templateCard(t, w),
              ]);
            }),
            if (blank != null) ...[
              const SizedBox(height: 10),
              Xi3Card(
                tier: _tpl.id == 'blank' ? Xi3Tier.selected : Xi3Tier.row,
                radius: 999,
                padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
                semanticLabel: '空白创建',
                onTap: () => setState(() {
                  _tpl = blank;
                  if (!_nameEdited) _nameCtl.text = blank.name;
                }),
                child: Row(children: [
                  Icon(Icons.add_circle_outline_rounded,
                      size: 20, color: xi.text),
                  const SizedBox(width: 10),
                  Text('空白创建',
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: xi.text)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('从零开始，自由设定',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: xi.muted)),
                  ),
                  if (_tpl.id == 'blank')
                    const Icon(Icons.check_circle_rounded,
                        size: 20, color: XiBrand.primaryGradA)
                  else
                    Icon(Icons.chevron_right_rounded,
                        size: 20, color: xi.muted),
                ]),
              ),
            ],
            const SizedBox(height: 18),
            const Xi3FieldLabel('角色名字'),
            TextField(
              controller: _nameCtl,
              onChanged: (_) => _nameEdited = true,
              decoration: xi3Input(context, hint: '给它起个名字'),
            ),
            const SizedBox(height: 14),
            const Xi3FieldLabel('它怎么称呼你'),
            TextField(
              controller: _callCtl,
              decoration: xi3Input(context, hint: '比如：你'),
            ),
            const SizedBox(height: 18),
            Xi3PrimaryButton(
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
        appBar: const Xi3Header(title: '编辑当前角色', subtitle: '名字、称呼和头像在这里改'),
        body: AnimatedBuilder(
          animation: CharacterStore.I,
          builder: (context, _) {
            final ch = character ?? CharacterStore.I.profile;
            final isActive = CharacterStore.I.profile.id == ch.id;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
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
  bool _busy = false;

  @override
  void dispose() {
    _nameCtl.dispose();
    _callCtl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    Map<String, dynamic>? picked;
    try {
      picked = await XiPicker.pick('image');
    } on XiPickerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    final b64 = (picked?['base64'] ?? '').toString();
    if (b64.isEmpty) return;
    try {
      final dir = Directory('${XiPaths.dir}/avatars');
      await dir.create(recursive: true);
      final name = (picked?['name'] ?? 'avatar.png').toString();
      final ext = name.contains('.') ? name.split('.').last : 'png';
      final file = File('${dir.path}/${widget.character.id}.$ext');
      final bytes = base64Decode(b64);
      await file.writeAsBytes(bytes, flush: true);
      if (await file.length() != bytes.length) {
        throw StateError('avatar write incomplete');
      }
      final oldPath = widget.character.avatarPath;
      widget.character.avatarPath = file.path;
      if (!await CharacterStore.I.persistOnly()) {
        widget.character.avatarPath = oldPath;
        throw StateError('avatar path not saved');
      }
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
    // 声音不在这里改（唯一权威是声音设置），保存不碰 voiceId。
    final saved = await CharacterStore.I.save();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!saved) {
      // 没落盘不假报、也不关页面，用户改的内容还在。
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没存上，刚才的修改没生效，再试一次')));
      return;
    }
    if (CharacterStore.I.profile.id == ch.id &&
        EngineStatus.I.isConnected &&
        XiApi.I.loggedIn) {
      final pushed = await CharacterStore.I.applyToEngine(force: true);
      if (!pushed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已存在本机，但这次没同步到引擎；下一条发送前会自动再同步')));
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
              fontSize: 13, fontWeight: FontWeight.w600, color: xi.text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final ch = widget.character;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 身份卡：只放头像、名字和换头像，一眼看清在改谁。
        Xi3Card(
          tier: Xi3Tier.hero,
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
                    Xi3Pill(ch.template.name, kind: Xi3PillKind.outline),
                  ]),
            ),
            const SizedBox(width: 8),
            Xi3Pill('换头像',
                icon: Icons.photo_camera_outlined, onTap: _pickAvatar),
          ]),
        ),
        const SizedBox(height: 22),
        const Xi3Section('基本资料', padding: EdgeInsets.fromLTRB(2, 0, 2, 10)),
        Xi3Card(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _label(context, '角色名字'),
              TextField(
                  controller: _nameCtl,
                  decoration: xi3Input(context, hint: '给它起个名字')),
              const SizedBox(height: 16),
              _label(context, '它怎么称呼你'),
              TextField(
                  controller: _callCtl,
                  decoration: xi3Input(context, hint: '你')),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const Xi3Section('这个角色的声音', padding: EdgeInsets.fromLTRB(2, 0, 2, 10)),
        Xi3Card(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('现在是${voiceLabelOf(ch.voiceId)}。声音只在声音设置里改，这里不重复改，免得几处互相覆盖。',
                  style:
                      TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
              const SizedBox(height: 12),
              if (CharacterStore.I.profile.id == ch.id)
                Xi3SecondaryButton(
                  label: '去声音设置',
                  icon: Icons.graphic_eq_rounded,
                  onTap: () async {
                    await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const VoicePage()));
                    if (mounted) setState(() {});
                  },
                )
              else
                Text('先切换到这个角色，再去「聊天设置 → 声音」里改它的声音。',
                    style:
                        TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Xi3PrimaryButton(
            label: _busy ? '保存中…' : '保存修改', onTap: _busy ? null : _save),
      ],
    );
  }
}
