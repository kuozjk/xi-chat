import '../widgets/tr_text.dart';
import 'dart:convert';
import 'package:flutter/services.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../backup/import_export_ui.dart';
import '../backup/xi_backup.dart';
import '../character/character.dart';
import '../design/xicore_design.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';

/// 备份与恢复（独立页，成品图册「备份与恢复」）：
/// 导出角色包 / 完整备份 / 聊天记录 / 网页版，导入先预览再合并。
/// 功能与旧设置页展开区同一套（lib/backup），只是收成一页，
/// 设置页只留一个入口。备份不含钥匙、密码本和账号凭据。
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  static const _ch = MethodChannel('xi/audio');

  /// 正在跑的动作名（空 = 没在跑）：防连点重复导出，行上转圈明说。
  String _busy = '';

  String _err(Object e) => e is XiApiException
      ? e.message
      : e.toString().replaceFirst('Exception: ', '');

  void _snack(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  String get _dateSuffix {
    final now = DateTime.now();
    final mm = now.month.toString().padLeft(2, '0');
    final dd = now.day.toString().padLeft(2, '0');
    return '${now.year}$mm$dd';
  }

  Future<void> _run(String key, Future<void> Function() fn) async {
    if (_busy.isNotEmpty) return;
    setState(() => _busy = key);
    try {
      await fn();
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _exportCharacter() => _run(
      'character',
      () => ImportExportUi.exportCharacterPack(
          context, CharacterStore.I.profile));

  Future<void> _fullBackup() => _run('full', () async {
        await XiAutoLogin.ensure();
        if (!mounted) return;
        try {
          // 引擎连上就带引擎部分；没连上先备本机部分，不假装完整
          Map<String, dynamic>? engine;
          if (XiApi.I.loggedIn) {
            try {
              engine = await XiApi.I.backupAll();
            } catch (_) {}
          }
          final j = XiBackup.compose(engine);
          final content = const JsonEncoder.withIndent('  ').convert(j);
          final ok = await _ch.invokeMethod<bool>('saveText', {
            'name': 'xi-chat-full-backup-$_dateSuffix.json',
            'content': content,
            'mime': 'application/json',
          });
          _snack(ok != true
              ? '没保存成'
              : engine != null
                  ? '备份存好了：全部角色、本机记忆、设置和引擎数据都在里面（不含钥匙）'
                  : '引擎没连上，只备份了本机部分：全部角色、本机记忆和设置（不含钥匙）');
        } catch (e) {
          _snack('备份没成：${_err(e)}');
        }
      });

  Future<void> _backupChat() => _run('chat', () async {
        await XiAutoLogin.ensure();
        if (!XiApi.I.loggedIn) {
          _snack('先连上引擎（输一次暗号）再备份');
          return;
        }
        try {
          final j = await XiApi.I.exportChat();
          final ok = await _ch.invokeMethod<bool>('saveText', {
            'name': 'xi-chat-backup-$_dateSuffix.json',
            'content': jsonEncode(j),
          });
          final count = j['count'] ?? 0;
          _snack(ok == true ? '备份好了（$count 条消息）' : '没保存');
        } catch (e) {
          _snack('备份没成：${_err(e)}');
        }
      });

  Future<void> _exportHtml() => _run('html', () async {
        await XiAutoLogin.ensure();
        if (!mounted) return;
        if (!XiApi.I.loggedIn) {
          _snack('先连上引擎再导出');
          return;
        }
        try {
          final html = await XiApi.I.exportHtml();
          final ok = await _ch.invokeMethod<bool>('saveText', {
            'name': 'xi-chat-$_dateSuffix.html',
            'content': html,
            'mime': 'text/html',
          });
          _snack(ok == true ? '导出好了' : '没保存');
        } catch (e) {
          _snack('导出没成：${_err(e)}');
        }
      });

  /// 一步导入：选文件 → 预览 → 导入。角色包、完整/旧版备份、
  /// 旧角色/人设/记忆、纯文本人设/记忆都走这一条。
  Future<void> _restore() =>
      _run('restore', () => ImportExportUi.importFromFile(context));

  Widget _row(String key, IconData icon, String title, String subtitle,
          VoidCallback onTap,
          {bool divider = false}) =>
      XiListRow(
        leading: TideIconCircle(child: Icon(icon, size: XiIconSize.sm)),
        title: tr(title),
        subtitle: tr(subtitle),
        divider: divider,
        showChevron: _busy != key,
        trailing: _busy == key
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2))
            : null,
        onTap: _busy.isEmpty ? onTap : null,
      );

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final characterName = CharacterStore.I.profile.name;
    return XiAuroraBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
            title: Text('备份与恢复',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              XiSectionTitle(tr('导出备份'),
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 8)),
              XiGroupCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  _row(
                      'character',
                      Icons.person_outline_rounded,
                      '导出当前角色包',
                      '人设、记忆、头像和声音打包带走，不含钥匙和密码（当前：$characterName）',
                      _exportCharacter,
                      divider: true),
                  _row('full', Icons.cloud_upload_outlined, '完整备份（不含钥匙）',
                      '全部角色、本机记忆、设置、引擎记忆和动态；聊天只留档', _fullBackup,
                      divider: true),
                  _row('chat', Icons.download_outlined, '只备份聊天记录',
                      '导出成 JSON 文件，存在自己选的位置', _backupChat,
                      divider: true),
                  _row('html', Icons.language_rounded, '导出成网页（HTML）',
                      '能直接用浏览器打开看', _exportHtml),
                ]),
              ),
              XiSectionTitle(tr('恢复'),
                  padding: const EdgeInsets.fromLTRB(4, 18, 4, 8)),
              XiGroupCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _row('restore', Icons.file_download_outlined,
                    '导入 / 从备份恢复', '选文件先预览，角色包、旧备份、旧人设/记忆都能导', _restore),
              ),
              const SizedBox(height: 14),
              XiGroupCard(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const TideIconCircle(
                        child: Icon(Icons.verified_user_outlined,
                            size: XiIconSize.sm)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '恢复是合并：不删现在的内容，权限开关不会跟着打开。备份不含钥匙、密码本和账号凭据。',
                        style: TextStyle(
                            fontSize: XiType.bodySmall,
                            height: 1.55,
                            color: xi.muted),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
