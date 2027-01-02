import 'tr_text.dart';
import '../api/engine_status.dart';
import '../api/key_status.dart';
import '../pages/model_page.dart';
import '../theme/tokens.dart';
import 'tide.dart';

/// 钥匙没连上的常驻提醒：只要钥匙没填好就一直在，
/// 点一下直达填钥匙。填好后自动消失，不用用户关。
/// 引擎和钥匙分开写：引擎连上了就明说连上了，差的只是钥匙。
class KeyReminderBanner extends StatefulWidget {
  const KeyReminderBanner({super.key});
  @override
  State<KeyReminderBanner> createState() => _KeyReminderBannerState();
}

class _KeyReminderBannerState extends State<KeyReminderBanner> {
  // 顶部横幅可以收起：收成一条小胶囊不占地方，点胶囊再展开；
  // 钥匙状态变了（填好/新失败）自动展开，不藏新情况。
  bool _collapsed = false;
  String _collapsedFor = '';
  @override
  void initState() {
    super.initState();
    EngineStatus.I.addListener(_onEngine);
    KeyStatus.I.refresh();
  }

  void _onEngine() {
    // 引擎连上后 KeyStatus 自己会同步待同步钥匙并通知刷新；
    // 这里再兜底确认一次（并发合并，不会重复同步）。
    if (EngineStatus.I.isConnected) KeyStatus.I.refresh();
  }

  @override
  void dispose() {
    EngineStatus.I.removeListener(_onEngine);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return AnimatedBuilder(
      animation: Listenable.merge([KeyStatus.I, EngineStatus.I]),
      builder: (_, __) {
        if (!KeyStatus.I.needsReminder) return const SizedBox.shrink();
        final reminder = KeyStatus.I.reminderText;
        if (_collapsed && _collapsedFor == reminder) {
          return Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _collapsed = false),
              child: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: xi.soft,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: xi.line, width: 0.7),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.key_outlined,
                      size: 13, color: XiBrand.warning),
                  const SizedBox(width: 5),
                  Text('钥匙还没连上 · 展开',
                      style: TextStyle(fontSize: 11, color: xi.muted)),
                ]),
              ),
            ),
          );
        }
        return TideCard(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const ModelPage()))
              .then((_) => KeyStatus.I.refresh()),
          child: Row(children: [
            const Icon(Icons.key_outlined, size: 18, color: XiBrand.warning),
            const SizedBox(width: 10),
            Expanded(
                child: Text(KeyStatus.I.reminderText,
                    style: TextStyle(fontSize: 12, color: xi.text))),
            const SizedBox(width: 8),
            // 待同步且引擎连着：右边是可点的「重试同步」，不用先
            // 跳去模型页再保存一遍；其余情况整卡点击去填钥匙。
            if (KeyStatus.I.state == KeyState.pendingSync &&
                EngineStatus.I.isConnected)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: KeyStatus.I.syncing
                    ? null
                    : () => KeyStatus.I.refresh(manual: true),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(KeyStatus.I.syncing ? '同步中…' : '重试同步',
                      style: TextStyle(
                          fontSize: 12,
                          color: xi.primary,
                          fontWeight: FontWeight.w600)),
                ),
              )
            else
              Text('去填钥匙',
                  style: TextStyle(
                      fontSize: 12,
                      color: xi.primary,
                      fontWeight: FontWeight.w600)),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() {
                _collapsed = true;
                _collapsedFor = reminder;
              }),
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.keyboard_arrow_up_rounded,
                    size: 18, color: xi.muted),
              ),
            ),
          ]),
        );
      },
    );
  }
}
