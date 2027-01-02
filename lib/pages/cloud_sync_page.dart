import '../widgets/tr_text.dart';
import '../design/xicore_design.dart';
import '../api/secure_config_error.dart';
import '../sync/cloud_sync.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';

/// 可选云同步：本地优先，用户自备 WebDAV 网盘，手动上传/下载，
/// 不会自动同步。不开开关不联网；同步不含钥匙，恢复是合并。
class CloudSyncPage extends StatefulWidget {
  final CloudSyncConfig? initial;
  const CloudSyncPage({super.key, this.initial});

  @override
  State<CloudSyncPage> createState() => _CloudSyncPageState();
}

class _CloudSyncPageState extends State<CloudSyncPage> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _folder = TextEditingController(text: 'XiCore');
  bool _enabled = false;
  bool _busy = false;
  bool _loaded = false;
  DateTime? _lastSyncAt;
  String _lastDirection = '';
  String _lastSyncFingerprint = '';
  bool _dirty = false;
  String _saveError = '';

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    if (init != null) {
      _apply(init);
      _loaded = true;
    } else {
      CloudSyncStore.load().then((c) {
        if (mounted) {
          setState(() {
            _apply(c);
            _loaded = true;
          });
        }
      }, onError: (Object e) {
        // 加密配置读坏明说，不静默显示成没填过网盘；重新填保存可恢复
        if (mounted) {
          setState(() => _loaded = true);
          _say(e is SecureConfigException ? e.message : '云同步设置读不出来，再试一次');
        }
      });
    }
  }

  void _apply(CloudSyncConfig c) {
    _enabled = c.enabled;
    _url.text = c.url;
    _user.text = c.username;
    _pass.text = c.password;
    _folder.text = c.folder;
    _lastSyncAt = c.lastSyncAt;
    _lastDirection = c.lastDirection;
    _lastSyncFingerprint = c.lastSyncFingerprint;
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    _folder.dispose();
    super.dispose();
  }

  CloudSyncConfig _config() => CloudSyncConfig(
        enabled: _enabled,
        url: _url.text,
        username: _user.text,
        password: _pass.text,
        folder: _folder.text,
        lastSyncAt: _lastSyncAt,
        lastDirection: _lastDirection,
        lastSyncFingerprint: _lastSyncFingerprint,
      );

  void _say(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  /// 保存并回读验落盘，对不上明说没存上
  Future<bool> _saveVerified(CloudSyncConfig c) async {
    try {
      await CloudSyncStore.save(c);
      final back = await CloudSyncStore.load();
      final ok = back.enabled == c.enabled &&
          back.url == c.url &&
          back.username == c.username &&
          back.password == c.password &&
          back.folder == c.folder &&
          back.lastDirection == c.lastDirection &&
          back.lastSyncFingerprint == c.lastSyncFingerprint &&
          back.lastSyncAt?.toUtc() == c.lastSyncAt?.toUtc();
      if (ok && mounted) setState(() => _dirty = false);
      if (!ok) _saveError = '没存上，读回来对不上，再试一次';
      return ok;
    } on SecureConfigException catch (e) {
      _saveError = e.message;
      return false;
    } catch (_) {
      _saveError = '没存上，再试一次';
      return false;
    }
  }

  Future<void> _saveSettings() async {
    if (!_loaded) {
      _say('设置还没读完，先等一下再保存');
      return;
    }
    final c = _config();
    if (c.enabled) {
      final problems = c.validate();
      if (problems.isNotEmpty) {
        _say(problems.join('；'));
        return;
      }
    }
    if (await _saveVerified(c)) {
      _say('设置保存好了');
    } else {
      _say(_saveError.isEmpty ? '没存上，再试一次' : _saveError);
    }
  }

  Future<CloudSyncConfig?> _ready() async {
    if (!_enabled) {
      _say('先打开上面的开关，关着不会联网');
      return null;
    }
    final c = _config();
    final problems = c.validate();
    if (problems.isNotEmpty) {
      _say(problems.join('；'));
      return null;
    }
    if (!await _saveVerified(c)) {
      _say(_saveError.isEmpty ? '设置没存上，先别同步，再试一次' : _saveError);
      return null;
    }
    return c;
  }

  Future<void> _run(Future<void> Function(CloudSyncConfig) fn) async {
    if (_busy) return;
    final c = await _ready();
    if (c == null) return;
    setState(() => _busy = true);
    try {
      await fn(c);
      if (mounted) {
        setState(() {
          _lastSyncAt = c.lastSyncAt;
          _lastDirection = c.lastDirection;
          _lastSyncFingerprint = c.lastSyncFingerprint;
        });
      }
    } on CloudSyncException catch (e) {
      _say(e.message);
    } catch (_) {
      _say('没成，再试一次');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() => _run((c) async {
        await WebDavClient(c).testConnection();
        _say('连得上，这个网盘能用');
      });

  Future<void> _upload({bool force = false}) async {
    if (_busy) return;
    final c = await _ready();
    if (c == null) return;
    setState(() => _busy = true);
    try {
      final msg = await cloudUpload(c, force: force);
      if (mounted) {
        setState(() {
          _lastSyncAt = c.lastSyncAt;
          _lastDirection = c.lastDirection;
          _lastSyncFingerprint = c.lastSyncFingerprint;
        });
      }
      _say(msg);
    } on CloudConflictException catch (e) {
      if (!mounted) return;
      final at = e.remoteAt?.toLocal();
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => XiDialog(
          title: const Text('云端那份和上次同步的不一样'),
          content: Text(
              '${at == null ? '云端那份' : '${at.month}月${at.day}日 ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')} 那份'}备份${e.contentChanged ? '内容和你上次同步的那份对不上' : '比上次同步新'}，可能是另一台设备传的。直接覆盖会把它换掉，那台设备上的改动就没了。建议先下载恢复看看，再决定。'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('算了')),
            TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('不管了，就覆盖')),
          ],
        ),
      );
      if (mounted) setState(() => _busy = false);
      if (ok == true) await _upload(force: true);
      return;
    } on CloudSyncException catch (e) {
      _say(e.message);
    } catch (_) {
      _say('同步没成，再试一次');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _download() => _run((c) async {
        final backup = await WebDavClient(c).downloadBackup();
        if (backup == null) {
          _say('网盘里还没有 XiCore 备份，先上传一次');
          return;
        }
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (_) => XiDialog(
            title: const Text('从网盘恢复？'),
            content: Text(cloudBackupSummary(backup) +
                (cloudRemoteConflicts(c, backup)
                    ? '\n\n注意：云端这份和你上次同步的不一样，可能是另一台设备传的。恢复是合并，不会删掉你现在的东西。'
                    : '')),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('算了')),
              TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('就恢复')),
            ],
          ),
        );
        if (ok != true) return;
        _say(await cloudDownloadRestore(c, backup));
      });

  /// 成品图行式字段：左标签、右值、底细线；密码仍隐藏显示。
  Widget _field(String label, TextEditingController ctl,
      {String? hint, bool obscure = false}) {
    final xi = context.xi;
    return Container(
      constraints: BoxConstraints(minHeight: context.xiMode.rowMinHeight),
      decoration: BoxDecoration(
        border: Border(
            bottom:
                BorderSide(color: xi.line.withValues(alpha: 0.7), width: 0.7)),
      ),
      child: Row(children: [
        SizedBox(
          width: 108,
          child: Text(tr(label),
              style: TextStyle(fontSize: XiType.bodySmall, color: xi.muted)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: ctl,
            onChanged: (_) {
              if (!_dirty) setState(() => _dirty = true);
            },
            obscureText: obscure,
            autocorrect: false,
            enableSuggestions: false,
            style: TextStyle(fontSize: XiType.body, color: xi.text),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: xi.muted, fontSize: XiType.label),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
        ),
      ]),
    );
  }

  String get _lastLabel {
    final at = _lastSyncAt?.toLocal();
    if (at == null) return '还没同步过';
    final dir = _lastDirection == 'download' ? '下载恢复' : '上传';
    return '上次$dir：${at.month}月${at.day}日 '
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return XiAuroraBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
            title: Text('云同步（可选）',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              XiHeroCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      TideIconCircle(
                          child: Icon(Icons.cloud_outlined,
                              size: XiIconSize.sm, color: xi.primary)),
                      const SizedBox(width: XiSpace.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('用你自己的网盘同步',
                                style: TextStyle(
                                    fontSize: XiType.body,
                                    fontWeight: FontWeight.w600,
                                    color: xi.text)),
                            Text('数据先存本机；手动上传下载，不会自动同步',
                                style: TextStyle(
                                    fontSize: XiType.caption, color: xi.muted)),
                          ],
                        ),
                      ),
                      XiSwitch(
                        value: _enabled,
                        onChanged: _loaded
                            ? (v) async {
                                final old = _enabled;
                                setState(() => _enabled = v);
                                if (await _saveVerified(_config())) {
                                  _say(v ? '开了，填好网盘后点上传才会同步' : '关了，只存本机，不联网');
                                } else {
                                  if (mounted) {
                                    setState(() => _enabled = old);
                                  }
                                  _say('没存上，开关还是原来的，再试一次');
                                }
                              }
                            : null,
                      ),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color:
                                  _lastSyncAt == null ? xi.muted : XiC.mint)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_lastLabel,
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
                      ),
                      if (_dirty) XiStatusPill(tr('改了还没保存'), tone: XiTone.warn),
                    ]),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              XiGroupCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('你的网盘（WebDAV）',
                        style: TextStyle(
                            fontSize: XiType.body,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                    const SizedBox(height: 4),
                    Text(
                        '坚果云、Nextcloud 这类都行，在网盘设置里找 WebDAV 地址；'
                        '有些网盘要用单独的应用密码。账号密码只存本机加密区，不进备份。',
                        style: TextStyle(
                            fontSize: XiType.caption,
                            height: 1.5,
                            color: xi.muted)),
                    const SizedBox(height: 14),
                    _field('网盘地址', _url, hint: 'https://…'),
                    _field('账号', _user),
                    _field('密码 / 应用密码', _pass, obscure: true),
                    _field('文件夹名', _folder, hint: 'XiCore'),
                    if (_dirty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text('改了还没保存，点保存设置或直接测试/同步时会自动保存',
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
                      ),
                    Row(children: [
                      Expanded(
                        child: XiSecondaryButton(
                          label: tr('保存设置'),
                          expand: true,
                          onTap: (_busy || !_loaded) ? null : _saveSettings,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: XiSecondaryButton(
                          label: tr(_busy ? '连着呢…' : '测试连接'),
                          expand: true,
                          onTap: (_busy || !_enabled) ? null : _test,
                        ),
                      ),
                    ]),
                    if (!_enabled)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text('开关关着不会联网测试，先打开开关',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              XiGroupCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('同步什么',
                        style: TextStyle(
                            fontSize: XiType.body,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                    const SizedBox(height: 4),
                    Text(
                        '全部角色、人设、本机记忆、设置，引擎连上时还有引擎记忆和动态。'
                        '不含模型钥匙、密码本和账号凭据；聊天记录不自动导入。'
                        '备份文件本身没加密，别传到不放心的网盘。',
                        style: TextStyle(
                            fontSize: XiType.caption,
                            height: 1.5,
                            color: xi.muted)),
                    const SizedBox(height: 14),
                    Row(children: [
                      Expanded(
                        child: XiPrimaryButton(
                          label: tr(_busy ? '同步中…' : '上传到网盘'),
                          expand: true,
                          onTap: (_busy || !_enabled) ? null : () => _upload(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: XiSecondaryButton(
                          label: tr('从网盘恢复'),
                          expand: true,
                          onTap: (_busy || !_enabled) ? null : _download,
                        ),
                      ),
                    ]),
                    if (!_enabled)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text('先打开上面的开关，点上传/恢复才会同步',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: XiType.caption, color: xi.muted)),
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
