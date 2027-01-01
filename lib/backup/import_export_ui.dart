import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import '../picker/xi_picker.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';
import '../widgets/tr_text.dart';
import 'character_pack.dart';
import 'xi_backup.dart';

/// 导入导出的一步操作：选文件 → 预览 → 导入，不用现填任何东西。
/// 界面只说人话：不露文件名后缀、地址和术语。
class ImportExportUi {
  static const _ch = MethodChannel('xi/audio');

  /// 导出某个角色的角色包（人设+记忆+头像+声音，不含钥匙/密码）。
  static Future<void> exportCharacterPack(
      BuildContext context, CharacterProfile ch) async {
    try {
      final pack = await CharacterPack.exportPack(ch);
      final ok = await _ch.invokeMethod<bool>('saveText', {
        'name': CharacterPack.fileNameFor(ch),
        'content': const JsonEncoder.withIndent('  ').convert(pack),
        'mime': 'application/json',
      });
      if (!context.mounted) return;
      final memCount = (pack['memories'] as List).length;
      final avatarNote =
          ((pack['character'] as Map)['avatarNote'] ?? '').toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok != true
              ? '没保存成'
              : '「${ch.name}」的角色包存好了：人设、$memCount 条记忆'
                  '${avatarNote.isEmpty ? '、头像和声音都在里面' : '和声音在里面（$avatarNote）'}，不含钥匙和密码')));
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导出没成，再试一次')));
      }
    }
  }

  /// 选一个文件导入：角色包、完整/旧版备份、旧角色/人设/记忆、
  /// 纯文本人设/记忆都走这一条，先预览再导入。
  static Future<void> importFromFile(BuildContext context) async {
    Map<String, dynamic>? picked;
    try {
      picked = await XiPicker.pick('file');
    } on XiPickerException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    }
    if (picked == null || !context.mounted) return;
    final name = (picked['name'] ?? '选的文件').toString();
    final b64 = (picked['base64'] ?? '').toString();
    if (b64.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('读不到这个文件，再选一次')));
      return;
    }
    List<int> bytes;
    try {
      bytes = base64Decode(b64);
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这个文件读不出来，换一个试试')));
      return;
    }
    final preview = ImportParser.parse(name, bytes);
    if (!context.mounted) return;
    final message = await showGlassSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ImportPreviewSheet(preview: preview, fileName: name),
    );
    if (message != null && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }
}

String _voiceLabel(String voiceId) {
  for (final v in kVoiceOptions) {
    if (v.$1 == voiceId) return v.$2;
  }
  return voiceId.isEmpty ? '跟随语音设置' : '自定义声音';
}

/// 导入预览弹层：看清导什么、导到哪，再点「就导入」。
class ImportPreviewSheet extends StatefulWidget {
  final ImportPreview preview;
  final String fileName;
  const ImportPreviewSheet(
      {super.key, required this.preview, this.fileName = ''});

  @override
  State<ImportPreviewSheet> createState() => _ImportPreviewSheetState();
}

class _ImportPreviewSheetState extends State<ImportPreviewSheet> {
  late ImportPreview _preview = widget.preview;
  bool _switchToFirst = true;
  bool _applyToXi = true;
  bool _busy = false;

  /// 现有的汐模板角色：导入可套用到她身上替换，不新建一位。
  CharacterProfile? get _existingXi => CharacterStore.I.characters
      .where((c) => c.templateId == 'xi')
      .firstOrNull;

  bool get _canApplyToXi =>
      !_preview.isFullBackup &&
      _preview.characters.length == 1 &&
      _existingXi != null;

  Future<void> _doImport() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final String message;
      if (_preview.isFullBackup) {
        message = await _restoreFullBackup(_preview.rawBackup!);
      } else {
        final applyToXi = _canApplyToXi && _applyToXi;
        final r = await ImportApplier.apply(_preview,
            switchToFirst: applyToXi || _switchToFirst,
            applyToExistingId: applyToXi ? _existingXi!.id : '');
        if (r.switchedToId != null) {
          // 本机角色已切换；声音/会话同步放后台，引擎离线不拖住成功提示
          unawaited(switchCharacter(r.switchedToId!));
        }
        var momentsNote = '';
        if (_preview.legacyMoments.isNotEmpty) {
          final ownerId = r.characterIds.isNotEmpty
              ? r.characterIds.first
              : CharacterStore.I.activeId;
          if (XiApi.I.loggedIn) {
            try {
              final res = await XiApi.I.restoreAll({
                'data': {
                  'moments': [
                    for (final m in _preview.legacyMoments)
                      {...m, 'characterId': ownerId},
                  ],
                },
              });
              final restored = res['restored'];
              final n = restored is Map ? (restored['moments'] ?? 0) : 0;
              momentsNote = '，动态恢复 $n 条';
            } catch (_) {
              momentsNote =
                  '，动态 ${_preview.legacyMoments.length} 条这次没恢复，连上后再导入一次';
            }
          } else {
            momentsNote = '，动态 ${_preview.legacyMoments.length} 条等引擎连上后再导入一次';
          }
        }
        final who = r.characterNames.isNotEmpty
            ? '「${r.characterNames.first}」'
            : '「${CharacterStore.I.profile.name}」';
        final action = r.charactersAdded > 0
            ? '已新建'
            : r.charactersUpdated > 0
                ? '已套用到'
                : '已记到';
        final where = r.switchedToName != null
            ? '，现在陪你的是$who'
            : r.characterNames.isNotEmpty
                ? '，在全部角色里，当前仍是「${CharacterStore.I.profile.name}」'
                : '';
        final chatNote = r.chatArchived > 0
            ? (r.chatArchiveSaved
                ? '；聊天 ${r.chatArchived} 条已存成本机留档'
                    '（不能变回可继续聊的聊天）'
                : '；聊天留档没存上，备份文件先别删')
            : '';
        message = _preview.characters.isEmpty &&
                _preview.memories.isEmpty &&
                r.chatArchived > 0
            ? '存好了$chatNote'
            : '导入好了：$action$who，记忆新增 ${r.memoriesAdded} 条'
                '（文件里共 ${_preview.memories.length} 条）$momentsNote$where'
                '$chatNote'
                '${r.warnings.isEmpty ? '' : '；${r.warnings.join('；')}'}';
      }
      if (mounted) Navigator.pop(context, message);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导入没成，再试一次')));
      }
    }
  }

  Future<String> _restoreFullBackup(Map<String, dynamic> backup) async {
    final local = await XiBackup.restoreLocal(backup);
    // 聊天真存成本机留档（引擎不支持导回会话，文案明说）。
    final chat = await XiBackup.archiveChat(backup);
    Map<dynamic, dynamic> m = const {};
    var engineDone = false;
    var engineFailed = false;
    if (XiBackup.hasEnginePart(backup)) {
      await XiAutoLogin.ensure();
      if (XiApi.I.loggedIn) {
        try {
          // 只发引擎认的部分，聊天/本机部分不发，
          // 大备份也不撞引擎恢复的体积上限。
          final res =
              await XiApi.I.restoreAll(XiBackup.engineRestorePayload(backup));
          final re = res['restored'];
          m = re is Map ? re : const {};
          engineDone = true;
        } catch (_) {
          // 本机部分已经恢复好了，引擎失败单独报，不假报整体失败。
          engineFailed = true;
        }
      }
    }
    if (local != null) {
      unawaited(switchCharacter(CharacterStore.I.activeId));
    }
    final parts = <String>[
      if (local != null)
        '${local.characterNames.isEmpty ? '角色' : '「${local.characterNames.join('」「')}」'}'
            '新增 ${local.charactersAdded}、更新 ${local.charactersUpdated}，'
            '本机记忆新增 ${local.memories} 条${local.settings ? '，设置已恢复' : ''}，'
            '现在陪你的是「${local.activeName}」',
      if (engineDone)
        '引擎记忆 ${m['memories'] ?? 0} 条，动态 ${m['moments'] ?? 0} 条，'
            '人设${m['persona'] == true ? '已恢复' : '没改'}',
      if (chat.count > 0)
        chat.saved
            ? '聊天 ${chat.count} 条已存成本机留档${chat.alreadyThere ? '（之前存过）' : ''}，'
                '不能变回可继续聊的聊天'
            : '聊天留档没存上，备份文件先别删',
      if (engineFailed) '引擎那部分这次没恢复成（本机部分已经好了），连上后再导入一次',
      if (!engineDone && !engineFailed && XiBackup.hasEnginePart(backup))
        '引擎还没连上，引擎里的记忆/动态/人设还没恢复，连上后再导入一次',
      if (local == null && !engineDone && chat.count == 0) '这个文件里没有可恢复的内容',
    ];
    return '恢复好了：${parts.join('；')}';
  }

  Widget _row(BuildContext context, IconData icon, String text) {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: xi.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 13, height: 1.45, color: xi.text)),
          ),
        ],
      ),
    );
  }

  List<Widget> _backupRows(BuildContext context) {
    final data = (_preview.rawBackup!['data'] as Map?) ?? const {};
    final local = data['local'] as Map?;
    final chars = local?['characters'] as Map?;
    final charList = chars?['list'] is List ? chars!['list'] as List : const [];
    final charCount = charList.length;
    final charNames = charList
        .whereType<Map>()
        .map((e) => (e['name'] ?? '').toString())
        .where((e) => e.isNotEmpty)
        .toList();
    final activeId = (chars?['activeId'] ?? '').toString();
    final activeName = charList
        .whereType<Map>()
        .where((e) => (e['id'] ?? '').toString() == activeId)
        .map((e) => (e['name'] ?? '').toString())
        .firstOrNull;
    final localMems = local?['localMemories'] is List
        ? (local!['localMemories'] as List).length
        : 0;
    final engineMems =
        data['memories'] is List ? (data['memories'] as List).length : 0;
    final moments =
        data['moments'] is List ? (data['moments'] as List).length : 0;
    final chatCount = XiBackup.chatCount(_preview.rawBackup!);
    return [
      if (charCount > 0)
        _row(context, Icons.people_outline_rounded,
            '角色 ${charNames.isEmpty ? '$charCount 个' : '「${charNames.join('」「')}」'}（合并进来，不删现在的）${activeName == null || activeName.isEmpty ? '' : '，导入后切换到「$activeName」'}'),
      if (localMems > 0)
        _row(context, Icons.psychology_outlined, '本机记忆 $localMems 条'),
      if (local?['settings'] is Map)
        _row(context, Icons.settings_outlined, '设置一份（权限开关不会跟着打开）'),
      if (engineMems > 0)
        _row(context, Icons.cloud_outlined, '引擎记忆 $engineMems 条'),
      if (moments > 0)
        _row(context, Icons.photo_library_outlined, '动态 $moments 条'),
      if (data['persona'] is Map) _row(context, Icons.face_outlined, '当前人设一份'),
      if (chatCount > 0)
        _row(context, Icons.chat_bubble_outline_rounded,
            '聊天记录 $chatCount 条：存成本机留档，不能变回可继续聊的聊天'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final p = _preview;
    final currentName = CharacterStore.I.profile.name;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 6, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [xi.primary, xi.accent]),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                    p.canImport
                        ? Icons.file_download_outlined
                        : Icons.info_outline_rounded,
                    size: 19,
                    color: xi.onMine),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.canImport ? '导入预览' : '这个文件导不了',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                    const SizedBox(height: 2),
                    Text(
                        widget.fileName.isEmpty
                            ? p.formatLabel
                            : '${p.formatLabel} · ${widget.fileName.replaceFirst(RegExp(r'\.[^.]+$'), '')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            if (!p.canImport) ...[
              Text(p.unsupported!,
                  style: TextStyle(fontSize: 14, height: 1.55, color: xi.text)),
              const SizedBox(height: 18),
              TidePillButton(label: '知道了', onTap: () => Navigator.pop(context)),
            ] else ...[
              if (p.plainText != null) ...[
                Row(children: [
                  for (final (label, asMemory) in [
                    ('当人设导入', false),
                    ('当记忆导入', true)
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label:
                            Text(label, style: const TextStyle(fontSize: 12)),
                        selected: p.plainAsMemory == asMemory,
                        onSelected: (_) => setState(() =>
                            _preview = p.reparsePlain(asMemory: asMemory)),
                      ),
                    ),
                ]),
                const SizedBox(height: 8),
              ],
              if (p.isFullBackup) ..._backupRows(context),
              for (var i = 0; i < p.characters.length; i++)
                _row(
                  context,
                  Icons.person_outline_rounded,
                  '${_canApplyToXi && _applyToXi ? '套用到现有「${_existingXi!.name}」（不新建）' : '新角色「${p.characters[i].name}」'}：人设 ${p.characters[i].personaText.length} 字'
                  '${p.memories.where((m) => m.ownerIndex == i).isEmpty ? '' : '，记忆 ${p.memories.where((m) => m.ownerIndex == i).length} 条'}'
                  '，${p.characters[i].avatarBytes != null ? '带头像' : '没有头像'}'
                  '，声音：${_voiceLabel(p.characters[i].voiceId)}',
                ),
              if (p.characters.isEmpty && p.memories.isNotEmpty) ...[
                _row(context, Icons.psychology_outlined,
                    '记忆 ${p.memories.length} 条，记到当前角色「$currentName」名下'),
                for (final m in p.memories.take(3))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 2, 0, 2),
                    child: Text('· ${m.text}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ),
              ],
              if (p.legacyChat.isNotEmpty && !p.isFullBackup)
                _row(
                    context,
                    Icons.chat_bubble_outline_rounded,
                    '聊天记录 ${p.legacyChat.length} 条：存成本机留档，'
                    '不能变回可继续聊的聊天'),
              if (p.legacyMoments.isNotEmpty)
                _row(context, Icons.photo_library_outlined,
                    '动态 ${p.legacyMoments.length} 条，恢复到导入角色名下'),
              for (final w in p.warnings)
                _row(context, Icons.warning_amber_rounded, w),
              _row(
                  context,
                  Icons.lock_outline_rounded,
                  p.isFullBackup
                      ? '不含钥匙和密码；聊天只存本机留档，不导回会话'
                      : _canApplyToXi && _applyToXi
                          ? '替换现有「${_existingXi!.name}」的人设，记忆记到她名下，不新建角色；不带钥匙和密码'
                          : '新建或更新导入角色，不删现在的；不带钥匙和密码'),
              if (_canApplyToXi)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    for (final (label, v) in [
                      ('套用到现有「${_existingXi!.name}」', true),
                      ('新建角色', false)
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label:
                              Text(label, style: const TextStyle(fontSize: 12)),
                          selected: _applyToXi == v,
                          onSelected: (_) => setState(() => _applyToXi = v),
                        ),
                      ),
                  ]),
                ),
              if (p.characters.isNotEmpty &&
                  !p.isFullBackup &&
                  !(_canApplyToXi && _applyToXi))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(
                      child: Text('导入后切换到「${p.characters.first.name}」',
                          style: TextStyle(fontSize: 13, color: xi.text)),
                    ),
                    Switch(
                      value: _switchToFirst,
                      onChanged: (v) => setState(() => _switchToFirst = v),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ]),
                ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: TidePillButton(
                      label: '算了',
                      primary: false,
                      onTap: _busy ? null : () => Navigator.pop(context)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TidePillButton(
                      label: _busy ? '导入中…' : '就导入',
                      onTap: _busy ? null : _doImport),
                ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}
