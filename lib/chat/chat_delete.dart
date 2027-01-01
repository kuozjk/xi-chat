import 'dart:io';

import '../api/engine_status.dart';
import '../api/xi_api.dart';
import '../audio/xi_notify.dart';
import '../character/character.dart';
import '../widgets/glass.dart';
import '../widgets/tr_text.dart';
import '../xi_paths.dart';
import 'session_cache.dart';

/// 删除聊天一次的结果：哪一步成了、哪一步没成，界面照实说，不笼统报成功。
class ChatDeleteResult {
  /// 本机已删（墓碑+待删队列落盘验过、引用已清）。false = 根本没删成。
  final bool localOk;

  /// 引擎已确认删掉。false 且 [queued] = 还在待删队列，连上自动补删。
  final bool engineOk;
  final bool queued;

  /// 删的是当前聊天时切过去的聊天；没有可切的为空串。
  final String fallbackSessionId;

  /// 给用户看的一句话：成功/排队/哪一步失败都说清。
  final String message;

  const ChatDeleteResult({
    required this.localOk,
    required this.engineOk,
    required this.queued,
    required this.fallbackSessionId,
    required this.message,
  });
}

/// 删除聊天：列表长按/菜单、聊天内菜单共用这一条路，状态只认这里。
///
/// 顺序（离线也能删、连上不复活）：
/// 1. 本机先记墓碑+待删队列并验落盘（[SessionCache.markDeleted]）；
///    没存上就停下报错，别的引用一概不动。
/// 2. 清引用：角色会话列表/当前聊天（切到最近的另一个，没有就置空）、
///    这个聊天的未读、它的草稿。角色和记忆不动。
/// 3. 引擎在线就立刻删并验确认，清待删队列；删的是引擎绑定/当前聊天时
///    把绑定切到切过去的那个聊天。离线或引擎这步失败：留在待删队列，
///    [flushPending] 在连上后补删；墓碑保证期间刷新/重启都不复活。
class ChatDelete {
  static bool _flushing = false;

  /// 删前确认：说清只删这个聊天的记录，角色和记忆不删。
  static Future<bool> confirm(BuildContext context, {String title = ''}) async {
    final name = title.trim();
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.delete_outline_rounded,
        danger: true,
        title: const Text('删掉这个聊天？'),
        content: Text(name.isEmpty
            ? '只删这个聊天的记录，删后在 XiCore 里找不回来。\n角色和记忆不会删，还能继续聊。'
            : '「$name」\n\n只删这个聊天的记录，删后在 XiCore 里找不回来。\n角色和记忆不会删，还能继续聊。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉')),
        ],
      ),
    );
    return ok == true;
  }

  static Future<ChatDeleteResult> delete({
    required String characterId,
    required String sessionId,
    List<String> orderedSessionIds = const [],
  }) async {
    if (sessionId.isEmpty) {
      return const ChatDeleteResult(
        localOk: false,
        engineOk: false,
        queued: false,
        fallbackSessionId: '',
        message: '没删成：还没确认这是哪个聊天',
      );
    }
    final profile = CharacterStore.I.profile;
    final wasActive = profile.activeSessionId == sessionId;
    final fallback =
        await _pickFallback(characterId, sessionId, orderedSessionIds);

    // 1) 本机墓碑+待删队列，验落盘才继续。
    if (!await SessionCache.markDeleted(characterId, sessionId)) {
      return const ChatDeleteResult(
        localOk: false,
        engineOk: false,
        queued: false,
        fallbackSessionId: '',
        message: '没删成：本机删除记录没存上，再试一次',
      );
    }

    // 2) 清引用：当前聊天切到 fallback（没有就置空）、未读清零、草稿删掉。
    final refsOk = await CharacterStore.I
        .forgetSession(sessionId, fallbackSessionId: fallback);
    await XiNotify.clearUnread(sessionId);
    if (XiNotify.openChatId == sessionId) XiNotify.chatPageClosed(sessionId);
    try {
      final draft = XiPaths.file('chat_draft_$sessionId.txt');
      if (await draft.exists()) await draft.delete();
    } catch (_) {}
    final refNote = refsOk ? '' : '（本机引用没清干净，重启后会自动对齐）';

    // 3) 引擎：在线立刻删，离线/失败留待删队列。
    if (!XiApi.I.loggedIn || EngineStatus.I.isOffline) {
      return ChatDeleteResult(
        localOk: true,
        engineOk: false,
        queued: true,
        fallbackSessionId: wasActive ? fallback : '',
        message: '已在本机删掉，连上引擎后会自动同步删除，不会再冒出来$refNote',
      );
    }
    try {
      await XiApi.I.deleteSession(sessionId, characterId: characterId);
    } catch (e) {
      return ChatDeleteResult(
        localOk: true,
        engineOk: false,
        queued: true,
        fallbackSessionId: wasActive ? fallback : '',
        message:
            '已在本机删掉，引擎那份还没删成（${_engineFailReason(e)}），连上后会自动补删，不会再冒出来$refNote',
      );
    }
    final cleared =
        await SessionCache.clearPendingDelete(characterId, sessionId);
    // 引擎绑定可能正指着删掉的聊天：切到现在该聊的那个（删当前切
    // fallback，删别的切回当前），不留空绑定让它自己乱认领。
    final desired = CharacterStore.I.profile.id == characterId
        ? CharacterStore.I.profile.activeSessionId
        : '';
    var switchNote = '';
    if (desired.isNotEmpty && !SessionCache.isDeleted(desired)) {
      try {
        await XiApi.I.setSession(desired, characterId: characterId);
      } catch (_) {
        switchNote = '，切到下一个聊天没成，点开时会自动切';
      }
    }
    return ChatDeleteResult(
      localOk: true,
      engineOk: true,
      queued: !cleared,
      fallbackSessionId: wasActive ? fallback : '',
      message: cleared
          ? '已删掉这个聊天$switchNote$refNote'
          : '已删掉这个聊天，待删记录没清干净，连上后会自动对齐$switchNote$refNote',
    );
  }

  /// 连上引擎后补删待删队列（全部角色）。删成的清队列，删不成的留着
  /// 下次再补；墓碑一直在，补删前刷新也不会复活。返回这次补删成的条数。
  static Future<int> flushPending() async {
    if (_flushing || !XiApi.I.loggedIn || EngineStatus.I.isOffline) return 0;
    final pending = await SessionCache.allPendingDeletes();
    if (pending.isEmpty) return 0;
    _flushing = true;
    var done = 0;
    var touchedCurrent = false;
    try {
      for (final entry in pending.entries) {
        for (final sessionId in entry.value) {
          try {
            await XiApi.I.deleteSession(sessionId, characterId: entry.key);
            if (await SessionCache.clearPendingDelete(entry.key, sessionId)) {
              done++;
            }
            if (entry.key == CharacterStore.I.profile.id) {
              touchedCurrent = true;
            }
          } catch (_) {
            // 这条没补成：留在队列里，下次连上再补，不堵后面的。
          }
        }
      }
      // 补删可能把引擎绑定清掉了：切回当前角色现在该聊的聊天。
      final active = CharacterStore.I.profile.activeSessionId;
      if (touchedCurrent &&
          active.isNotEmpty &&
          !SessionCache.isDeleted(active)) {
        try {
          await XiApi.I
              .setSession(active, characterId: CharacterStore.I.profile.id);
        } catch (_) {}
      }
    } finally {
      _flushing = false;
    }
    return done;
  }

  /// 删当前聊天后切到哪个：优先列表顺序（最近的在前），再本机缓存顺序，
  /// 最后角色会话列表的最近一个；已删的和它自己不算。
  static Future<String> _pickFallback(String characterId, String sessionId,
      List<String> orderedSessionIds) async {
    final owned = CharacterStore.I.profile.id == characterId
        ? CharacterStore.I.profile.sessionIds.toSet()
        : <String>{};
    bool usable(String id) =>
        id.isNotEmpty &&
        id != sessionId &&
        !SessionCache.isDeleted(id) &&
        (owned.isEmpty || owned.contains(id));
    for (final id in orderedSessionIds) {
      if (usable(id)) return id;
    }
    for (final item in await SessionCache.load(characterId)) {
      final id = (item['sessionId'] ?? '').toString();
      if (usable(id)) return id;
    }
    for (final id in owned.toList().reversed) {
      if (usable(id)) return id;
    }
    return '';
  }

  static String _engineFailReason(Object e) {
    if (e is XiApiException) {
      if (e.statusCode == 404) return '当前引擎还没有删除接口，升级运行环境后会自动补删';
      return e.message;
    }
    return '引擎没回话';
  }

  /// 草稿文件也算这个聊天的本机记录（测试与清理共用路径口径）。
  static File draftFile(String sessionId) =>
      XiPaths.file('chat_draft_$sessionId.txt');
}
