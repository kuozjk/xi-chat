import 'dart:math' show sin;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';
import '../audio/xi_audio.dart';
import '../audio/xi_notify.dart';
import '../api/xi_api.dart';
import '../api/xi_auto_login.dart';
import '../api/engine_status.dart';
import '../chat/chat_delete.dart';
import '../chat/message_split.dart';
import '../chat/model_error.dart';
import '../chat/context_status.dart';
import '../chat/chat_extras.dart';
import '../chat/file_kind.dart';
import '../chat/session_cache.dart';
import '../chat/voice_approval.dart';
import '../character/character.dart';
import '../character/character_switch.dart';
import 'characters_page.dart' show CharacterAvatar;
import '../picker/xi_picker.dart';
import 'permission_page.dart';
import 'voice_call_page.dart';
import 'model_page.dart';
import 'engine_page.dart';
import 'favorites_page.dart';
import 'browser_page.dart';
import 'media_gen_page.dart';
import '../theme/app_prefs.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/tide_markdown.dart';
import '../widgets/glass.dart';
import '../design/xicore_design.dart';
import '../chat/camera_capture.dart';
import '../widgets/prefs_save.dart';
import '../widgets/foreground_poll.dart';
import '../widgets/media_attachments.dart';
import '../xi_paths.dart';

/// 聊天内搜索的匹配口径：只搜消息文字本身，不分大小写。
bool chatMessageMatches(String text, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return false;
  return text.toLowerCase().contains(q);
}

/// 工具步骤卡的真实状态文案：有步骤失败/没跑完时绝不写「已完成」。
({String title, String sub, bool hasFailure, int done, int failed, int pending})
    toolStepsSummary(List<Map<String, dynamic>> steps,
        {required bool active, String currentLabel = ''}) {
  final total = steps.length;
  var done = 0;
  var failed = 0;
  for (final s in steps) {
    if (s['done'] == true) {
      done++;
      if (s['ok'] == false) failed++;
    }
  }
  final pending = total - done;
  if (active) {
    return (
      title: '正在帮你处理',
      sub: done >= total
          ? '正在收尾…'
          : '第 ${done + 1}/$total 步${currentLabel.isEmpty ? '' : ' · $currentLabel'}',
      hasFailure: failed > 0,
      done: done,
      failed: failed,
      pending: pending,
    );
  }
  if (failed > 0 && pending > 0) {
    return (
      title: '处理停下了',
      sub: '共 $total 步 · ${done - failed} 步成功 · $failed 步没成 · $pending 步没跑完',
      hasFailure: true,
      done: done,
      failed: failed,
      pending: pending,
    );
  }
  if (failed > 0) {
    return (
      title: '处理完了，有 $failed 步没成',
      sub: '共 $total 步 · ${done - failed} 步成功 · $failed 步没成',
      hasFailure: true,
      done: done,
      failed: failed,
      pending: pending,
    );
  }
  if (pending > 0) {
    return (
      title: '处理停下了',
      sub: '共 $total 步 · $done 步完成 · $pending 步没跑完',
      hasFailure: false,
      done: done,
      failed: failed,
      pending: pending,
    );
  }
  return (
    title: '处理完了',
    sub: '共 $total 步 · 已完成',
    hasFailure: false,
    done: done,
    failed: failed,
    pending: pending,
  );
}

/// 工具名说人话（步骤卡、审批卡共用同一套叫法）。
String workToolLabel(String name) {
  final n = name.toLowerCase();
  if (n.contains('bash') || n.contains('shell') || n.contains('exec')) {
    return '想帮你跑个命令';
  }
  if (n.contains('write') || n.contains('edit') || n.contains('patch')) {
    return '想帮你改个文件';
  }
  if (n.contains('read')) return '想看看文件';
  if (n.contains('search') || n.contains('grep') || n.contains('glob')) {
    return '想帮你找点东西';
  }
  if (n.contains('fetch') || n.contains('web') || n.contains('browse')) {
    return '想上网查点东西';
  }
  if (n.contains('phone')) return '想动一下你的手机';
  return '想帮你做点事';
}

/// 一步的人话名字：优先用它自己写的说明，没有就按工具类型说。
final _descRe = RegExp(r'description=([^=]+?)(?=\s[a-zA-Z]+=|$)');
final _cmdRe = RegExp(r'command=([^=]+?)(?=\s[a-zA-Z]+=|$)');

String workStepLabel(Map<String, dynamic> s) {
  final arg = (s['arg'] ?? '').toString();
  final m = arg.contains('description=') ? _descRe.firstMatch(arg) : null;
  if (m != null) {
    final d = m.group(1)!.trim();
    if (d.isNotEmpty) return d.length > 30 ? '${d.substring(0, 30)}…' : d;
  }
  return workToolLabel((s['name'] ?? '').toString());
}

bool _mostlyEnglish(String s) {
  // 手工数 code unit，不编译/跑正则：步骤卡每步每帧都问一次
  var letters = 0;
  var han = 0;
  for (final c in s.codeUnits) {
    if ((c >= 65 && c <= 90) || (c >= 97 && c <= 122)) {
      letters++;
    } else if (c >= 0x4e00 && c <= 0x9fff) {
      han++;
    }
  }
  return letters >= 4 && letters > han * 2;
}

/// 按所选语言显示步骤名：中文模式不露英文工具说明，换成人话；
/// 英文模式保留原文说明。审批卡/进度卡共用。
String localizedWorkStepLabel(Map<String, dynamic> s, {String? language}) {
  final lang = language ?? AppPrefs.I.language;
  final label = workStepLabel(s);
  if (lang == 'en' || !_mostlyEnglish(label)) return label;
  final arg = (s['arg'] ?? '').toString().toLowerCase();
  if (arg.contains('voice') || arg.contains('audio')) return '想听听这条语音';
  if (arg.contains('ls ') || arg.contains('list')) return '想看看文件在不在';
  return workToolLabel((s['name'] ?? '').toString());
}

/// 步骤结果摘要按语言显示：已知英文报错翻成人话，其余英文在中文模式不直露。
String localizedStepSummary(String summary, {String? language}) {
  final lang = language ?? AppPrefs.I.language;
  final s = summary.trim();
  if (s.isEmpty || lang == 'en' || !_mostlyEnglish(s)) return s;
  final low = s.toLowerCase();
  if (low.contains('sandbox')) return '这一步被拦下了，没做成';
  if (low.contains('aborted') || low.contains('cancel')) return '这一步停下了';
  if (low.contains('permission') || low.contains('denied'))
    return '没有权限，这一步没做成';
  if (low.contains('not found') || low.contains('no such')) return '没找到要用的东西';
  if (low.contains('timeout') || low.contains('timed out'))
    return '等太久了，这一步没做成';
  return '这一步没做成';
}

/// 审批原因按语言显示（中文模式不露英文原文）。
String localizedApprovalReason(String reason, {String? language}) {
  final lang = language ?? AppPrefs.I.language;
  final s = reason.trim();
  if (s.isEmpty || lang == 'en' || !_mostlyEnglish(s)) return s;
  return '需要你点头才能继续';
}

/// 语音气泡只显示人话，不露文件名/存档说明（历史消息也一样）。
final _voiceTagRe = RegExp(r'\[语音消息[^\]]*\]');
final _voiceFileRe = RegExp(r'voice-[A-Za-z0-9._-]+\.(?:wav|m4a|mp3|webm)');
final _mdLinkStripRe = RegExp(r'!?\[[^\]]*\]\([^)\s]+\)');
final _wsRunRe = RegExp(r'\s+');

String displayChatText(String text) {
  // 正则静态编译：每条气泡每次重建都调用，别现编译。
  var t = stripHiddenTimeMarkers(text);
  if (!t.contains('语音消息') && !t.contains('voice-')) {
    return t.trim();
  }
  t = t.replaceAll(_voiceTagRe, '');
  t = t.replaceAll(_voiceFileRe, '');
  return t.trim();
}

/// 做东西的四个阶段（阶段卡顶部一排，当前阶段高亮、走过的打勾）。
const workStages = ['想办法', '动手做', '等你点头', '收尾'];

/// 当前在第几阶段：0 想办法 / 1 动手做 / 2 等你点头 / 3 收尾。
int workStageIndex({
  required bool active,
  required int stepCount,
  required bool waitingApproval,
}) {
  if (waitingApproval) return 2;
  if (!active) return 3;
  return stepCount == 0 ? 0 : 1;
}

/// 进度卡折叠时只露最新几步（进行中和完成态都一样，不刷屏）。
const toolStepsCollapsedCount = 3;

/// 折叠时藏起来的步数：展开或总步数不超过上限时为 0。
int toolStepsHiddenCount(int total, {required bool expanded}) =>
    expanded || total <= toolStepsCollapsedCount
        ? 0
        : total - toolStepsCollapsedCount;

/// 聊天里做东西的统一阶段卡：一张卡看全进度——
/// 阶段（想办法→动手做→等你点头→收尾）、进度条、每一步做没做成、
/// 需要点头的审批嵌在卡里，完成/失败/停下都如实写，不假报。
/// 步骤多时只露最新 3 步，点「前面还有 N 步」展开全部、再点收起；
/// 点卡片头部看全部过程（详情弹层）。
class ToolStepsCard extends StatefulWidget {
  final List<Map<String, dynamic>> steps;
  final bool active;
  final String currentLabel;
  final VoidCallback? onTap;

  /// 有审批等着点头时为 true（阶段停在「等你点头」）。
  final bool waitingApproval;

  /// 这一轮真的等过点头（没等过就不给「等你点头」打勾，不假报）。
  final bool hadApproval;

  /// 审批区（允许/不许按钮），嵌在卡里，不再另起一张卡。
  final Widget? approvalChild;

  /// 这一轮整体失败（模型没回复成功等），如实标红，不写完成。
  final bool turnFailed;
  final String failedHint;

  /// 两条线：停主任务只留进度卡里的小停止，不挡聊天发送。
  final VoidCallback? onStop;
  final bool stopping;

  /// 干活线排队：同时只跑一个，新任务按顺序排队，干完自动下一个。
  final List<Map<String, dynamic>> queuedTasks;
  final VoidCallback? onQueueTask;
  final ValueChanged<Map<String, dynamic>>? onCancelQueued;

  const ToolStepsCard({
    super.key,
    required this.steps,
    required this.active,
    this.onTap,
    this.currentLabel = '',
    this.waitingApproval = false,
    this.hadApproval = false,
    this.approvalChild,
    this.turnFailed = false,
    this.failedHint = '',
    this.onStop,
    this.stopping = false,
    this.queuedTasks = const [],
    this.onQueueTask,
    this.onCancelQueued,
  });

  @override
  State<ToolStepsCard> createState() => _ToolStepsCardState();
}

class _ToolStepsCardState extends State<ToolStepsCard> {
  bool _expanded = false;

  @override
  void didUpdateWidget(ToolStepsCard old) {
    super.didUpdateWidget(old);
    // 这一轮刚做完：自动收回最新 3 步，完成态不刷屏
    // （想看全部再点开）。新一轮开始（active 变 true）也从折叠起。
    if (old.active != widget.active) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final steps = widget.steps;
    final active = widget.active;
    final currentLabel = widget.currentLabel;
    final onTap = widget.onTap;
    final waitingApproval = widget.waitingApproval;
    final hadApproval = widget.hadApproval;
    final approvalChild = widget.approvalChild;
    final turnFailed = widget.turnFailed;
    final failedHint = widget.failedHint;
    final xi = context.xi;
    final s =
        toolStepsSummary(steps, active: active, currentLabel: currentLabel);
    final stopped = !active && (s.failed > 0 || s.pending > 0);
    final failed = turnFailed && !active;
    final stage = workStageIndex(
        active: active,
        stepCount: steps.length,
        waitingApproval: waitingApproval);
    final title = waitingApproval
        ? '等你点头再继续'
        : failed
            ? '这一步没成'
            : (active && steps.isEmpty)
                ? '正在想办法'
                : s.title;
    final sub = waitingApproval
        ? '点完头就接着做，不点就停在这里'
        : failed
            ? (failedHint.isNotEmpty ? failedHint : '可以重试，或换个说法再试')
            : (active && steps.isEmpty)
                ? '想好就开始动手，进度都在这张卡里'
                : s.sub;
    final headColor = (stopped || failed)
        ? xi.danger
        : waitingApproval
            ? XiBrand.warningSoft
            : xi.primary;
    // 步骤多时只露最新 3 步（进行中、完成态都一样），
    // 前面的折起来，点「前面还有 N 步」展开全部。
    final hidden = toolStepsHiddenCount(steps.length, expanded: _expanded);
    final shown = hidden > 0 ? steps.sublist(hidden) : steps;
    var currentIdx = -1;
    for (var i = 0; i < steps.length; i++) {
      if (steps[i]['done'] != true) {
        currentIdx = i;
        break;
      }
    }

    Widget stageChip(int i) {
      final isNow = i == stage && (active || waitingApproval);
      final isPast = i < stage || (!active && !waitingApproval && i == 3);
      final doneStage = (i < stage && (i != 2 || hadApproval)) ||
          (i == 3 && !active && !waitingApproval && !failed && s.pending == 0);
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: isNow ? xi.primary : xi.soft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (doneStage && !isNow)
                Icon(Icons.check_rounded, size: 11, color: xi.primary),
              if (doneStage && !isNow) const SizedBox(width: 2),
              Flexible(
                child: Text(workStages[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: isNow ? FontWeight.w700 : FontWeight.w500,
                        color: isNow
                            ? xi.onMine
                            : (isPast ? xi.primary : xi.muted))),
              ),
            ],
          ),
        ),
      );
    }

    Widget stepRow(int idx) {
      final step = steps[idx];
      final done = step['done'] == true;
      final ok = step['ok'] != false;
      final isCurrent = idx == currentIdx && active && !waitingApproval;
      final summary = localizedStepSummary((step['summary'] ?? '').toString());
      final state = done
          ? (ok ? '完成' : '没成')
          : isCurrent
              ? '正在做'
              : waitingApproval && idx == currentIdx
                  ? '等你点头'
                  : active
                      ? '等着'
                      : '没跑完';
      return Padding(
        padding: const EdgeInsets.only(top: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: isCurrent
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: xi.primary))
                  : Icon(
                      done
                          ? (ok
                              ? Icons.check_circle_rounded
                              : Icons.cancel_rounded)
                          : Icons.radio_button_unchecked_rounded,
                      size: 15,
                      color: done ? (ok ? xi.primary : xi.danger) : xi.muted),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(localizedWorkStepLabel(step),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              isCurrent ? FontWeight.w600 : FontWeight.w400,
                          color: xi.text)),
                  if (summary.isNotEmpty)
                    Text(summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: xi.muted)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(state,
                style: TextStyle(
                    fontSize: 10,
                    color: done && !ok
                        ? xi.danger
                        : isCurrent
                            ? xi.primary
                            : xi.muted)),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TideCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (active && !waitingApproval)
                        SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.4, color: xi.primary))
                      else
                        Icon(
                            waitingApproval
                                ? Icons.front_hand_outlined
                                : (stopped || failed)
                                    ? Icons.error_outline_rounded
                                    : Icons.check_circle_rounded,
                            size: 18,
                            color: headColor),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: xi.text)),
                            Text(sub,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    TextStyle(fontSize: 11, color: xi.muted)),
                          ],
                        ),
                      ),
                      if (steps.isNotEmpty)
                        TideCapsuleTag('${s.done}/${steps.length}'),
                      if ((active || waitingApproval) &&
                          widget.onStop != null) ...[
                        const SizedBox(width: 6),
                        Semantics(
                          button: true,
                          enabled: !widget.stopping,
                          label: widget.stopping ? '正在停下主任务' : '停止主任务',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.stopping ? null : widget.onStop,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 32),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: xi.danger.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                    color: xi.danger.withValues(alpha: 0.45)),
                              ),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.stop_rounded,
                                        size: 14, color: xi.danger),
                                    const SizedBox(width: 3),
                                    Text(widget.stopping ? '停下中' : '停止',
                                        style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: xi.danger)),
                                  ]),
                            ),
                          ),
                        ),
                      ],
                      if (steps.isNotEmpty)
                        Icon(Icons.chevron_right_rounded,
                            size: 20, color: xi.muted),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (var i = 0; i < workStages.length; i++) ...[
                        if (i > 0) const SizedBox(width: 5),
                        stageChip(i),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: steps.isEmpty
                          ? (active ? null : 0)
                          : s.done / steps.length,
                      minHeight: 5,
                      backgroundColor: xi.soft,
                      color: (stopped || failed) ? xi.danger : xi.primary,
                    ),
                  ),
                ],
              ),
            ),
            if (hidden > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  button: true,
                  label: '前面还有 $hidden 步，点开看全部，共 ${steps.length} 步',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _expanded = true),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.expand_more_rounded,
                            size: 15, color: xi.primary),
                        const SizedBox(width: 2),
                        Text('前面还有 $hidden 步，点开看全部（共 ${steps.length} 步）',
                            style: TextStyle(fontSize: 11, color: xi.primary)),
                      ],
                    ),
                  ),
                ),
              ),
            for (var i = 0; i < shown.length; i++) stepRow(hidden + i),
            if (_expanded && steps.length > toolStepsCollapsedCount)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  button: true,
                  label: '收起，只看最新 $toolStepsCollapsedCount 步',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _expanded = false),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.expand_less_rounded,
                            size: 15, color: xi.primary),
                        const SizedBox(width: 2),
                        Text('收起，只看最新 $toolStepsCollapsedCount 步',
                            style: TextStyle(fontSize: 11, color: xi.primary)),
                      ],
                    ),
                  ),
                ),
              ),
            if (widget.queuedTasks.isNotEmpty ||
                widget.onQueueTask != null) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: xi.line),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 15, color: xi.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                        widget.queuedTasks.isEmpty
                            ? '干活线同时只跑一个任务'
                            : '排队中 ${widget.queuedTasks.length} 个任务，干完自动下一个',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: xi.text)),
                  ),
                  if (widget.onQueueTask != null)
                    Semantics(
                      button: true,
                      label: '排一个新任务',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onQueueTask,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 32),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: xi.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: xi.primary.withValues(alpha: 0.4)),
                          ),
                          child: Text('排新任务',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: xi.primary)),
                        ),
                      ),
                    ),
                ],
              ),
              for (var i = 0; i < widget.queuedTasks.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.hourglass_top_rounded,
                          size: 14, color: xi.muted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                stripHiddenTimeMarkers((widget.queuedTasks[i]
                                                    ['text'] ??
                                                '')
                                            .toString())
                                        .trim()
                                        .isEmpty
                                    ? '（图片/文件任务）'
                                    : stripHiddenTimeMarkers(widget
                                            .queuedTasks[i]['text']
                                            .toString())
                                        .trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: xi.text)),
                            Text(
                                '排队中第 ${i + 1} 个 · 前面 ${i + 1} 个（1 个正在做${i == 0 ? '' : ' + $i 个排队'}）',
                                style:
                                    TextStyle(fontSize: 10, color: xi.muted)),
                          ],
                        ),
                      ),
                      if (widget.onCancelQueued != null)
                        Semantics(
                          button: true,
                          label: '取消排队任务 ${i + 1}',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                widget.onCancelQueued!(widget.queuedTasks[i]),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 4),
                              child: Text('取消排队',
                                  style: TextStyle(
                                      fontSize: 11, color: xi.danger)),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
            if (approvalChild != null) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: xi.line),
              const SizedBox(height: 12),
              approvalChild,
            ],
          ],
        ),
      ),
    );
  }
}

/// 统一阶段卡的别名（新代码用这个名字，旧测试仍用 ToolStepsCard）。
typedef WorkProgressCard = ToolStepsCard;

/// 聊天里能直接预览的文本类文件（其余类型明确说明不能预览、只能下载）。
bool isPreviewableTextFile(String name, String mime) {
  final m = mime.toLowerCase();
  if (m.startsWith('text/') ||
      m == 'application/json' ||
      m == 'application/xml' ||
      m == 'application/x-yaml') {
    return true;
  }
  final n = name.toLowerCase();
  const exts = [
    '.txt',
    '.md',
    '.markdown',
    '.json',
    '.csv',
    '.tsv',
    '.log',
    '.xml',
    '.yaml',
    '.yml',
    '.html',
    '.htm',
    '.ini',
    '.toml',
  ];
  return exts.any(n.endsWith);
}

String fileSizeLabel(dynamic v) {
  final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
  if (n == null || n <= 0) return '';
  if (n < 1024) return '${n.toInt()} B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// 普通文件气泡点开后的页面：文本可预览，任何有附件编号的文件可下载到手机；
/// 不能预览/不能下载时把原因写明，不点开没反应。
class ChatFilePreviewPage extends StatefulWidget {
  final Map<String, dynamic> attachment;
  final Future<List<int>> Function(String id)? loader;
  final Future<bool> Function(String name, String mime, List<int> bytes)? saver;

  /// 测试注入：APK 安装 / 用其他应用打开（正常走原生通道）。
  final Future<void> Function(String name, List<int> bytes)? installer;
  final Future<void> Function(String name, String mime, List<int> bytes)?
      externalOpener;
  const ChatFilePreviewPage(
      {super.key,
      required this.attachment,
      this.loader,
      this.saver,
      this.installer,
      this.externalOpener});

  @override
  State<ChatFilePreviewPage> createState() => _ChatFilePreviewPageState();
}

class _ChatFilePreviewPageState extends State<ChatFilePreviewPage> {
  List<int>? _bytes;
  String? _error;
  bool _loading = false;
  bool _saving = false;
  bool _acting = false;

  String get _id => (widget.attachment['id'] ?? '').toString();
  String get _name => (widget.attachment['name'] ?? '文件').toString();
  String get _mime => effectiveMime(_name,
      (widget.attachment['mime'] ?? 'application/octet-stream').toString());
  bool get _previewable => isPreviewableTextFile(_name, _mime);
  bool get _isApk => isApkFile(_name, _mime);
  bool get _canOpenExternal => !_isApk && isExternallyOpenable(_name, _mime);
  String get _size => fileSizeLabel(widget.attachment['size'] ??
      widget.attachment['bytes'] ??
      widget.attachment['fileSize']);

  @override
  void initState() {
    super.initState();
    if (_previewable && _id.isNotEmpty) _load();
  }

  Future<List<int>> _fetch() => (widget.loader ?? XiApi.I.attachmentBytes)(_id);

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final b = await _fetch();
      if (mounted) {
        setState(() {
          _bytes = b;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '连不上引擎或文件不在了，稍后再试';
        });
      }
    }
  }

  Future<void> _download() async {
    if (_id.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final bytes = _bytes ?? await _fetch();
      final ok = widget.saver != null
          ? await widget.saver!(_name, _mime, bytes)
          : await XiAudio.saveBytes(_name, _mime, base64Encode(bytes));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? '存好了：$_name' : '没存下来，再试一次')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('下载没成，稍后再试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 把附件字节落到应用私有目录，返回真路径给原生安装/打开用。
  Future<String> _stageLocal(List<int> bytes) async {
    final f = XiPaths.file('open/${safeLocalFileName(_name)}');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// APK 点安装：先强确认（未知来源风险），再接已有原生 installApk 通道。
  Future<void> _installApk() async {
    if (_id.isEmpty || _acting) return;
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.warning_amber_rounded,
        danger: true,
        title: const Text('安装这个应用？'),
        content: Text(
            '「$_name」是聊天里发来的安装包，不是应用商店下载的。装上后它能在手机上运行，只装你信得过的来源；系统可能还会让你先允许「安装未知应用」。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认安装')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _acting = true);
    try {
      final bytes = _bytes ?? await _fetch();
      if (widget.installer != null) {
        await widget.installer!(_name, bytes);
      } else {
        final path = await _stageLocal(bytes);
        await const MethodChannel('xi/audio')
            .invokeMethod('installApk', {'path': path});
      }
      _snack('已打开系统安装器，按提示装就行');
    } on PlatformException catch (e) {
      _snack(e.message ?? '要先允许「安装未知应用」，再回来点安装');
    } catch (_) {
      _snack('没打开安装器，可以先下载到手机再点开装');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  /// PDF/Office 等用其他应用打开：落盘后走原生 openFile 通道
  /// （ACTION_VIEW + FileProvider + 读权限授予）；原生还没接时如实说，
  /// 不假装打开了，下载入口一直在。
  Future<void> _openExternal() async {
    if (_id.isEmpty || _acting) return;
    setState(() => _acting = true);
    try {
      final bytes = _bytes ?? await _fetch();
      if (widget.externalOpener != null) {
        await widget.externalOpener!(_name, _mime, bytes);
      } else {
        final path = await _stageLocal(bytes);
        await const MethodChannel('xi/audio')
            .invokeMethod('openFile', {'path': path, 'mime': _mime});
      }
    } on MissingPluginException {
      _snack('这个版本还不能直接用其他应用打开，先下载到手机再打开');
    } on PlatformException catch (e) {
      _snack(e.message ?? '没找到能打开它的应用，可以先下载到手机');
    } catch (_) {
      _snack('没打开成，可以先下载到手机再打开');
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    Widget body;
    if (_id.isEmpty) {
      body = _notice(xi, Icons.link_off_rounded, '这个文件太旧了，现在打不开，也下载不了。');
    } else if (!_previewable) {
      body = _notice(
          xi,
          _isApk ? Icons.android_rounded : Icons.insert_drive_file_outlined,
          _isApk
              ? '这是安装包，点下面就能安装；不放心就先别装。'
              : _canOpenExternal
                  ? '这个文件没法在应用里直接看，点下面用其他应用打开，或下载到手机。'
                  : '这个文件没法直接看，点下面下载到手机就能打开。');
    } else if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _notice(xi, Icons.error_outline_rounded, '打开没成：$_error'),
          TextButton(onPressed: _load, child: const Text('重试')),
        ],
      );
    } else {
      var text = utf8.decode(_bytes ?? const [], allowMalformed: true);
      final truncated = text.length > 100000;
      if (truncated) text = text.substring(0, 100000);
      body = SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(text,
                style: TextStyle(fontSize: 13, height: 1.5, color: xi.text)),
            if (truncated)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('文件太长，只预览了前一部分；下载可看全文。',
                    style: TextStyle(fontSize: 11, color: xi.muted)),
              ),
          ],
        ),
      );
    }
    return GlassRoot(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontSize: 16, color: xi.text)),
              if (_size.isNotEmpty)
                Text(_size,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(fontSize: 11, color: xi.muted)),
            ],
          ),
        ),
        body: body,
        bottomNavigationBar: _id.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(children: [
                    if (_isApk) ...[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _acting ? null : _installApk,
                          icon: const Icon(Icons.install_mobile_rounded,
                              size: 18),
                          label: Text(_acting ? '准备中…' : '安装这个应用'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ] else if (_canOpenExternal) ...[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _acting ? null : _openExternal,
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: Text(_acting ? '打开中…' : '用其他应用打开'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: (_isApk || _canOpenExternal)
                          ? OutlinedButton.icon(
                              onPressed: _saving ? null : _download,
                              icon:
                                  const Icon(Icons.download_rounded, size: 18),
                              label: Text(_saving ? '下载中…' : '下载到手机'),
                            )
                          : FilledButton.icon(
                              onPressed: _saving ? null : _download,
                              icon:
                                  const Icon(Icons.download_rounded, size: 18),
                              label: Text(_saving ? '下载中…' : '下载到手机'),
                            ),
                    ),
                  ]),
                ),
              ),
      ),
    );
  }

  Widget _notice(XiPalette xi, IconData icon, String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: xi.muted),
            const SizedBox(height: 12),
            Text(_name,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w600, color: xi.text)),
            const SizedBox(height: 8),
            Text(text,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, height: 1.45, color: xi.muted)),
          ],
        ),
      ),
    );
  }
}

class ChatPage extends StatefulWidget {
  /// 预填输入框（不自动发送）：如语音页「让角色帮我调」带过来的引导话。
  final String initialDraft;
  const ChatPage({super.key, this.initialDraft = ''});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _pinController = TextEditingController();
  final List<_Msg> _msgs = [];
  final Map<String, List<String>> _parts = {};
  final Map<String, int> _shown = {};
  final Set<String> _revealing = {};
  int _revealActive = 0;
  // 正在流式生成的回复 id：分条开时整段扣住不显示，落盘后逐段发；
  // 落盘/历史里的 id 可能和流式 id 不一样，靠这个集合对账不重发。
  final Set<String> _liveIds = {};
  final _scroll = ScrollController();
  bool _showJump = false;
  bool _nearBottom = true;
  bool _everLoaded = false;
  StreamSubscription<Map<String, dynamic>>? _sub;
  String _status = 'idle';
  final List<Map<String, dynamic>> _steps = [];
  final List<Map<String, dynamic>> _approvals = [];
  final List<Map<String, dynamic>> _pendingAtts = [];
  List<Map<String, dynamic>> _queue = [];
  Timer? _draftTimer;
  String _sessionId = '';
  bool _draftReady = false;
  bool _recording = false;
  String _speechPartial = '';
  // 输入栏语音模式（按住说话）/ 录音秒数 / 上滑取消
  bool _voiceMode = false;
  int _recordSec = 0;
  Timer? _recordTimer;
  double? _recordStartY;
  bool _recordCancelArmed = false;
  final _inputFocus = FocusNode();
  Timer? _speechTimer;
  bool _resumed = true;
  bool _autoAllow = false;
  bool _planActive = false;
  bool _planNative = false;
  bool _planPending = false;
  bool _patBusy = false;
  String? _failedUserText;
  String _failedTitle = '';
  String _failedHint = '';
  String _failedAction = '去检查模型';
  bool _turnFailed = false;
  bool _hadApproval = false;
  Map<String, dynamic>? _goal;
  bool _goalAvailable = true;
  bool _goalBusy = false;
  bool _hasMore = false;
  bool _loadingOlder = false;
  int? _olderBefore;
  final Set<String> _approvalSeen = {};
  // 正在提交的审批 id：按钮置灰防连点，提交完/失败才放开，卡不假死。
  final Set<String> _approvalAnswering = {};
  final Set<String> _approvalAnnounced = {};
  final Set<String> _blindReadIds = {};
  final Set<String> _voiceStripDone = {};
  final Set<String> _transcriptOpen = {};
  // 音色提议卡状态：key=消息id+音色ID，值=已保存/已不用/保存中
  final Map<String, String> _voiceProposalState = {};
  _Msg? _quote;
  String? _perm;
  bool _offline = false;
  // 顶部状态条（权限/心情/放行/目标/方案）可收起成一条，腾地方看聊天；
  // 离线/记录没加载全这类要紧的横幅不收，照常显示。
  bool _topBarsCollapsed = false;
  String? _patNotice;
  Timer? _patTimer;
  Timer? _liveTimer;
  // 审批轮询兜底：SSE 事件丢了/没连上时，正在处理期间每 2 秒拉一次
  // 待审批，卡不会因为实时通道问题永远不出现。
  Timer? _approvalTimer;
  Map<String, dynamic>? _pendingLive;
  // 角色隔离：本页绑定的角色/会话代次。切角色或重连时 +1，
  // 旧代次的异步结果（切会话、拉历史、事件）一律丢弃，不串话。
  String _boundCharacterId = '';
  int _sessionGen = 0;
  bool _sessionReady = false;
  bool _sessionBlocked = false;
  bool _sessionRetrying = false;
  // 历史加载状态和空聊天分开：拉失败/还在拉都不能装成「没聊过」。
  bool _historyLoading = false;
  bool _historyLoadFailed = false;
  String _historyLoadError = '';
  bool _needPin = false;
  bool _engineWaiting = false;
  ForegroundPoller? _engineRetry;
  bool _busy = false;
  // 正在上传的附件名：上传期间输入框上方明说，不让用户以为没反应。
  String? _uploadingName;
  bool _stopping = false;
  // 两条线并行聊天：副会话任务表 + 轮询。主任务停不停都不碰它。
  final Map<String, Map<String, dynamic>> _parallelJobs = {};
  Timer? _parallelTimer;
  bool _parallelPolling = false;
  bool _parallelRestoring = false;
  String _parallelRestoredFor = '';
  // 纯思考阶段本来不占屏出进度卡；一旦并行聊天发出，就把带小停止
  // 的进度卡钉住，直到主任务结束，避免停任务入口消失。
  bool _taskCardLatched = false;
  // 聊天内搜索定位：命中的气泡描边高亮几秒，key 只挂在每条消息最后一行。
  String? _highlightId;
  Timer? _highlightTimer;
  final Map<String, GlobalKey> _msgKeys = {};
  bool _retrying = false;
  Map<String, String>? _mood;
  // 离线排队/未读定位
  bool _flushingOutbox = false;
  // 流畅性缓存/合并（见各使用处注释）：气泡 widget、干活卡 widget、
  // 历史重拉合并、审批拉取合并、跟随滚动合并、引擎胶囊状态快照。
  final Map<String, _CachedBubble> _bubbleCache = {};
  Widget? _cachedStepsCard;
  String _cachedStepsCardKey = '';
  bool _reloadInFlight = false;
  bool _reloadDirty = false;
  bool _approvalsInFlight = false;
  bool _approvalsDirty = false;
  bool _followScheduled = false;
  bool _followSoonScheduled = false;
  String _engineCapsuleKey = '';
  String? _firstUnreadId;
  int _firstUnreadCount = 0;
  bool _unreadCaptured = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _controller.addListener(_onDraftChanged);
    if (widget.initialDraft.isNotEmpty) {
      _controller.text = widget.initialDraft;
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
    }
    // 目标状态走事件刷新（status/hello 时拉），不再 3 秒轮询
    // 未读按聊天计：进聊天不清总数，会话解析出来后只清这个聊天的
    // （见 _start 里的 setOpenChat），别的聊天未读保留。
    XiNotify.chatPageOpened();
    XiNotify.loadUnread();
    _boundCharacterId = CharacterStore.I.profile.id;
    CharacterStore.I.addListener(_onCharacterChanged);
    EngineStatus.I.addListener(_onEngineStatus);
    _restoreDraft();
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed && _sessionId.isNotEmpty) {
      // 回到前台正看着这个聊天，后台期间攒的未读一并清掉。
      XiNotify.setOpenChat(_sessionId);
    }
    if (!_resumed && _draftReady) {
      _draftTimer?.cancel();
      try {
        XiPaths.writeVerified(_draftName, _controller.text);
      } catch (_) {}
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final d = _scroll.position.maxScrollExtent - _scroll.offset;
    _nearBottom = d < 80;
    if (_nearBottom && _firstUnreadId != null && mounted) {
      setState(() {
        _firstUnreadId = null;
        _firstUnreadCount = 0;
      });
    }
    final show = d > 140;
    if (show != _showJump && mounted) setState(() => _showJump = show);
    // 滑到顶部时才自动加载更早的消息
    if (_scroll.offset <= 40 &&
        _hasMore &&
        !_loadingOlder &&
        _olderBefore != null) {
      _loadOlder();
    }
  }

  void _toBottom({bool animate = true}) {
    if (!_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    if (animate) {
      _scroll.animateTo(target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _followSoon() {
    // 干活时工具事件一串串来：合并成一次跟随，别每个事件都排一帧+一个定时器
    if (_followSoonScheduled) return;
    _followSoonScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _followSoonScheduled = false;
        return;
      }
      _toBottom(animate: false);
      Future<void>.delayed(const Duration(milliseconds: 150), () {
        _followSoonScheduled = false;
        if (mounted) _toBottom(animate: false);
      });
    });
  }

  void _maybeFollow() {
    if (_followScheduled) return;
    _followScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      if (!_everLoaded) {
        _everLoaded = true;
        _toBottom(animate: false);
      } else if (_nearBottom) {
        // 流式每 80ms 一帧：以前每帧重启 240ms 滚动动画，画面一直
        // 在追赶、发飘。贴底跟随直接跳到位（点「最新」按钮仍是动画）。
        _toBottom(animate: false);
      }
    });
  }

  void _onEngineStatus() {
    // 引擎状态通知很频繁（检查/心跳），胶囊文案没变就不整页重建
    final key =
        '${EngineStatus.I.isOffline}|${EngineStatus.I.isConnected}|${EngineStatus.I.isChecking}';
    if (mounted && key != _engineCapsuleKey) {
      _engineCapsuleKey = key;
      setState(() {});
    }
    if (EngineStatus.I.isConnected) _flushOutbox();
  }

  /// 离线排队自动发：连上引擎且会话就绪时，把本会话排队的消息按序发出去；
  /// 发失败留队（不丢），下次连上再试。requestId 不变，防重复。
  Future<void> _flushOutbox() async {
    if (_flushingOutbox || !_sessionReady || _sessionBlocked) return;
    if (_sessionId.isEmpty) return;
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    final items = OutboxStore.forSession(_sessionId);
    if (items.isEmpty) return;
    _flushingOutbox = true;
    try {
      for (final item in items) {
        // 切角色后停发：旧会话排队的消息不能发进新角色会话，留队等切回
        if (!_isCurrentSession(gen, characterId) || !_sessionReady) break;
        try {
          await CharacterStore.I.applyToEngine(
              query: (item['text'] ?? '').toString(), skipIfUnchanged: true);
          if (!_isCurrentSession(gen, characterId) || !_sessionReady) break;
          await XiApi.I.send((item['text'] ?? '').toString(),
              attachments: _atts(item['attachments']),
              quote: item['quote'] is Map
                  ? Map<String, dynamic>.from(item['quote'] as Map)
                  : null,
              tokenMode: AppPrefs.I.tokenMode,
              requestId: (item['id'] ?? '').toString());
          OutboxStore.remove((item['id'] ?? '').toString());
          if (mounted) {
            setState(() => _msgs.removeWhere((m) => m.id == item['localId']));
          }
        } catch (_) {
          OutboxStore.bumpTries((item['id'] ?? '').toString());
          break; // 还没连稳，剩下的留队，不逐条撞
        }
      }
      if (_isCurrentSession(gen, characterId)) {
        await _reload();
        await _loadQueue();
      }
    } finally {
      _flushingOutbox = false;
    }
  }

  @override
  void dispose() {
    CharacterStore.I.removeListener(_onCharacterChanged);
    EngineStatus.I.removeListener(_onEngineStatus);
    XiNotify.chatPageClosed(_sessionId);
    WidgetsBinding.instance.removeObserver(this);
    _patTimer?.cancel();
    _highlightTimer?.cancel();
    _liveTimer?.cancel();
    _approvalTimer?.cancel();
    _parallelTimer?.cancel();
    _draftTimer?.cancel();
    _engineRetry?.dispose();
    if (_draftReady) {
      try {
        XiPaths.writeVerified(_draftName, _controller.text);
      } catch (_) {}
    }
    _recordTimer?.cancel();
    _inputFocus.dispose();
    _controller.removeListener(_onDraftChanged);
    XiAudio.stop();
    _sub?.cancel();
    _scroll.dispose();
    _controller.dispose();
    _pinController.dispose();
    super.dispose();
  }

  String get _draftName => _sessionId.isEmpty
      ? 'chat_draft_default.txt'
      : 'chat_draft_$_sessionId.txt';

  Future<void> _restoreDraft() async {
    if (!_draftReady) return;
    try {
      final f = XiPaths.file(_draftName);
      if (await f.exists()) {
        final t = await f.readAsString();
        if (mounted && t.isNotEmpty && _controller.text.isEmpty) {
          _controller.text = t;
        }
      }
    } catch (_) {}
  }

  void _onDraftChanged() {
    // 发送键可用态由输入栏自己的 ValueListenableBuilder 跟，
    // 这里不整页 setState（打字不重建消息列表）。
    if (!_draftReady) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () {
      try {
        XiPaths.writeVerified(_draftName, _controller.text);
      } catch (_) {}
    });
  }

  Future<void> _loadQueue() async {
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.queue();
      // 切角色后旧角色的队列不能残留到新角色画面
      if (!_isCurrentSession(gen, characterId)) return;
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      // 没变不重建：一轮结束/状态事件会反复拉队列，以前每次整页重建
      if (jsonEncode(items) == jsonEncode(_queue)) return;
      setState(() => _queue = items);
    } catch (_) {}
  }

  Future<void> _queueAction(Map<String, dynamic> q, String action) async {
    final itemId = (q['itemId'] ?? '').toString();
    try {
      await XiApi.I.queueAction(itemId, action);
      if (action == 'remove' && mounted) {
        // 撤回要撤干净：本地那条待发气泡一起撤、正在播的停掉，
        // 不然撤回的语音在画面上还能点开听。
        XiAudio.stop();
        setState(() {
          var idx = _msgs.indexWhere((m) => m.id == itemId);
          if (idx < 0) {
            final qText =
                stripHiddenTimeMarkers((q['text'] ?? '').toString()).trim();
            if (qText.isEmpty || qText.contains('[语音消息')) {
              idx = _msgs.lastIndexWhere((m) =>
                  m.pending &&
                  m.attachments.any((a) => attachmentKind(a) == 'voice'));
            }
          }
          if (idx >= 0) {
            final removed = _msgs.removeAt(idx);
            _parts.remove(removed.id);
            _shown.remove(removed.id);
            _transcriptOpen.remove(removed.id);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没弄成：${_humanErr(e)}')));
      }
    }
    await _loadQueue();
  }

  Widget _queueBar() {
    final xi = context.xi;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: xi.soft,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: Theme.of(context).brightness == Brightness.dark
                ? XiBrand.glassBorder
                : XiBrand.glassFillLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('干活线排队中 ${_queue.length} 个，干完自动下一个；聊天不受影响',
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: xi.muted)),
          for (var i = 0; i < _queue.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 14, color: xi.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                        stripHiddenTimeMarkers(
                                    (_queue[i]['text'] ?? '').toString())
                                .trim()
                                .isEmpty
                            ? '（图片/文件）'
                            : stripHiddenTimeMarkers(
                                    _queue[i]['text'].toString())
                                .trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: xi.text)),
                  ),
                  Text('第 ${i + 1} 个 · 前面 ${i + 1} 个',
                      style: TextStyle(fontSize: 10, color: xi.muted)),
                  GestureDetector(
                    onTap: () => _queueAction(_queue[i], 'remove'),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text('取消排队',
                          style: TextStyle(fontSize: 11, color: xi.danger)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 干活线排新任务：当前任务不停，聊天线照常；新任务进引擎
  /// 主会话队列按顺序等，当前干完自动接续。
  Future<void> _queueNewTaskDialog() async {
    final ctl = TextEditingController();
    final ok = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        title: const Text('排一个新任务'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('干活线同时只跑一个。当前任务干完会自动做这个；排队期间聊天照常，排错了也能取消。',
                style:
                    TextStyle(fontSize: 12, height: 1.45, color: ctx.xi.muted)),
            const SizedBox(height: 10),
            TextField(
              controller: ctl,
              autofocus: true,
              maxLines: 3,
              decoration:
                  const InputDecoration(hintText: '接下来要做什么？比如：把讲义再整理成一页速查卡'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('排队')),
        ],
      ),
    );
    final text = ctl.text.trim();
    // 弹窗退出动画还会 rebuild 输入框，延迟释放避免 controller 已销毁。
    Future.delayed(const Duration(milliseconds: 600), ctl.dispose);
    if (ok != true || text.isEmpty || !mounted) return;
    if (_sessionBlocked || !_sessionReady) {
      _sessionBlockedHint();
      return;
    }
    try {
      await CharacterStore.I.applyToEngine(query: text, skipIfUnchanged: true);
      await XiApi.I.send(text,
          steer: false,
          tokenMode: AppPrefs.I.tokenMode,
          requestId:
              'task-${DateTime.now().microsecondsSinceEpoch}-${_queue.length}');
      await _loadQueue();
      _syncApprovalPolling();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_queue.isEmpty
                ? '已排上，当前任务干完自动做'
                : '已排队：排队中第 ${_queue.length} 个，前面 ${_queue.length} 个')));
      }
    } catch (e) {
      if (mounted) {
        final fe = classifyModelError('$e');
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('没排上：${fe.title}。当前任务和聊天都不受影响')));
      }
    }
  }

  Future<void> _loadGoal() async {
    if (!XiApi.I.loggedIn) return;
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.goalGet();
      if (!_isCurrentSession(gen, characterId)) return;
      final g = j['goal'];
      final goal = g is Map ? Map<String, dynamic>.from(g) : null;
      if (_goalAvailable == (j['available'] != false) &&
          jsonEncode(goal) == jsonEncode(_goal)) {
        return;
      }
      setState(() {
        _goalAvailable = j['available'] != false;
        _goal = goal;
      });
    } catch (_) {
      // 拉不到就如实标不可用，菜单里置灰说明，不让用户填完才失败
      if (_isCurrentSession(gen, characterId)) {
        setState(() => _goalAvailable = false);
      }
    }
  }

  Future<void> _goalAction(String action,
      {Map<String, dynamic> extra = const {}}) async {
    if (_goal == null && action != 'create') return;
    setState(() => _goalBusy = true);
    try {
      final j = await XiApi.I.goalAction({
        'action': action,
        if (_goal != null) 'id': _goal!['id'] ?? '',
        if (_goal != null) 'revision': _goal!['revision'] ?? 0,
        ...extra,
      });
      if (!mounted) return;
      final g = j['goal'];
      setState(() {
        _goalAvailable = j['available'] != false;
        _goal = g is Map ? Map<String, dynamic>.from(g) : null;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_humanErr(e))));
      }
      await _loadGoal();
    } finally {
      if (mounted) setState(() => _goalBusy = false);
    }
  }

  Future<void> _goalDialog() async {
    if (!_goalAvailable && _goal == null) {
      await showGlassDialog<void>(
        context: context,
        builder: (ctx) => XiDialog(
          title: const Text('自动目标还用不了'),
          content: const Text('当前这台引擎版本还不支持自动目标，升级自带运行环境后就能用。现在聊天不受影响。'),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('知道了')),
          ],
        ),
      );
      return;
    }
    final g = _goal;
    if (g == null) {
      final ctl = TextEditingController();
      int rounds = 20;
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setS) => XiDialog(
            title: const Text('设一个自动目标'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('我会自己一轮轮往下做到完成，你随时能暂停、继续或改目标。',
                    style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
                const SizedBox(height: 8),
                TextField(
                  controller: ctl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                      hintText: '要做什么？比如：把语音页剩余功能做完并检查一遍'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('最多自动跑',
                        style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
                    const SizedBox(width: 6),
                    DropdownButton<int>(
                      value: rounds,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                            value: 10,
                            child:
                                Text('10 轮', style: TextStyle(fontSize: 12))),
                        DropdownMenuItem(
                            value: 20,
                            child:
                                Text('20 轮', style: TextStyle(fontSize: 12))),
                        DropdownMenuItem(
                            value: 50,
                            child:
                                Text('50 轮', style: TextStyle(fontSize: 12))),
                        DropdownMenuItem(
                            value: 100,
                            child:
                                Text('100 轮', style: TextStyle(fontSize: 12))),
                      ],
                      onChanged: (v) => setS(() => rounds = v ?? 20),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('算了')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('开始')),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final text = ctl.text.trim();
      if (text.isEmpty) return;
      await _goalAction('create',
          extra: {'objective': text, 'maxGoalRounds': rounds});
      return;
    }
    final ctl = TextEditingController(text: (g['objective'] ?? '').toString());
    final phase = (g['phase'] ?? '').toString();
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => XiDialog(
        title: const Text('自动目标'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: '目标内容'),
            ),
            const SizedBox(height: 8),
            Text(
                '第 ${g['roundsStarted'] ?? 0}/${g['maxGoalRounds'] ?? 0} 轮 · 状态：${_goalPhaseLabel(phase)}',
                style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                await _goalAction('edit',
                    extra: {'objective': ctl.text.trim()});
              },
              child: const Text('保存修改')),
          FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                    ctx, MaterialPageRoute(builder: (_) => const ModelPage()));
              },
              child: const Text('换模型')),
        ],
      ),
    );
  }

  Future<void> _compactDialog() async {
    bool busy = false;
    String status = '';
    Map<String, dynamic>? st;
    try {
      st = await XiApi.I.compactStatus(force: true);
    } catch (_) {
      st = null;
    }
    if (!mounted) return;
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => XiDialog(
          title: const Text('上下文与压缩'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContextStatusView(status: st),
                const SizedBox(height: 8),
                Text('自动压缩档位（发送前超阈值先压，失败照常发）：',
                    style: TextStyle(fontSize: 12, color: ctx.xi.muted)),
                const SizedBox(height: 6),
                TokenModeChips(
                  value: AppPrefs.I.tokenMode,
                  onChanged: (mode) async {
                    await savePrefOrTell(
                        ctx,
                        () => applyTokenMode(mode,
                            syncEngine: (m) async => XiApi.I.setTokenMode(m)),
                        what: '自动压缩档位');
                    try {
                      final fresh = await XiApi.I.compactStatus(force: true);
                      setS(() => st = fresh);
                    } catch (_) {
                      setS(() {});
                    }
                  },
                ),
                const SizedBox(height: 6),
                Text('想让角色牢牢记住的事，直接说“记住：……”或去记忆页手动加一条。',
                    style: TextStyle(
                        fontSize: 12, height: 1.4, color: ctx.xi.muted)),
                if (status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(status,
                        style: TextStyle(fontSize: 12, color: ctx.xi.primary)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx),
                child: const Text('关')),
            if (st?['available'] == true)
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setS(() {
                          busy = true;
                          status = '';
                        });
                        try {
                          final j = await XiApi.I.compact();
                          final msg = (j['message'] ?? '好了').toString();
                          setS(() {
                            busy = false;
                            status = msg;
                            st = j;
                          });
                          await _reload();
                        } catch (e) {
                          setS(() {
                            busy = false;
                            status = _humanErr(e);
                          });
                        }
                      },
                child: Text(busy ? '压缩中…' : '立即压缩上下文'),
              ),
          ],
        ),
      ),
    );
  }

  String _goalPhaseLabel(String phase) {
    if (phase == 'active') return '进行中（自己接着做）';
    if (phase == 'paused') return '已暂停';
    if (phase == 'blocked') return '被卡住了';
    if (phase == 'complete') return '已完成';
    return '状态还没确认';
  }

  Widget _goalBar() {
    final g = _goal;
    if (g == null) return const SizedBox.shrink();
    final xi = context.xi;
    final phase = (g['phase'] ?? '').toString();
    final active = phase == 'active';
    final objective = (g['objective'] ?? '').toString();
    final rounds = '${g['roundsStarted'] ?? 0}/${g['maxGoalRounds'] ?? 0} 轮';
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 2),
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      decoration: BoxDecoration(
        color: xi.soft,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: Theme.of(context).brightness == Brightness.dark
                ? XiBrand.glassBorder
                : XiBrand.glassFillLight),
      ),
      child: Row(
        children: [
          Icon(Icons.flag_rounded,
              size: 18, color: active ? xi.primary : xi.muted),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: _goalDialog,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(objective,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: xi.text)),
                  Text('自动目标 · ${_goalPhaseLabel(phase)} · $rounds',
                      style: TextStyle(fontSize: 10, color: xi.muted)),
                ],
              ),
            ),
          ),
          if (active)
            IconButton(
              tooltip: '暂停',
              visualDensity: VisualDensity.compact,
              onPressed: _goalBusy ? null : () => _goalAction('pause'),
              icon:
                  Icon(Icons.pause_circle_outline, size: 22, color: xi.primary),
            )
          else if (phase == 'paused' || phase == 'blocked')
            IconButton(
              tooltip: '继续',
              visualDensity: VisualDensity.compact,
              onPressed: _goalBusy ? null : () => _goalAction('resume'),
              icon:
                  Icon(Icons.play_circle_outline, size: 22, color: xi.primary),
            ),
          PopupMenuButton<String>(
            tooltip: '目标操作',
            // 点目标条本身就是看/改，菜单不再重复，只留完成/清除。
            onSelected: (v) {
              if (v == 'complete') _goalAction('complete');
              if (v == 'clear') _goalAction('clear');
            },
            itemBuilder: (_) => [
              xiPopupMenuItem(
                  value: 'complete',
                  icon: Icons.check_circle_outline_rounded,
                  label: '标记完成'),
              xiPopupMenuItem(
                  value: 'clear',
                  icon: Icons.delete_outline_rounded,
                  label: '清除目标',
                  danger: true),
            ],
          ),
        ],
      ),
    );
  }

  bool _isCurrentSession(int gen, String characterId) =>
      mounted &&
      gen == _sessionGen &&
      characterId == _boundCharacterId &&
      CharacterStore.I.profile.id == characterId;

  /// 角色在聊天页打开期间被切走：立刻清掉旧角色画面并按新角色重连，
  /// 旧代次在途的切会话/历史/事件结果会被代次守卫丢弃。
  void _onCharacterChanged() {
    if (!mounted) return;
    final id = CharacterStore.I.profile.id;
    if (id == _boundCharacterId) return;
    // 草稿先按旧会话落盘，再清画面，避免串到新角色输入框
    _draftTimer?.cancel();
    if (_draftReady) {
      try {
        XiPaths.writeVerified(_draftName, _controller.text);
      } catch (_) {}
    }
    _sessionGen++;
    _boundCharacterId = id;
    // 旧聊天的「正在看」标记作废，新会话解析出来再 setOpenChat。
    XiNotify.chatPageOpened();
    _sub?.cancel();
    _sub = null;
    _liveTimer?.cancel();
    _liveTimer = null;
    _pendingLive = null;
    _patTimer?.cancel();
    _highlightTimer?.cancel();
    _engineRetry?.dispose();
    // 录音中切角色：停掉录音，旧角色的话不能录完发进新角色会话。
    if (_recording || _voiceApprovalRec) {
      XiAudio.stopRecord();
    }
    setState(() {
      _sessionId = '';
      _draftReady = false;
      _sessionReady = false;
      _sessionBlocked = false;
      _offline = false;
      _status = 'idle';
      _msgs.clear();
      _parts.clear();
      _shown.clear();
      _liveIds.clear();
      _steps.clear();
      _approvals.clear();
      _parallelJobs.clear();
      _parallelTimer?.cancel();
      _parallelTimer = null;
      _taskCardLatched = false;
      _parallelRestoredFor = '';
      _hadApproval = false;
      _queue = [];
      _goal = null;
      _mood = null;
      _perm = null;
      _planActive = false;
      _planNative = false;
      _planPending = false;
      _hasMore = false;
      _olderBefore = null;
      _loadingOlder = false;
      _failedUserText = null;
      _failedHint = '';
      _failedTitle = '';
      _failedAction = '去检查模型';
      _turnFailed = false;
      _quote = null;
      _pendingAtts.clear();
      _everLoaded = false;
      _controller.clear();
      // 以下都是旧角色的状态，不清就会残留到新角色画面上：
      _historyLoading = false;
      _historyLoadFailed = false;
      _historyLoadError = '';
      _autoAllow = false;
      _goalAvailable = true;
      _goalBusy = false;
      _busy = false;
      _stopping = false;
      _retrying = false;
      _patBusy = false;
      _patNotice = null;
      _recording = false;
      _voiceApprovalRec = false;
      _voiceApprovalId = '';
      _revealing.clear();
      _revealActive = 0;
      _approvalSeen.clear();
      _approvalAnnounced.clear();
      _blindReadIds.clear();
      _voiceStripDone.clear();
      _transcriptOpen.clear();
      _msgKeys.clear();
      _bubbleCache.clear();
      _cachedStepsCard = null;
      _cachedStepsCardKey = '';
      _highlightId = null;
      _showJump = false;
      _nearBottom = true;
      // 未读定位按角色重新捕获，旧角色的第一条未读不能带过来
      _firstUnreadId = null;
      _firstUnreadCount = 0;
      _unreadCaptured = false;
      _needPin = false;
      _engineWaiting = false;
    });
    _boot();
  }

  /// 切会话失败：停在离线空态。绝不拉引擎当前绑定会话的历史
  /// （那多半是上一个角色的），也不订阅事件、不许发送。
  void _enterSessionBlocked(int gen, String characterId) {
    if (!_isCurrentSession(gen, characterId)) return;
    _sub?.cancel();
    _sub = null;
    setState(() {
      _sessionReady = false;
      _sessionBlocked = true;
      _offline = true;
      _msgs.clear();
      _parts.clear();
      _shown.clear();
      _liveIds.clear();
      _steps.clear();
      _approvals.clear();
      _parallelJobs.clear();
      _parallelTimer?.cancel();
      _parallelTimer = null;
      _taskCardLatched = false;
      _parallelRestoredFor = '';
      _hadApproval = false;
      _queue = [];
      _goal = null;
      _mood = null;
      _perm = null;
      _planActive = false;
      _planNative = false;
      _planPending = false;
      _status = 'idle';
      _hasMore = false;
      _olderBefore = null;
      _autoAllow = false;
      _historyLoading = false;
    });
  }

  void _sessionBlockedHint() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_sessionBlocked
            ? '还没连上${CharacterStore.I.profile.name}的会话，先点重试'
            : '正在连${CharacterStore.I.profile.name}的会话，等一下再发')));
  }

  Future<void> _boot() async {
    await XiAutoLogin.ensure();
    if (!mounted) return;
    if (!XiApi.I.loggedIn) {
      if (XiApi.isLocalEngine) {
        setState(() {
          _needPin = false;
          _engineWaiting = true;
        });
        try {
          await const MethodChannel('xi/audio').invokeMethod('startOwnEngine');
        } catch (_) {}
        _engineRetry?.dispose();
        // 等引擎时前台 3 秒重试一次；切后台暂停，回前台立刻重试。
        _engineRetry = ForegroundPoller(
            interval: const Duration(seconds: 3),
            onTick: () async {
              await XiAutoLogin.ensure();
              if (!mounted) return;
              if (XiApi.I.loggedIn) {
                _engineRetry?.dispose();
                setState(() => _engineWaiting = false);
                await _start();
              }
            })
          ..start();
      } else {
        setState(() => _needPin = true);
      }
      return;
    }
    await _start();
  }

  /// 把引擎绑定会话切到当前角色的会话。成功才返回 true；
  /// 失败/被更新的角色切换抢占都返回 false，调用方停离线空态，
  /// 不拉旧角色历史。每个 await 后都验代次+角色，防竞态串话。
  Future<bool> _ensureCharacterSession(int gen, String characterId) async {
    try {
      final ch = CharacterStore.I.profile;
      if (ch.id != characterId) return false;
      // 离线删掉的先补删：引擎绑定还指着已删聊天时先清掉再解析。
      await ChatDelete.flushPending();
      if (!_isCurrentSession(gen, characterId)) return false;
      // 删掉唯一聊天后引擎可能暂时没有绑定会话（sessionInfo 报错）：
      // 不卡死，下面切到当前聊天或新建一个；真离线时新建也会失败，
      // 照样停离线空态，不拉别人的历史。
      var bound = '';
      try {
        final info = await XiApi.I.sessionInfo();
        bound = (info['sessionId'] ?? '').toString();
      } catch (_) {}
      if (!_isCurrentSession(gen, characterId)) return false;
      // 已删聊天不算绑定/当前：不打开、不认领、不切回去。
      if (SessionCache.isDeleted(bound)) bound = '';
      if (bound.isNotEmpty && CharacterStore.I.ownsSession(bound)) {
        _sessionId = bound;
        return true;
      }
      if (ch.activeSessionId.isNotEmpty &&
          ch.activeSessionId != bound &&
          !SessionCache.isDeleted(ch.activeSessionId)) {
        await XiApi.I.setSession(ch.activeSessionId, characterId: ch.id);
        if (!_isCurrentSession(gen, characterId)) return false;
        _sessionId = ch.activeSessionId;
        return true;
      }
      // 旧数据迁移只在单角色时认领无主会话；多角色时无主会话
      // 可能是已删角色的遗留，认领就会把旧历史串给当前角色。
      if (bound.isNotEmpty &&
          !CharacterStore.I.sessionClaimed(bound) &&
          CharacterStore.I.characters.length == 1) {
        await CharacterStore.I.registerSession(bound);
        if (!_isCurrentSession(gen, characterId)) return false;
        _sessionId = bound;
        return true;
      }
      final sid = await XiApi.I.newSession(characterId: ch.id);
      if (!_isCurrentSession(gen, characterId)) return false;
      if (sid == null || sid.isEmpty) return false;
      await CharacterStore.I.registerSession(sid);
      if (!_isCurrentSession(gen, characterId)) return false;
      _sessionId = sid;
      return true;
    } catch (_) {
      return false;
    }
  }

  void _markDraftReady() {
    if (_draftReady || _sessionId.isEmpty) return;
    _draftReady = true;
    Future<void>.delayed(Duration.zero, _restoreDraft);
  }

  Future<void> _start() async {
    final gen = ++_sessionGen;
    final characterId = CharacterStore.I.profile.id;
    _boundCharacterId = characterId;
    final ok = await _ensureCharacterSession(gen, characterId);
    if (!_isCurrentSession(gen, characterId)) return;
    if (!ok) {
      _enterSessionBlocked(gen, characterId);
      return;
    }
    setState(() {
      _sessionReady = true;
      _sessionBlocked = false;
      _offline = false;
    });
    // 正在看这个聊天：清掉它自己的未读（总数扣减），之后它来的
    // 新消息不计未读；别的聊天的未读不动。清之前先记下条数，
    // 历史拉回来后定位第一条未读。
    if (!_unreadCaptured) {
      _unreadCaptured = true;
      _firstUnreadCount = XiNotify.unreadFor(_sessionId);
    }
    XiNotify.setOpenChat(_sessionId);
    _markDraftReady();
    await _reload();
    if (!_isCurrentSession(gen, characterId) || !_sessionReady) return;
    await _sub?.cancel();
    if (!_isCurrentSession(gen, characterId)) return;
    _sub = XiApi.I.events().listen((ev) => _onEvent(ev, gen, characterId));
    _loadPerm();
    _loadApprovals();
    _loadPlan();
    _loadGoal();
    _loadMood();
    _loadQueue();
    _flushOutbox(); // 上次没发出去排队的，连上就自动发
  }

  /// 离线空态重试 / 菜单刷新：重新切会话，成功才拉历史。
  Future<void> _refreshSession() async {
    if (_sessionRetrying) return;
    setState(() => _sessionRetrying = true);
    try {
      await XiAutoLogin.ensure();
      if (!mounted) return;
      if (!XiApi.I.loggedIn) {
        await _boot();
        return;
      }
      await _start();
    } finally {
      if (mounted) setState(() => _sessionRetrying = false);
    }
  }

  /// 聊天内菜单删当前聊天：确认后走统一删除；删成清掉本页画面和引用，
  /// 回列表（根页面回不去就直接切到下一个聊天/新聊天），不留空引用。
  Future<void> _deleteCurrentChat() async {
    final target = _sessionId.isNotEmpty
        ? _sessionId
        : CharacterStore.I.profile.activeSessionId;
    if (target.isEmpty || SessionCache.isDeleted(target)) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没确认这是哪个聊天，删不了')));
      return;
    }
    if (!await ChatDelete.confirm(context)) return;
    if (!mounted) return;
    final result = await ChatDelete.delete(
      characterId: CharacterStore.I.profile.id,
      sessionId: target,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.message)));
    if (!result.localOk) return;
    // 本页不再指着已删聊天：代次+1 丢弃在途结果，画面/草稿/未读清干净。
    _sessionGen++;
    _draftTimer?.cancel();
    XiNotify.chatPageClosed(target);
    _sub?.cancel();
    _sub = null;
    setState(() {
      _sessionId = '';
      _draftReady = false;
      _sessionReady = false;
      _sessionBlocked = false;
      _status = 'idle';
      _msgs.clear();
      _parts.clear();
      _shown.clear();
      _liveIds.clear();
      _steps.clear();
      _approvals.clear();
      _parallelJobs.clear();
      _parallelTimer?.cancel();
      _parallelTimer = null;
      _taskCardLatched = false;
      _parallelRestoredFor = '';
      _hadApproval = false;
      _queue = [];
      _goal = null;
      _quote = null;
      _pendingAtts.clear();
      _everLoaded = false;
      _controller.clear();
    });
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      // 通知点进来是根页面：切到下一个聊天，没有就开新聊天。
      XiNotify.chatPageOpened();
      _refreshSession();
    }
  }

  Future<void> _loadMood() async {
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.mood();
      if (!_isCurrentSession(gen, characterId)) return;
      final mood = (j['mood'] ?? '').toString();
      final energy = (j['energy'] ?? '').toString();
      if (_mood?['mood'] == mood && _mood?['energy'] == energy) return;
      setState(() => _mood = {'mood': mood, 'energy': energy});
    } catch (_) {}
  }

  Future<void> _loadPlan() async {
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.plan();
      if (!_isCurrentSession(gen, characterId)) return;
      if (_planActive == (j['active'] == true) &&
          _planNative == (j['native'] == true) &&
          _planPending == (j['pending'] == true)) {
        return;
      }
      setState(() {
        _planActive = j['active'] == true;
        _planNative = j['native'] == true;
        _planPending = j['pending'] == true;
      });
    } catch (_) {}
  }

  Future<void> _retryLast() async {
    if (_sessionBlocked || !_sessionReady) {
      _sessionBlockedHint();
      return;
    }
    final t = _failedUserText;
    if (t == null ||
        t.trim().isEmpty ||
        _retrying ||
        _busy ||
        _status == 'thinking') return;
    setState(() => _retrying = true);
    try {
      await XiApi.I.send(t.trim());
      if (!mounted) return;
      setState(() {
        _failedUserText = null;
        _failedHint = '';
        _failedTitle = '';
        _failedAction = '去检查模型';
        _turnFailed = false;
        _status = 'thinking';
        _steps.clear();
      });
    } catch (e) {
      if (mounted) {
        final fe = classifyModelError('$e');
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('还是没发出去：${fe.title}。${fe.detail}')));
      }
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _togglePlan() async {
    try {
      final j = await XiApi.I.setPlan(!_planActive);
      if (!mounted) return;
      final queued = j['result'] == 'queued' || j['pending'] == true;
      setState(() {
        _planActive = j['active'] == true;
        _planNative = j['native'] == true;
        _planPending = j['pending'] == true;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(queued
              ? '先出方案：下一轮生效'
              : (j['active'] == true
                  ? (_planNative ? '先出方案：开了，批了才动手' : '先出方案：开了（靠提醒角色先给方案，不是硬拦截）')
                  : '先出方案：关了'))));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没切成：${_humanErr(e)}')));
      }
    }
  }

  void _syncApprovalPolling() {
    final want =
        _status == 'thinking' || _approvals.isNotEmpty || _queue.isNotEmpty;
    if (want && _approvalTimer == null) {
      _approvalTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!mounted) return;
        if (_status != 'thinking' && _approvals.isEmpty && _queue.isEmpty) {
          _approvalTimer?.cancel();
          _approvalTimer = null;
          return;
        }
        _loadApprovals();
        _loadQueue();
      });
    } else if (!want) {
      _approvalTimer?.cancel();
      _approvalTimer = null;
    }
  }

  Future<void> _loadApprovals() async {
    // 轮询(2s)+状态事件+hello 会叠着拉：合并成在途一次+补拉一次，
    // 不并发打引擎、也不连着整页重建。
    if (_approvalsInFlight) {
      _approvalsDirty = true;
      return;
    }
    _approvalsInFlight = true;
    try {
      await _loadApprovalsOnce();
      while (_approvalsDirty && mounted) {
        _approvalsDirty = false;
        await _loadApprovalsOnce();
      }
    } finally {
      _approvalsInFlight = false;
      _approvalsDirty = false;
    }
  }

  Future<void> _loadApprovalsOnce() async {
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.approvals(force: true);
      // 切角色后旧角色的待审批/自动放行不能残留，也不能替旧角色出声
      if (!_isCurrentSession(gen, characterId)) return;
      final autoAllow = j['autoAllow'] == true;
      final items = j['items'];
      if (items is List && mounted) {
        final fresh = items
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            // 别的聊天的审批不进这个聊天（点了也对不上、卡一直挂着）
            .where((a) {
          final sid = (a['sessionId'] ?? '').toString();
          return sid.isEmpty || sid == _sessionId;
        }).toList();
        for (final a in fresh) {
          final id = (a['id'] ?? '').toString();
          if (id.isNotEmpty) _approvalSeen.add(id);
        }
        // 已经在等点头的事也要读：盲人模式下不能只靠实时事件，
        // 进聊天/重连时拉到的待审批同样要出声（每条只读一次）。
        if (AppPrefs.I.blindMode) {
          for (final a in fresh) {
            _announceApproval(a);
          }
        }
        // 审批表没变（轮询绝大多数次）就不 setState：以前每 2 秒
        // 两次整页重建，干活时滑动/点按都跟着卡。
        if (autoAllow != _autoAllow ||
            jsonEncode(fresh) != jsonEncode(_approvals)) {
          setState(() {
            _autoAllow = autoAllow;
            _approvals
              ..clear()
              ..addAll(fresh);
          });
        }
        _syncApprovalPolling();
      } else if (autoAllow != _autoAllow) {
        setState(() => _autoAllow = autoAllow);
      }
    } catch (_) {}
  }

  Future<void> _revokeAutoAllow() async {
    try {
      await XiApi.I.answerApproval('', 'revoke_session');
      if (mounted) setState(() => _autoAllow = false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没收回：${_humanErr(e)}')));
      }
    }
  }

  void _onApproval(Map<String, dynamic> a) {
    final id = (a['id'] ?? '').toString();
    if (id.isEmpty || _approvalSeen.contains(id)) return;
    _approvalSeen.add(id);
    if (!mounted) return;
    setState(() {
      _approvals.add(a);
      _hadApproval = true;
    });
    if (AppPrefs.I.blindMode) _announceApproval(a);
    _maybeFollow();
  }

  void _announceApproval(Map<String, dynamic> a) {
    final id = (a['id'] ?? '').toString();
    if (id.isNotEmpty && !_approvalAnnounced.add(id)) return;
    final tool = _toolLabel((a['toolName'] ?? '').toString());
    final reason = localizedApprovalReason(
        (a['displayReason'] ?? '').toString().isNotEmpty
            ? (a['displayReason']).toString()
            : (a['reason'] ?? '').toString());
    // 手机自带声音直读：不靠引擎/Breeze 钥匙，离线也要出声
    XiAudio.speakSystem(
        '需要你点头：$tool。${reason.isEmpty ? '' : '$reason。'}可以选择允许这一次、同类事三十分钟内都行，或者不许。');
  }

  Future<void> _loadPerm() async {
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      final j = await XiApi.I.permission();
      final cur = (j['current'] ?? '').toString();
      // 空值不冲掉已知档位（顶部放手干提醒不能闪没）；旧角色档位不残留
      if (_isCurrentSession(gen, characterId) &&
          cur.isNotEmpty &&
          cur != _perm) {
        setState(() => _perm = cur);
      }
    } catch (_) {}
  }

  Future<void> _login() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await XiApi.I.login(_pinController.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('暗号不对')));
      return;
    }
    setState(() => _needPin = false);
    await _start();
  }

  Future<void> _reload() async {
    // hello/状态/一轮结束会叠着喊重拉：合并成在途一次+补拉一次，
    // 不并发拉 100 条历史再互相覆盖合并（点开聊天/干活收尾最明显）。
    if (_reloadInFlight) {
      _reloadDirty = true;
      return;
    }
    _reloadInFlight = true;
    try {
      await _reloadOnce();
      while (_reloadDirty && mounted) {
        _reloadDirty = false;
        await _reloadOnce();
      }
    } finally {
      _reloadInFlight = false;
      _reloadDirty = false;
    }
  }

  Future<void> _reloadOnce() async {
    // 没切到当前角色会话之前不拉历史：引擎绑定多半还是旧角色的
    if (!_sessionReady || _sessionBlocked) return;
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    final sessionId = _sessionId;
    if (!_historyLoading && mounted) {
      setState(() => _historyLoading = true);
    }
    try {
      final page = await XiApi.I.historyPage(limit: 100);
      if (!_isCurrentSession(gen, characterId)) return;
      final sid = (page['sessionId'] ?? '').toString();
      // 返回的不是本页会话（引擎被切走/串话）：整页丢弃并停离线空态，
      // 更不能把旧角色会话登记到当前角色名下。
      if (sid.isNotEmpty &&
          (sid != sessionId || !CharacterStore.I.ownsSession(sid))) {
        _enterSessionBlocked(gen, characterId);
        return;
      }
      _markDraftReady();
      final list = (page['messages'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final oldMsgs = List<_Msg>.from(_msgs);
      final oldShown = Map<String, int>.from(_shown);
      final oldLen = <String, int>{
        for (final e in _parts.entries) e.key: e.value.length
      };
      final hidden = HiddenMessages.forSession(_sessionId);
      final msgs =
          list.map(_toMsg).where((m) => !hidden.contains(m.id)).toList();
      final pending = _msgs.where((m) => m.pending).toList();
      final queuedIds =
          OutboxStore.forSession(_sessionId).map((e) => e['localId']).toSet();
      final merged = <_Msg>[...msgs];
      // 对账用索引代替逐条全表扫：100 条历史时旧写法是 O(n²) 长文本比较
      final timesByRoleText = <String, List<int>>{};
      if (pending.isNotEmpty) {
        for (final m in msgs) {
          (timesByRoleText['${m.role}\x00${m.text}'] ??= []).add(m.time);
        }
      }
      for (final p in pending) {
        final covered = (timesByRoleText['${p.role}\x00${p.text}'] ?? const [])
            .any((t) => (t - p.time).abs() < 120000);
        // 离线排队中的气泡留着（标排队中），不被历史刷新冲掉
        if (!covered && (_status != 'idle' || queuedIds.contains(p.id))) {
          merged.add(p);
        }
      }
      // 第一条未读：最后 N 条对方消息的第一条（N=进聊天前的未读数）
      if (_firstUnreadId == null && _firstUnreadCount > 0) {
        final theirs = msgs.where((m) => m.role == 'assistant').toList();
        if (theirs.isNotEmpty) {
          final idx = theirs.length - _firstUnreadCount;
          _firstUnreadId = theirs[idx < 0 ? 0 : idx].id;
        }
      }
      // 并行聊天不在主历史里：本机记录直接并回画面，刷新不消失。
      for (final job in ParallelChatStore.forSession(sessionId)) {
        _parallelJobs[(job['id'] ?? '').toString()] = job;
        for (final msg in _parallelMsgs(job)) {
          _insertMsgSorted(merged, msg);
        }
      }
      // 对账：历史里的 id 和流式/落盘事件的 id 可能不一样，
      // 同角色、同文案、时间接近的算同一条，显示进度接着走，
      // 不整段消失、也不从头一段段重发。
      final matchedOld = <String>{};
      final oldFor = <String, _Msg>{};
      final oldById = <String, _Msg>{for (final o in oldMsgs) o.id: o};
      // 同文案对账保持旧口径（从最新往前找第一条没对上的），只是走索引
      final oldAssistantByText = <String, List<_Msg>>{};
      for (final o in oldMsgs.reversed) {
        if (o.role == 'assistant') {
          (oldAssistantByText[o.text] ??= []).add(o);
        }
      }
      for (final m in merged) {
        _Msg? hit = oldById[m.id];
        if (hit != null && matchedOld.contains(hit.id)) hit = null;
        if (hit == null && m.role == 'assistant') {
          for (final o in oldAssistantByText[m.text] ?? const <_Msg>[]) {
            if (matchedOld.contains(o.id)) continue;
            if ((o.time - m.time).abs() < 180000) {
              hit = o;
              break;
            }
          }
        }
        if (hit != null) {
          matchedOld.add(hit.id);
          oldFor[m.id] = hit;
        }
      }
      // 还在逐段显示/流式扣住、历史里还没这条的，先留着不让它消失；
      // 等历史里出现同一条（上面对上账）再换成历史版。
      for (final o in oldMsgs) {
        if (matchedOld.contains(o.id) || o.role != 'assistant') continue;
        if (!_revealing.contains(o.id) && !_liveIds.contains(o.id)) continue;
        var at = merged.length;
        for (var i = 0; i < merged.length; i++) {
          if (merged[i].time > o.time) {
            at = i;
            break;
          }
        }
        merged.insert(at, o);
        matchedOld.add(o.id);
        oldFor[o.id] = o;
      }
      final firstLoad = !_everLoaded;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final toReveal = <String>[];
      setState(() {
        _historyLoading = false;
        _historyLoadFailed = false;
        _historyLoadError = '';
        _hasMore = page['hasMore'] == true;
        _olderBefore = (page['nextBefore'] as num?)?.toInt();
        _msgs
          ..clear()
          ..addAll(merged);
        _parts.clear();
        _shown.clear();
        for (var i = 0; i < _msgs.length; i++) {
          final m = _msgs[i];
          final parts =
              m.role == 'assistant' ? _split(m.text) : <String>[m.text];
          _parts[m.id] = parts;
          final old = oldFor[m.id];
          // 打开后刚到的新回复（最后一条、时间很近）才逐段显示；
          // 第一次拉历史不重播旧记录。
          final isNewArrival = !firstLoad &&
              old == null &&
              i == _msgs.length - 1 &&
              m.role == 'assistant' &&
              (nowMs - m.time).abs() < 180000;
          _shown[m.id] = m.role == 'assistant'
              ? carryShownOnReload(
                  splitOn: AppPrefs.I.splitReplies,
                  newPartCount: parts.length,
                  oldShown: old == null ? null : oldShown[old.id],
                  oldPartCount: old == null ? null : oldLen[old.id],
                  isNewArrival: isNewArrival,
                )
              : parts.length;
          if (m.role == 'assistant' &&
              _shown[m.id]! < parts.length &&
              !_liveIds.contains(m.id)) {
            toReveal.add(m.id);
          }
        }
        final liveKeep = _msgs.map((m) => m.id).toSet();
        _liveIds.removeWhere((id) => !liveKeep.contains(id));
      });
      // 逐段显示中途被重拉打断的，换了 id 也接着一段段发
      for (final id in toReveal) {
        _maybeStartReveal(id);
      }
      _maybeFollow();
      unawaited(_restoreParallelJobs(gen, characterId, sessionId));
    } catch (e) {
      // 拉历史失败要明说，不能吞掉后装成空聊天；已有消息时保留画面，
      // 顶部横幅提示+重试（见 build）。切角色后的旧失败不污染新角色。
      if (_isCurrentSession(gen, characterId)) {
        setState(() {
          _historyLoading = false;
          _historyLoadFailed = true;
          _historyLoadError = _humanErr(e);
        });
      }
    }
  }

  _Msg _toMsg(Map<String, dynamic> m) => _Msg(
        id: (m['id'] ?? '').toString(),
        role: (m['role'] ?? 'assistant').toString(),
        text: stripHiddenTimeMarkers((m['text'] ?? '').toString()),
        time: (m['time'] as num?)?.toInt() ?? 0,
        attachments: _atts(m['attachments']),
        voiceProposal: m['voiceProposal'] is Map
            ? Map<String, dynamic>.from(m['voiceProposal'] as Map)
            : null,
      );

  String _humanErr(Object e) {
    final raw = e.toString().replaceFirst('Exception: ', '').trim();
    final low = raw.toLowerCase();
    if (low.contains('socket') ||
        low.contains('timeout') ||
        low.contains('connection') ||
        low.contains('network') ||
        low.contains('failed host') ||
        low.contains('econnrefused')) {
      return '连不上引擎，稍后再试';
    }
    final han = RegExp(r'[\u4e00-\u9fff]').allMatches(raw).length;
    if (han >= 2 && raw.length <= 60) return raw;
    return '引擎那边没处理好，稍后再试';
  }

  GlobalKey _keyFor(String id) => _msgKeys.putIfAbsent(id, GlobalKey.new);

  Future<void> _jumpToMessage(_Msg m) async {
    setState(() => _highlightId = m.id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _highlightId = null);
    });
    // 先按位置估算滚过去，再用气泡的 key 精确定位；估不准就多试几帧。
    for (var attempt = 0; attempt < 10; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final ctx = _msgKeys[m.id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx,
            alignment: 0.3, duration: const Duration(milliseconds: 260));
        return;
      }
      if (!_scroll.hasClients) return;
      final idx = _msgs.indexWhere((e) => e.id == m.id);
      if (idx < 0) return;
      final frac = _msgs.length <= 1 ? 0.0 : idx / (_msgs.length - 1);
      final target = (_scroll.position.maxScrollExtent * frac)
          .clamp(0.0, _scroll.position.maxScrollExtent);
      if ((target - _scroll.offset).abs() < 4 && attempt > 2) break;
      _scroll.jumpTo(target);
    }
    if (mounted && _msgKeys[m.id]?.currentContext == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('这条在已加载的记录里，定位没成功，往上滑能看到')));
    }
  }

  Widget _searchSnippet(String text, String query) {
    final xi = context.xi;
    final clean = text.replaceAll(_wsRunRe, ' ').trim();
    final at = clean.toLowerCase().indexOf(query.trim().toLowerCase());
    final start = at <= 24 ? 0 : at - 24;
    final end = (at + query.trim().length + 36).clamp(0, clean.length);
    final snippet =
        '${start > 0 ? '…' : ''}${clean.substring(start, end)}${end < clean.length ? '…' : ''}';
    final hitAt = snippet.toLowerCase().indexOf(query.trim().toLowerCase());
    if (hitAt < 0) {
      return Text(snippet,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, height: 1.45, color: xi.text));
    }
    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: xi.text,
            fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily),
        children: [
          TextSpan(text: snippet.substring(0, hitAt)),
          TextSpan(
              text: snippet.substring(hitAt, hitAt + query.trim().length),
              style: TextStyle(color: xi.primary, fontWeight: FontWeight.w700)),
          TextSpan(text: snippet.substring(hitAt + query.trim().length)),
        ],
      ),
    );
  }

  Future<void> _searchChat() async {
    final ctl = TextEditingController();
    var query = '';
    var loadingOlder = false;
    // 搜索索引开 sheet 时算一次：以前每敲一个字把全部已加载消息
    // 重新 displayChatText+转小写，长聊里打字都卡。
    var searchIndex = <(_Msg, String)>[
      for (final m in _msgs)
        if (m.role == 'user' || m.role == 'assistant')
          (m, displayChatText(m.text).toLowerCase())
    ];
    final picked = await showGlassSheet<_Msg>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final xi = ctx.xi;
          final q = query.trim().toLowerCase();
          final results = q.isEmpty
              ? const <_Msg>[]
              : [
                  for (final (m, lower) in searchIndex.reversed)
                    if (lower.contains(q)) m
                ];
          final scope =
              '只搜这个聊天里已经加载的 ${_msgs.length} 条${_hasMore ? '；更早的还没加载' : '；这个聊天的记录已经全加载了'}';
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * 0.78,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text('搜聊天记录',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: xi.text)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: XiSearchField(
                      controller: ctl,
                      autofocus: true,
                      hint: '搜说过的话，比如：考试、咖啡',
                      onChanged: (v) => setLocal(() => query = v),
                      onClear: query.isEmpty
                          ? null
                          : () {
                              ctl.clear();
                              setLocal(() => query = '');
                            },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                        query.trim().isEmpty
                            ? scope
                            : '共 ${results.length} 处命中 · $scope',
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ),
                  Expanded(
                    child: query.trim().isEmpty
                        ? Center(
                            child: Text('输入一个词，搜这个聊天里说过的话',
                                style: TextStyle(color: xi.muted)))
                        : results.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 32),
                                  child: Text(
                                      '没搜到「${query.trim()}」。$scope${_hasMore ? '，可以再往前加载一批再搜。' : '。'}',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                          color: xi.muted, height: 1.5)),
                                ),
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 12),
                                itemCount: results.length,
                                itemBuilder: (_, i) {
                                  final m = results[i];
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: XiGroupCard(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 12),
                                      onTap: () => Navigator.pop(ctx, m),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                              '${m.role == 'user' ? '我' : CharacterStore.I.profile.name}${m.time > 0 ? ' · ${_fmtTime(m.time)}' : ''}',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: xi.muted)),
                                          const SizedBox(height: 4),
                                          _searchSnippet(
                                              displayChatText(m.text), query),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                  ),
                  if (_hasMore)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: XiSecondaryButton(
                        label: loadingOlder ? '正在加载更早的…' : '再往前加载一批再搜',
                        expand: true,
                        onTap: loadingOlder
                            ? null
                            : () async {
                                setLocal(() => loadingOlder = true);
                                await _loadOlder();
                                searchIndex = <(_Msg, String)>[
                                  for (final m in _msgs)
                                    if (m.role == 'user' ||
                                        m.role == 'assistant')
                                      (m, displayChatText(m.text).toLowerCase())
                                ];
                                if (ctx.mounted) {
                                  setLocal(() => loadingOlder = false);
                                }
                              },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 500), ctl.dispose);
    if (picked != null && mounted) await _jumpToMessage(picked);
  }

  Future<void> _loadOlder() async {
    if (!_sessionReady || _sessionBlocked) return;
    if (!_hasMore || _loadingOlder || _olderBefore == null) return;
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    final sessionId = _sessionId;
    setState(() => _loadingOlder = true);
    try {
      final page = await XiApi.I.historyPage(limit: 40, before: _olderBefore);
      if (!_isCurrentSession(gen, characterId)) return;
      final sid = (page['sessionId'] ?? '').toString();
      if (sid.isNotEmpty &&
          (sid != sessionId || !CharacterStore.I.ownsSession(sid))) {
        _enterSessionBlocked(gen, characterId);
        return;
      }
      // 隐藏名单只读一次、已有 id 走集合：以前每条更早消息都
      // 同步读一遍文件再全表扫一遍，分页越深越卡。
      final hiddenOlder = HiddenMessages.forSession(_sessionId);
      final existingIds = _msgs.map((x) => x.id).toSet();
      final older = (page['messages'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .map(_toMsg)
          .where(
              (m) => !existingIds.contains(m.id) && !hiddenOlder.contains(m.id))
          .toList();
      final keepExtent =
          _scroll.hasClients ? _scroll.position.maxScrollExtent : null;
      setState(() {
        for (final m in older) {
          _parts[m.id] =
              m.role == 'assistant' ? _split(m.text) : <String>[m.text];
          _shown[m.id] = _parts[m.id]!.length;
        }
        _msgs.insertAll(0, older);
        _hasMore = page['hasMore'] == true;
        _olderBefore = (page['nextBefore'] as num?)?.toInt();
      });
      if (keepExtent != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            final delta = _scroll.position.maxScrollExtent - keepExtent;
            if (delta > 0) _scroll.jumpTo(_scroll.position.pixels + delta);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('拉不动更早的消息：${_humanErr(e)}')));
      }
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _maybeStartReveal(String id) async {
    if (_revealing.contains(id) || _liveIds.contains(id)) return;
    final p0 = _parts[id];
    if (p0 == null || p0.length <= 1) return;
    if ((_shown[id] ?? p0.length) >= p0.length) return;
    if (AppPrefs.I.reduceMotion) {
      _shown[id] = p0.length;
      if (mounted) setState(() {});
      return;
    }
    final gen = _sessionGen;
    _revealing.add(id);
    _revealActive++;
    if (mounted) setState(() {});
    try {
      while (true) {
        if (gen != _sessionGen) break; // 切角色后旧逐段显示立刻停
        final parts = _parts[id];
        if (parts == null) break;
        final cur = _shown[id] ?? 0;
        if (cur >= parts.length) break;
        final len = parts[cur].length;
        final pace = AppPrefs.I.replyPace;
        // 第一段马上发，后面再按长度慢慢发，像真人一条条打字
        final ms = (cur == 0 || AppPrefs.I.reduceMotion)
            ? 0
            : (len * 140 * pace).clamp(500 * pace, 4200 * pace).toInt();
        await Future<void>.delayed(Duration(milliseconds: ms));
        if (!mounted || !_parts.containsKey(id)) break;
        setState(
            () => _shown[id] = ((_shown[id] ?? 0) + 1).clamp(0, parts.length));
        _maybeFollow();
      }
    } finally {
      _revealing.remove(id);
      // 切角色时计数已清零，旧循环收尾不能再减成负数/误伤新角色
      if (gen == _sessionGen && _revealActive > 0) _revealActive--;
      if (mounted) setState(() {});
    }
  }

  void _onEvent(Map<String, dynamic> ev, int gen, String characterId) {
    // 旧代次/旧角色的事件不进当前画面；离线空态不收任何消息事件
    if (!_isCurrentSession(gen, characterId) || _sessionBlocked) return;
    final type = ev['type'];
    if (type == 'offline') {
      if (!_offline) setState(() => _offline = true);
      return;
    }
    if (_offline) setState(() => _offline = false);
    if (type == 'tool') {
      final name = (ev['name'] ?? '').toString().trim();
      final arg = (ev['arg'] ?? '').toString().trim();
      final callId = (ev['callId'] ?? '').toString();
      // 重连重放的同一步不重复加（callId 对得上就是同一步）
      if (name.isNotEmpty &&
          !(callId.isNotEmpty && _steps.any((s) => s['callId'] == callId))) {
        setState(() => _steps.add({
              'name': name,
              'arg': arg,
              'callId': callId,
              'done': false,
              'ok': true,
              'summary': '',
            }));
        _followSoon();
      }
      return;
    }
    if (type == 'tool/result') {
      final callId = (ev['callId'] ?? '').toString();
      final ok = ev['ok'] != false;
      final summary = (ev['summary'] ?? '').toString();
      var changed = false;
      for (final s in _steps) {
        if (callId.isNotEmpty && s['callId'] == callId) {
          if (s['done'] != true || s['ok'] != ok || s['summary'] != summary) {
            s['done'] = true;
            s['ok'] = ok;
            s['summary'] = summary;
            changed = true;
          }
        }
      }
      // 没对上/重复结果不整页重建（干活时这类事件最密）
      if (changed) {
        setState(() {});
        _followSoon();
      }
      return;
    }
    if (type == 'approval/resolved') {
      // 引擎那边已经定案（超时自动拒/被停下/别处点了）：卡立刻撤，
      // 不再挂着等一个永远不会来的结果。
      final id = (ev['id'] ?? '').toString();
      if (id.isNotEmpty && _approvals.any((a) => a['id'] == id)) {
        setState(() {
          _approvals.removeWhere((a) => (a['id'] ?? '').toString() == id);
          _approvalAnswering.remove(id);
        });
      }
      return;
    }
    if (type == 'approval') {
      final a = ev['approval'];
      if (a is Map) {
        _onApproval(Map<String, dynamic>.from(a));
        if (!_resumed) {
          // 审批每次重连都会被引擎重发一遍：按审批 id 去重，
          // 同一个审批只弹一次系统通知。
          XiNotify.show(CharacterStore.I.profile.name, '有点事想请你点头',
              channel: 'alert', dedupKey: (a['id'] ?? '').toString());
        }
      }
      return;
    }
    if (type == 'error') {
      if (ev['replay'] == true) return;
      final msg = (ev['message'] ?? '').toString().trim();
      if (msg.isNotEmpty) {
        String? lastUser;
        for (final m in _msgs.reversed) {
          if (m.role == 'user' && m.text.trim().isNotEmpty) {
            lastUser = m.text.trim();
            break;
          }
        }
        final friendly = classifyModelError(msg);
        setState(() {
          _status = 'idle';
          _taskCardLatched = false;
          _turnFailed = true;
          _failedUserText = lastUser;
          _failedTitle = friendly.title;
          _failedHint = friendly.detail;
          _failedAction = friendly.action;
          _msgs.add(_Msg(
              id: 'sys-${DateTime.now().microsecondsSinceEpoch}',
              role: 'system',
              text: '没回复成：${friendly.title}',
              time: DateTime.now().millisecondsSinceEpoch));
        });
        _followSoon();
      }
      return;
    }
    if (type == 'status') {
      final prev = _status;
      final s = (ev['status'] ?? 'idle').toString();
      if (s == prev) {
        // 状态没变不重建；idle 重复通知仍按旧口径补拉一次历史（已合并并发）
        _syncApprovalPolling();
        if (s == 'idle') _reload();
        return;
      }
      setState(() {
        _status = s;
        if (s == 'idle') _taskCardLatched = false;
        if (s == 'thinking' && prev != 'thinking') {
          _steps.clear();
          _hadApproval = false;
          _turnFailed = false;
        }
        if (prev != 'idle' && s == 'idle' && !_turnFailed) {
          _failedUserText = null;
          _failedHint = '';
          _failedTitle = '';
          _failedAction = '去检查模型';
        }
      });
      _maybeFollow();
      _syncApprovalPolling();
      if (prev != 'thinking' && s == 'thinking') {
        _loadQueue();
        _loadApprovals();
      }
      if (prev != 'idle' && s == 'idle') {
        _reload();
        _loadMood();
        _loadQueue();
        _loadGoal();
        // 一轮结束对一次审批表：超时/被停的审批卡别残留
        _loadApprovals();
      }
      return;
    }
    if (type == 'update' || type == 'message') {
      final m = ev['message'];
      if (m is! Map) return;
      final live = m['live'] == true;
      if (live) {
        // 流式合并刷新：80ms 内只刷最后一帧，避免逐 token 全页重建
        _pendingLive = Map<String, dynamic>.from(ev);
        _liveTimer ??= Timer(const Duration(milliseconds: 80), () {
          _liveTimer = null;
          final pending = _pendingLive;
          _pendingLive = null;
          if (pending != null && mounted)
            _applyMessageEvent(pending, live: true);
        });
        return;
      }
      _liveTimer?.cancel();
      _liveTimer = null;
      _pendingLive = null;
      _applyMessageEvent(ev, live: false, replay: ev['replay'] == true);
      return;
    }
    if (type == 'hello') {
      _reload();
      _loadGoal();
      _loadApprovals();
      _loadQueue();
    }
  }

  void _applyMessageEvent(Map<String, dynamic> ev,
      {required bool live, bool replay = false}) {
    final m = ev['message'];
    if (m is! Map) return;
    final id = (m['id'] ?? '').toString();
    final role = (m['role'] ?? 'assistant').toString();
    final text = stripHiddenTimeMarkers((m['text'] ?? '').toString());
    if (id.isEmpty) return;
    // 落盘后迟到的流式帧：同一条已经显示/逐段发了，别再整段冒出来
    if (live && role == 'assistant' && _msgs.isNotEmpty) {
      final last = _msgs.last;
      if (last.role == 'assistant' &&
          last.id != id &&
          !_liveIds.contains(last.id) &&
          text.isNotEmpty &&
          (last.text == text || last.text.startsWith(text))) {
        return;
      }
    }
    // 重复帧（流式同文案/落盘重放同文案且已落盘）不整页重建；
    // 流式转落盘那一帧不跳过，逐段显示/语音条等副作用靠它触发。
    final existIdx = _msgs.indexWhere((x) => x.id == id);
    if (existIdx >= 0) {
      final ex = _msgs[existIdx];
      final sameAtts =
          jsonEncode(_atts(m['attachments'])) == jsonEncode(ex.attachments);
      if (!ex.pending &&
          ex.role == role &&
          ex.text == text &&
          sameAtts &&
          jsonEncode(ex.voiceProposal) ==
              jsonEncode(m['voiceProposal'] is Map
                  ? Map<String, dynamic>.from(m['voiceProposal'] as Map)
                  : null) &&
          (live || !_liveIds.contains(id))) {
        return;
      }
    }
    setState(() {
      var i = _msgs.indexWhere((x) => x.id == id);
      // 落盘 id 和流式 id 不一样时，原地换掉扣住的那条，不新增一条重发
      if (i < 0 && !live && role == 'assistant' && _msgs.isNotEmpty) {
        final last = _msgs.last;
        if (last.role == 'assistant' &&
            _liveIds.contains(last.id) &&
            last.text.isNotEmpty &&
            (text == last.text ||
                text.startsWith(last.text) ||
                last.text.startsWith(text))) {
          _parts.remove(last.id);
          _shown.remove(last.id);
          _liveIds.remove(last.id);
          _msgs.removeLast();
          i = -1;
        }
      }
      final time =
          (m['time'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
      final msg = _Msg(
          id: id,
          role: role,
          text: text,
          time: time,
          attachments: _atts(m['attachments']),
          voiceProposal: m['voiceProposal'] is Map
              ? Map<String, dynamic>.from(m['voiceProposal'] as Map)
              : null);
      if (i >= 0) {
        _msgs[i] = msg;
      } else if (text.isNotEmpty || msg.voiceProposal != null) {
        _msgs.add(msg);
      }
      if (role == 'user') {
        _msgs.removeWhere((x) =>
            x.pending &&
            x.id != id &&
            x.text == text &&
            (x.time - time).abs() < 120000);
      }
      if (role == 'assistant' && text.trim().isNotEmpty) {
        _failedUserText = null;
        _failedHint = '';
        _failedTitle = '';
        _failedAction = '去检查模型';
        _turnFailed = false;
      }
      if (role == 'assistant') {
        // 分条开：流式时整段扣住（只显示正在输入），落盘后逐段发；
        // 分条关：整段显示。时序细节见 replyPartsFor。
        final r = replyPartsFor(
          splitOn: AppPrefs.I.splitReplies,
          live: live,
          text: text,
          previousShown: _shown[id],
          previousPartCount: _parts[id]?.length,
        );
        _parts[id] = r.parts;
        _shown[id] = r.shown;
        if (live) {
          _liveIds.add(id);
        } else {
          _liveIds.remove(id);
        }
      } else {
        _parts[id] = <String>[text];
        _shown[id] = 1;
      }
    });
    if (role == 'assistant' && !live) _maybeStartReveal(id);
    if (role == 'assistant' &&
        !live &&
        !replay &&
        text.trim().isNotEmpty &&
        AppPrefs.I.blindMode &&
        _blindReadIds.add(id)) {
      // 盲人模式自动朗读走手机自带声音：以前跟着语音设置走 Breeze，
      // 引擎没连上/没钥匙就静默没反应。每条只读一次，防流式+落盘重复读。
      _readAloud(
          _Msg(
              id: id,
              role: role,
              text: text,
              time: DateTime.now().millisecondsSinceEpoch),
          forceSystem: true);
    }
    if (role == 'assistant' && !live && text.trim().isNotEmpty) {
      _maybeMakeVoiceStrip(id, text);
    }
    if (role == 'assistant' && !live && text.trim().isNotEmpty) {
      if (replay || _resumed) {
        // 重放的是历史、正看着的是已看：只认领不提醒。
        // 以前重放不设防，每次重连都把最近消息再弹一遍通知、
        // 未读再涨一轮；消息页那边一直是过滤重放的，两边对齐。
        XiNotify.markSeen(id);
      } else {
        final t = text.trim();
        final preview = t.length > 80 ? '${t.substring(0, 80)}…' : t;
        // 未读记到这个聊天头上，系统通知按消息 id 去重：
        // 消息页的 SSE 也会收到同一条，两边只弹一次。
        XiNotify.markUnread(_sessionId, messageId: id);
        XiNotify.show(CharacterStore.I.profile.name, preview, dedupKey: id);
      }
    }
    _maybeFollow();
  }

  /// 回复语音条：回复落盘后合成真音频挂到这条消息上（引擎存附件，
  /// 重进聊天还在），气泡里就是一条能点的语音条，不是朗读按钮。
  /// 手机自带声音合成不了文件，开着也如实不做（设置页已写明）。
  Future<void> _maybeMakeVoiceStrip(String id, String text) async {
    if (!AppPrefs.I.replyVoice || AppPrefs.I.ttsMode == 'system') return;
    if (id.isEmpty || id.startsWith('local-') || id.startsWith('sys-')) return;
    final existing = _msgs.where((m) => m.id == id).firstOrNull;
    if (existing != null &&
        existing.attachments.any((a) => attachmentKind(a) == 'voice')) {
      return;
    }
    if (!_voiceStripDone.add(id)) return;
    try {
      final j = await XiApi.I.tts(id,
          mode: AppPrefs.I.ttsMode,
          voice: customVoiceName(CharacterStore.I.profile.voiceId));
      final att = j['attachment'];
      if (att is! Map || !mounted) return;
      final attMap = Map<String, dynamic>.from(att);
      setState(() {
        final i = _msgs.indexWhere((m) => m.id == id);
        if (i < 0) return;
        final m = _msgs[i];
        if (m.attachments.any((a) => attachmentKind(a) == 'voice')) return;
        _msgs[i] = _Msg(
            id: m.id,
            role: m.role,
            text: m.text,
            time: m.time,
            pending: m.pending,
            voiceProposal: m.voiceProposal,
            attachments: [...m.attachments, attMap]);
      });
      _maybeFollow();
    } catch (e) {
      _voiceStripDone.remove(id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('这条回复的语音条没做成：${_humanErr(e)}')));
      }
    }
  }

  List<String> _split(String text) {
    if (!AppPrefs.I.splitReplies) return <String>[text];
    final parts = splitReply(text);
    return parts.isEmpty ? <String>[text] : parts;
  }

  Future<void> _patPat() async {
    if (!AppPrefs.I.patEnabled) return;
    if (_sessionBlocked || !_sessionReady) {
      _sessionBlockedHint();
      return;
    }
    if (_patBusy) return;
    _patBusy = true;
    HapticFeedback.lightImpact();
    try {
      await XiApi.I.pat();
      if (!mounted) return;
      // 引擎真接受了才显示拍到了，不先假装成功
      _patTimer?.cancel();
      setState(() => _patNotice = '你 拍了拍 ${CharacterStore.I.profile.name}');
      _patTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _patNotice = null);
      });
    } catch (e) {
      if (!mounted) return;
      _patTimer?.cancel();
      if (_patNotice != null) setState(() => _patNotice = null);
      final m = e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(m.contains('忙')
              ? '${CharacterStore.I.profile.name}正忙着呢，等会儿再拍'
              : (m.contains('急')
                  ? '拍太急啦'
                  : '${CharacterStore.I.profile.name}没理你：$m'))));
    } finally {
      _patBusy = false;
    }
  }

  /// 没发出去的文字还回草稿，不丢稿：还在同一角色就合并回输入框
  /// （期间新打的字也不冲掉）；已切角色就写回旧会话的草稿文件，
  /// 不能串进新角色输入框，切回去还在。
  void _restoreDraftText(int gen, String sessionId, String text) {
    if (text.trim().isEmpty) return;
    if (gen == _sessionGen) {
      final cur = _controller.text;
      if (cur.trim().isEmpty) {
        _controller.text = text;
      } else if (!cur.contains(text.trim())) {
        _controller.text = '$text\n$cur';
      }
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
      return;
    }
    if (sessionId.isEmpty) return;
    try {
      final name = 'chat_draft_$sessionId.txt';
      var existing = '';
      final f = XiPaths.file(name);
      if (f.existsSync()) existing = f.readAsStringSync();
      // 同步落盘：用户马上切回去读草稿时不能还在异步写
      if (existing.trim().isEmpty) {
        XiPaths.writeVerifiedSync(name, text);
      } else if (!existing.contains(text.trim())) {
        XiPaths.writeVerifiedSync(name, '$text\n$existing');
      }
    } catch (_) {}
  }

  bool get _parallelActive => _parallelJobs.values
      .any((j) => j['status'] == 'pending' || j['status'] == 'running');

  String _taskContextForParallel() {
    final done = _steps.where((e) => e['done'] == true).length;
    final latest =
        _steps.length <= 3 ? _steps : _steps.sublist(_steps.length - 3);
    final parts = <String>[
      if (_approvals.isNotEmpty)
        '主任务停在等用户点头：${_approvals.map((a) => (a['displayReason'] ?? a['reason'] ?? a['toolName'] ?? '确认').toString()).join('；')}'
      else if (_status == 'thinking')
        '主任务正在进行',
      if (_steps.isNotEmpty) '进度 $done/${_steps.length} 步',
      for (final step in latest)
        '${localizedWorkStepLabel(step)}：${step['done'] == true ? (step['ok'] == false ? '没成' : '完成') : '还没做完'}',
      if (_planActive) '已开启先出方案',
      if (_goal != null) '有自动目标在进行',
    ];
    return parts.join('；');
  }

  List<_Msg> _parallelMsgs(Map<String, dynamic> job) {
    final id = (job['id'] ?? '').toString();
    if (id.isEmpty) return const [];
    final created = (job['createdAt'] as num?)?.toInt() ?? 0;
    final updated = (job['updatedAt'] as num?)?.toInt() ?? created;
    final status = (job['status'] ?? '').toString();
    final out = <_Msg>[
      _Msg(
        id: 'parallel-user-$id',
        role: 'user',
        text: (job['text'] ?? '').toString(),
        time: created,
        pending: status == 'pending' || status == 'running',
        failed: status == 'failed',
      ),
    ];
    final reply = (job['reply'] ?? '').toString().trim();
    if (status == 'done' && reply.isNotEmpty) {
      out.add(_Msg(
        id: 'parallel-reply-$id',
        role: 'assistant',
        text: reply,
        time: updated > created ? updated : created + 1,
      ));
    }
    return out;
  }

  void _insertMsgSorted(List<_Msg> list, _Msg msg) {
    list.removeWhere((m) => m.id == msg.id);
    var at = list.length;
    for (var i = 0; i < list.length; i++) {
      if (list[i].time > msg.time) {
        at = i;
        break;
      }
    }
    list.insert(at, msg);
  }

  void _mergeParallelRecord(Map<String, dynamic> job, {bool follow = false}) {
    final id = (job['id'] ?? '').toString();
    if (id.isEmpty) return;
    final mainSessionId = (job['mainSessionId'] ?? '').toString();
    if (mainSessionId.isNotEmpty && mainSessionId != _sessionId) return;
    final record = Map<String, dynamic>.from(job);
    _parallelJobs[id] = record;
    ParallelChatStore.upsert(record);
    if (!mounted) return;
    setState(() {
      for (final msg in _parallelMsgs(record)) {
        _insertMsgSorted(_msgs, msg);
        final parts =
            msg.role == 'assistant' ? _split(msg.text) : <String>[msg.text];
        _parts[msg.id] = parts;
        _shown[msg.id] = parts.length;
      }
    });
    if (follow) _maybeFollow();
  }

  void _syncParallelPolling() {
    if (_parallelActive && _parallelTimer == null) {
      _parallelTimer = Timer.periodic(
          const Duration(milliseconds: 900), (_) => _pollParallelJobs());
    } else if (!_parallelActive) {
      _parallelTimer?.cancel();
      _parallelTimer = null;
    }
  }

  Future<void> _pollParallelJobs() async {
    if (_parallelPolling || !mounted) return;
    final active = _parallelJobs.values
        .where((j) => j['status'] == 'pending' || j['status'] == 'running')
        .map((j) => Map<String, dynamic>.from(j))
        .toList();
    if (active.isEmpty) {
      _syncParallelPolling();
      return;
    }
    _parallelPolling = true;
    try {
      for (final job in active) {
        final id = (job['id'] ?? '').toString();
        try {
          final j = await XiApi.I.parallelStatus(id);
          final next = j['job'];
          if (next is Map) {
            final record = Map<String, dynamic>.from(next);
            final wasActive =
                job['status'] == 'pending' || job['status'] == 'running';
            _mergeParallelRecord(record, follow: record['status'] == 'done');
            if (wasActive && record['status'] == 'failed' && mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content:
                      Text((record['error'] ?? '并行聊天没回话，主任务不受影响').toString())));
            }
          }
        } catch (_) {
          final created = (job['createdAt'] as num?)?.toInt() ?? 0;
          if (DateTime.now().millisecondsSinceEpoch - created > 150000) {
            _mergeParallelRecord({
              ...job,
              'status': 'failed',
              'error': '连不上引擎确认这条并行聊天，主任务不受影响；重进聊天会再对一次',
              'updatedAt': DateTime.now().millisecondsSinceEpoch,
            });
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('并行聊天暂时确认不了，主任务不受影响')));
            }
          }
        }
      }
    } finally {
      _parallelPolling = false;
      _syncParallelPolling();
    }
  }

  Future<void> _restoreParallelJobs(
      int gen, String characterId, String sessionId) async {
    final key = '$gen|$sessionId';
    if (_parallelRestoring || _parallelRestoredFor == key) return;
    _parallelRestoring = true;
    try {
      for (final job in ParallelChatStore.forSession(sessionId)) {
        if (!_isCurrentSession(gen, characterId)) return;
        _mergeParallelRecord(job);
      }
      try {
        final j = await XiApi.I.parallelJobs(characterId);
        if (!_isCurrentSession(gen, characterId)) return;
        final jobs = (j['jobs'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where(
                (job) => (job['mainSessionId'] ?? '').toString() == sessionId)
            .toList();
        for (final job in jobs) {
          _mergeParallelRecord(job);
        }
      } catch (_) {
        // 本机记录已经先显示；引擎暂时连不上不把气泡撤掉。
      }
      _parallelRestoredFor = key;
    } finally {
      _parallelRestoring = false;
      _syncParallelPolling();
      if (_parallelActive) unawaited(_pollParallelJobs());
    }
  }

  /// 两条线发送：主任务/审批不挡聊天，纯文字走副会话立即回复。
  /// 带附件/引用时不偷偷丢，也不假装并行：留在输入区明说。
  Future<void> _sendParallel() async {
    if (_sessionBlocked || !_sessionReady) {
      _sessionBlockedHint();
      return;
    }
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (_pendingAtts.isNotEmpty || _quote != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('干活时并行聊天先支持纯文字；附件/引用还留着，等这轮结束再发')));
      return;
    }
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    final sessionId = _sessionId;
    final now = DateTime.now().millisecondsSinceEpoch;
    final requestId =
        'parallel-${DateTime.now().microsecondsSinceEpoch}-${_parallelJobs.length}';
    final job = <String, dynamic>{
      'id': requestId,
      'characterId': characterId,
      'mainSessionId': sessionId,
      'text': text,
      'taskContext': _taskContextForParallel(),
      'status': 'pending',
      'reply': '',
      'error': '',
      'createdAt': now,
      'updatedAt': now,
    };
    _controller.clear();
    try {
      XiPaths.writeVerified(_draftName, '');
    } catch (_) {}
    setState(() => _taskCardLatched = true);
    _mergeParallelRecord(job, follow: true);
    try {
      await CharacterStore.I.applyToEngine(query: text, skipIfUnchanged: true);
      if (!_isCurrentSession(gen, characterId) || !_sessionReady) {
        _mergeParallelRecord({
          ...job,
          'status': 'failed',
          'error': '切角色时这条没发出去，原文已还回原聊天草稿',
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        });
        _restoreDraftText(gen, sessionId, text);
        return;
      }
      final j = await XiApi.I.sendParallel(text,
          characterId: characterId,
          mainSessionId: sessionId,
          taskContext: (job['taskContext'] ?? '').toString(),
          requestId: requestId);
      final next = j['job'];
      if (next is Map) {
        _mergeParallelRecord(Map<String, dynamic>.from(next));
      }
      _syncParallelPolling();
      unawaited(_pollParallelJobs());
    } catch (e) {
      final fe = classifyModelError('$e');
      _mergeParallelRecord({
        ...job,
        'status': 'failed',
        'error': '并行聊天没发出去：${fe.title}。主任务不受影响',
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      });
      if (mounted && gen == _sessionGen) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('并行聊天没发出去：${fe.title}。主任务不受影响，气泡留着可重试')));
      }
    }
  }

  /// 失败气泡点重试：忙时纯文字走并行聊天，空闲走主会话；
  /// 带附件忙时不偷偷排队丢上下文，明说等主任务结束。
  Future<void> _retryFailedMsg(_Msg m) async {
    if (_busy) return;
    if ((_status == 'thinking' || _approvals.isNotEmpty) &&
        m.attachments.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('带附件的重试等主任务结束再发；纯文字现在就能并行聊')));
      return;
    }
    setState(() {
      _msgs.removeWhere((x) => x.id == m.id);
      _parts.remove(m.id);
      _shown.remove(m.id);
      _pendingAtts
        ..clear()
        ..addAll(m.attachments.map((a) => Map<String, dynamic>.from(a)));
    });
    final cur = _controller.text;
    final msgText = m.text == '语音' ? '' : m.text;
    _controller.text = msgText.isEmpty || cur == msgText
        ? (msgText.isEmpty ? cur : msgText)
        : (cur.isEmpty ? msgText : '$msgText\n$cur');
    if (_status == 'thinking' || _approvals.isNotEmpty) {
      await _sendParallel();
    } else {
      await _send();
    }
  }

  Future<void> _send({bool? steer}) async {
    // 没切到当前角色会话时不发：发出去会落进旧角色的会话里
    if (_sessionBlocked || !_sessionReady) {
      _sessionBlockedHint();
      return;
    }
    final text = _controller.text.trim();
    final sendGen = _sessionGen;
    final sendSessionId = _sessionId;
    final atts = _pendingAtts.map((a) => Map<String, dynamic>.from(a)).toList();
    if ((text.isEmpty && atts.isEmpty) || _busy) return;
    final quote = _quoteJson();
    final queueOnly = steer == false;
    if (!queueOnly) _turnFailed = false;
    final keepProgress = _status == 'thinking' || _approvals.isNotEmpty;
    _controller.clear();
    try {
      XiPaths.writeVerified(_draftName, '');
    } catch (_) {}
    final now = DateTime.now().millisecondsSinceEpoch;
    final localId = 'local-$now';
    if (queueOnly) {
      setState(() {
        _busy = true;
        _quote = null;
        _pendingAtts.clear();
      });
      try {
        await XiApi.I.send(text,
            attachments: atts,
            quote: quote,
            steer: false,
            tokenMode: AppPrefs.I.tokenMode,
            requestId: localId);
        await _loadQueue();
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已排队，等这轮说完就发')));
        }
      } catch (e) {
        if (mounted) {
          final fe = classifyModelError('$e');
          if (atts.isNotEmpty && sendGen == _sessionGen) {
            // 带图片/视频没排上：留失败气泡可点重试，不无声消失
            setState(() {
              _msgs.add(_Msg(
                  id: localId,
                  role: 'user',
                  text: text,
                  time: now,
                  failed: true,
                  attachments: atts));
              _parts[localId] = <String>[text];
              _shown[localId] = 1;
            });
            _maybeFollow();
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('没排上：${fe.title}。气泡留着，点它下面的重试')));
          } else {
            setState(() {
              if (sendGen == _sessionGen && _pendingAtts.isEmpty) {
                _pendingAtts.addAll(atts);
              }
            });
            _restoreDraftText(sendGen, sendSessionId, text);
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('没排上：${fe.title}')));
          }
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    setState(() {
      _busy = true;
      _quote = null;
      if (!keepProgress) {
        _steps.clear();
        _failedUserText = null;
        _failedHint = '';
        _failedTitle = '';
        _failedAction = '去检查模型';
      }
      _pendingAtts.clear();
      _msgs.add(_Msg(
          id: localId,
          role: 'user',
          text: text,
          time: now,
          pending: true,
          attachments: atts));
      _parts[localId] = <String>[text];
      _shown[localId] = 1;
      _status = 'thinking';
    });
    _maybeFollow();
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    try {
      // 发送前哈希没变不重推人设（静态段稳定吃缓存）
      await CharacterStore.I.applyToEngine(query: text, skipIfUnchanged: true);
      if (!_isCurrentSession(gen, characterId) || !_sessionReady) {
        // 等待期间切了角色：这条不能发进新角色会话，原文还回旧角色草稿
        if (mounted) {
          setState(() {
            _msgs.removeWhere((m) => m.id == localId);
            _parts.remove(localId);
            _shown.remove(localId);
            if (gen == _sessionGen && _pendingAtts.isEmpty) {
              _pendingAtts.addAll(atts);
            }
            // 没发出去就不挂「正在输入」（切角色时状态已由切角色流程复位）
            if (!keepProgress && gen == _sessionGen) _status = 'idle';
          });
          _restoreDraftText(gen, sendSessionId, text);
        }
        return;
      }
      await XiApi.I.send(text,
          attachments: atts,
          quote: quote,
          steer: steer,
          tokenMode: AppPrefs.I.tokenMode,
          requestId: localId);
      await _loadQueue();
    } catch (e) {
      // 离线/超时/引擎没回话：进离线排队落盘，连上自动发，不丢消息；
      // 气泡留着标排队中。明确被拒（参数/权限类）才还回输入框。
      final kind = e is XiApiException ? e.kind : XiErrorKind.unknown;
      // server = 引擎明确拒绝（参数/余额/限流），排队只会假装连上自动发
      final queueable = kind == XiErrorKind.network ||
          kind == XiErrorKind.timeout ||
          kind == XiErrorKind.notReady;
      final queued = queueable &&
          _sessionId.isNotEmpty &&
          OutboxStore.add({
            'id': localId,
            'localId': localId,
            'sessionId': _sessionId,
            'text': text,
            'attachments': atts,
            if (quote != null) 'quote': quote,
            'createdAt': now,
            'tries': 0,
          });
      if (mounted) {
        final keepFailed = !queued && atts.isNotEmpty;
        setState(() {
          if (!queued && !keepFailed) {
            _msgs.removeWhere((m) => m.id == localId);
            _parts.remove(localId);
            _shown.remove(localId);
            if (sendGen == _sessionGen && _pendingAtts.isEmpty) {
              _pendingAtts.addAll(atts);
            }
          } else if (keepFailed) {
            final i = _msgs.indexWhere((m) => m.id == localId);
            if (i >= 0) {
              _msgs[i] = _msgs[i].copyWith(pending: false, failed: true);
            }
          }
          if (!keepProgress) _status = 'idle';
        });
        if (queued) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: const Text('没发出去，已排队——连上引擎就自动发，不用重打'),
            action: SnackBarAction(label: '现在重试', onPressed: _flushOutbox),
          ));
        } else if (keepFailed) {
          final fe = classifyModelError('$e');
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('没发出去：${fe.title}。气泡留着，点它下面的重试')));
        } else {
          _restoreDraftText(sendGen, sendSessionId, text);
          final fe = classifyModelError('$e');
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('没发出去：${fe.title} · ${fe.detail}')));
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    if (_stopping || (_status != 'thinking' && _approvals.isEmpty)) return;
    setState(() => _stopping = true);
    try {
      await XiApi.I.cancel();
      if (!mounted) return;
      // 取消已被引擎接受：本地先回空闲，status 事件随后对齐，不卡在正在输入
      setState(() {
        _status = 'idle';
      });
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_parallelActive ? '主任务已停下，聊天不受影响' : '已停下')));
    } catch (e) {
      if (mounted) {
        final fe = classifyModelError('$e');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没停下来：${fe.title}')));
      }
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  Future<void> _exportChat() async {
    try {
      await XiAutoLogin.ensure();
      final html = await XiApi.I.exportHtml();
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:T]'), '-')
          .substring(0, 16);
      final name = 'XiCore-$stamp.html';
      final ok = await XiAudio.saveBytes(
          name, 'text/html', base64Encode(utf8.encode(html)));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? '导出好了：$name（已存到手机）' : '没存下来')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出没成：${_humanErr(e)}')));
      }
    }
  }

  bool _voiceApprovalRec = false;
  String _voiceApprovalId = '';

  Future<void> _voiceApproval(String id) async {
    if (!_voiceApprovalRec) {
      XiAudio.startSpeech(
          lang: AppPrefs.I.asrLang.isEmpty ? 'zh-CN' : AppPrefs.I.asrLang);
      final ok = await XiAudio.startRecord();
      if (ok && mounted) {
        setState(() {
          _voiceApprovalRec = true;
          _voiceApprovalId = id;
        });
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('麦克风没允许，说不了话'),
          action:
              SnackBarAction(label: '去设置', onPressed: XiAudio.openAppSettings),
        ));
      }
      return;
    }
    final recId = _voiceApprovalId;
    setState(() => _voiceApprovalRec = false);
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      String? nativeText;
      try {
        nativeText = await XiAudio.stopSpeech()
            .timeout(const Duration(seconds: 4), onTimeout: () => null);
      } catch (_) {}
      final String text;
      if (nativeText != null && nativeText.isNotEmpty) {
        text = nativeText;
      } else {
        final dataUrl = 'data:audio/wav;base64,${base64Encode(bytes)}';
        final am = AppPrefs.I.asrMode;
        text = (await XiApi.I.asr(dataUrl,
                mode: am == 'auto' ? null : am, lang: AppPrefs.I.asrLang))
            .trim();
      }
      // 解析在 voice_approval.dart：双重否定/「不用问了」不能被
      // 裸「不」误判成拒绝，听不出明确决定就请重说，不猜。
      final decision = parseVoiceApproval(text);
      if (decision == null) {
        XiAudio.speakSystem('没听清，请说允许这一次、同类事都行，或者不许');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('没听清是允许还是不许，再说一次或点按钮')));
        }
        return;
      }
      // 回读说清是哪一种，判错了用户当场能听出来。
      XiAudio.speakSystem(switch (decision) {
        'reject' => '好，不许',
        'session' => '好，同类事三十分钟内都行',
        _ => '好，允许这一次',
      });
      await _answerApproval(recId.isEmpty ? id : recId, decision);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('语音没听清：${classifyModelError('$e').title}')));
      }
    }
  }

  Future<void> _answerApproval(String id, String decision) async {
    if (id.isEmpty || _approvalAnswering.contains(id)) return;
    setState(() => _approvalAnswering.add(id));
    try {
      await XiApi.I.answerApproval(id, decision);
      if (!mounted) return;
      setState(() {
        _hadApproval = true;
        _approvals.removeWhere((a) => (a['id'] ?? '').toString() == id);
        if (decision == 'session') _autoAllow = true;
      });
      _loadQueue();
    } catch (e) {
      if (!mounted) return;
      // 404=这条确认已经过期/定案了：撤卡明说，别让它卡死在这儿
      final expired = e is XiApiException && e.statusCode == 404;
      if (expired) {
        setState(() =>
            _approvals.removeWhere((a) => (a['id'] ?? '').toString() == id));
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              expired ? '这个确认已经过期了，卡先撤掉；需要的话它会再问你' : '没传过去：${_humanErr(e)}')));
      _loadApprovals();
    } finally {
      if (mounted) setState(() => _approvalAnswering.remove(id));
    }
  }

  String _toolLabel(String name) => workToolLabel(name);

  Widget _approvalCard(Map<String, dynamic> a, {bool embedded = false}) {
    final xi = context.xi;
    final id = (a['id'] ?? '').toString();
    final tool = (a['toolName'] ?? '').toString();
    var reason = localizedApprovalReason(
        (a['displayReason'] ?? '').toString().isNotEmpty
            ? (a['displayReason']).toString()
            : (a['reason'] ?? '').toString());
    // 普通用户不看命令/路径原文；专业模式才露细节
    if (!AppPrefs.I.professionalMode &&
        (reason.contains('command=') ||
            reason.contains('/root/') ||
            reason.contains('/sdcard/'))) {
      reason = '需要你点头才能继续';
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: xi.soft,
                shape: BoxShape.circle,
              ),
              child:
                  Icon(Icons.front_hand_outlined, size: 16, color: xi.primary),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_toolLabel(tool),
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: xi.text)),
                  if (reason.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(reason,
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (!embedded) const SizedBox(height: 10),
        if (!embedded)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0x33FF8A6B)
                  : const Color(0xB3FFE6D8),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0x3DFFFFFF)
                      : XiBrand.glassFillLight,
                  width: 1),
            ),
            child: Text('等你点头…',
                style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).brightness == Brightness.dark
                        ? XiBrand.warningSoft
                        : XiBrand.warning)),
          ),
        const SizedBox(height: 10),
        // 审批三钮（成品图进度与审批）：允许=主按钮、同类=次按钮、
        // 不许=红色文字，与常用区拉开，不误点。
        Row(
          children: [
            Expanded(
              flex: 2,
              child: XiPrimaryButton(
                label: _approvalAnswering.contains(id) ? '处理中…' : '允许这一次',
                expand: true,
                compact: true,
                onTap: id.isEmpty || _approvalAnswering.contains(id)
                    ? null
                    : () => _answerApproval(id, 'once'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: XiSecondaryButton(
                label: '同类事30分钟内都行',
                expand: true,
                compact: true,
                onTap: id.isEmpty || _approvalAnswering.contains(id)
                    ? null
                    : () => _answerApproval(id, 'session'),
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              onPressed: id.isEmpty || _approvalAnswering.contains(id)
                  ? null
                  : () => _answerApproval(id, 'reject'),
              child: Text('不许',
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: xi.danger)),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('「同类事30分钟内都行」只放行同类事，30分钟后还会再问；其他事照样问你。',
              style: TextStyle(fontSize: 11, color: xi.muted)),
        ),
        if (AppPrefs.I.blindMode)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TidePillButton(
              label: _voiceApprovalRec && _voiceApprovalId == id
                  ? '说完了，点一下识别'
                  : '语音回答：说「可以」或「不行」',
              small: true,
              primary: _voiceApprovalRec && _voiceApprovalId == id,
              onTap: id.isEmpty ? null : () => _voiceApproval(id),
            ),
          ),
      ],
    );
    if (embedded) return content;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TideCard(padding: const EdgeInsets.all(14), child: content),
    );
  }

  String _stepLabel(Map<String, dynamic> s) => localizedWorkStepLabel(s);

  String _stepDetail(Map<String, dynamic> s) {
    final arg = (s['arg'] ?? '').toString();
    final parts = <String>[];
    final sum = localizedStepSummary((s['summary'] ?? '').toString());
    if (sum.isNotEmpty) parts.add(sum);
    // 普通用户只看人话结果，命令/参数原文只给专业模式
    if (!AppPrefs.I.professionalMode) return parts.join('\n');
    final cmd = arg.contains('command=') ? _cmdRe.firstMatch(arg) : null;
    if (cmd != null) {
      final c = cmd.group(1)!.trim();
      if (c.isNotEmpty && c != sum) {
        parts.add(c.length > 160 ? '${c.substring(0, 160)}…' : c);
      }
    } else if (arg.isNotEmpty && !arg.contains('description=')) {
      parts.add(arg.length > 160 ? '${arg.substring(0, 160)}…' : arg);
    }
    return parts.join('\n');
  }

  /// 统一阶段卡：步骤、审批、完成/失败都在一张卡里。
  /// 纯聊天想回复时不占屏（还是打字气泡）；一开始动手（有步骤）、
  /// 等点头、或开了先出方案/自动目标，就换成这张卡看全进度。
  bool get _showWorkCard =>
      _queue.isNotEmpty ||
      _steps.isNotEmpty ||
      _approvals.isNotEmpty ||
      (_status == 'thinking' &&
          (_planActive || _goal != null || _taskCardLatched));

  Widget _stepsCard() {
    // 干活卡缓存：流式 token/审批轮询整页重建时，步骤和审批没变
    // 就返回同一 widget，跳过整张卡（含审批按钮）的 rebuild/layout。
    // 指纹覆盖步骤状态/摘要、审批表、正在提交、语音审批、主题与屏宽。
    final xi = context.xi;
    final key = [
      _status,
      _stopping,
      _taskCardLatched,
      _hadApproval,
      _turnFailed,
      _failedHint,
      _voiceApprovalRec,
      _voiceApprovalId,
      _approvalAnswering.join(','),
      Theme.of(context).brightness,
      MediaQuery.of(context).size.width.round(),
      xi.primary,
      xi.text,
      xi.muted,
      xi.soft,
      xi.line,
      xi.danger,
      xi.onMine,
      AppPrefs.I.blindMode,
      AppPrefs.I.professionalMode,
      AppPrefs.I.language,
      for (final s in _steps)
        '${s['callId']}:${s['name']}:${(s['arg'] ?? '').toString().length}:${s['done']}:${s['ok']}:${s['summary']}',
      jsonEncode(_approvals),
      jsonEncode(_queue),
    ].join('|');
    if (_cachedStepsCard != null && key == _cachedStepsCardKey) {
      return _cachedStepsCard!;
    }
    Map<String, dynamic>? cur;
    for (final s in _steps) {
      if (s['done'] != true) {
        cur = s;
        break;
      }
    }
    final card = WorkProgressCard(
      steps: _steps,
      active: _status == 'thinking',
      currentLabel: cur != null ? _stepLabel(cur) : '',
      waitingApproval: _approvals.isNotEmpty,
      hadApproval: _hadApproval || _approvals.isNotEmpty,
      turnFailed: _turnFailed,
      failedHint: _failedHint,
      onStop: (_status == 'thinking' || _approvals.isNotEmpty)
          ? (_stopping ? null : _stop)
          : null,
      stopping: _stopping,
      queuedTasks: _queue,
      onQueueTask: (_status == 'thinking' || _approvals.isNotEmpty)
          ? _queueNewTaskDialog
          : null,
      onCancelQueued: (q) => _queueAction(q, 'remove'),
      onTap: _steps.isEmpty ? null : _showSteps,
      approvalChild: _approvals.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < _approvals.length; i++) ...[
                  if (i > 0) const SizedBox(height: 14),
                  _approvalCard(_approvals[i], embedded: true),
                ],
              ],
            ),
    );
    _cachedStepsCard = card;
    _cachedStepsCardKey = key;
    return card;
  }

  Widget _retryCard() {
    final xi = context.xi;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: TideCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(Icons.error_outline_rounded,
                      size: 18, color: xi.danger),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_failedTitle.isEmpty ? '这次没回复成' : _failedTitle,
                          style: TextStyle(fontSize: 13, color: xi.text)),
                      if (_failedHint.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(_failedHint,
                              style: TextStyle(
                                  fontSize: 11, height: 1.35, color: xi.muted)),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '知道了',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _failedUserText = null;
                    _failedHint = '';
                    _failedTitle = '';
                    _failedAction = '去检查模型';
                  }),
                  icon: Icon(Icons.close_rounded, size: 16, color: xi.muted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: () {
                    if (_failedAction == '立即压缩') {
                      _compactDialog();
                    } else {
                      Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const ModelPage()));
                    }
                  },
                  child:
                      Text(_failedAction, style: const TextStyle(fontSize: 12)),
                ),
                TidePillButton(
                    label: _retrying ? '重试中…' : '重试',
                    small: true,
                    onTap: _retrying ? null : _retryLast),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showSteps() {
    final xi = context.xi;
    final steps = _steps.reversed.toList();
    showGlassSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            Text('看过程',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700, color: xi.text)),
            const SizedBox(height: 2),
            Text(
              _status == 'thinking'
                  ? '正在处理 · 最新在最上面'
                  : toolStepsSummary(_steps, active: false).sub,
              style: TextStyle(fontSize: 11, color: xi.muted),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        steps[i]['done'] == true
                            ? (steps[i]['ok'] == false
                                ? Icons.cancel_rounded
                                : Icons.check_circle_rounded)
                            : Icons.radio_button_unchecked,
                        size: 16,
                        color: steps[i]['done'] == true
                            ? (steps[i]['ok'] == false ? xi.danger : xi.primary)
                            : xi.muted,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(_stepLabel(steps[i]),
                                    style: TextStyle(
                                        fontSize: 13, color: xi.text)),
                              ),
                              if (steps[i]['done'] == true &&
                                  steps[i]['ok'] == false)
                                Text('没成',
                                    style: TextStyle(
                                        fontSize: 10, color: xi.danger))
                              else if (steps[i]['done'] != true &&
                                  _status != 'thinking')
                                Text('没跑完',
                                    style: TextStyle(
                                        fontSize: 10, color: xi.muted))
                              else if (i == 0 && _status == 'thinking')
                                Text('最新',
                                    style: TextStyle(
                                        fontSize: 10, color: xi.primary)),
                            ],
                          ),
                          if (_stepDetail(steps[i]).isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(_stepDetail(steps[i]),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 11,
                                      height: 1.35,
                                      color: xi.muted)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _planBar() {
    return GestureDetector(
      onTap: _togglePlan,
      child: Container(
        margin: const EdgeInsets.fromLTRB(14, 6, 14, 2),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
            color: context.xi.soft,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: context.xi.line, width: 0.8)),
        child: Row(
          children: [
            Icon(Icons.lightbulb_outline, size: 14, color: context.xi.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                  _planPending
                      ? '先出方案：下一轮生效 · 点这里关'
                      : (_planNative
                          ? '先出方案：先给方案，你批了才动手 · 点这里关'
                          : '先出方案：靠提醒先给方案（不是硬拦截）· 点这里关'),
                  style: TextStyle(fontSize: 12, color: context.xi.primary)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _autoAllowBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 2),
      decoration: BoxDecoration(
          color: context.xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.xi.line, width: 0.8)),
      padding: const EdgeInsets.only(left: 16, right: 6),
      child: Row(
        children: [
          Icon(Icons.lock_open_outlined, size: 16, color: context.xi.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text('同类事已放行，30分钟内不用再点头；其他事照样问你',
                style: TextStyle(fontSize: 12, color: context.xi.muted)),
          ),
          TextButton(
            onPressed: _revokeAutoAllow,
            child: const Text('收回', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _offlineBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 6, 14, 2),
      decoration: BoxDecoration(
          color: context.xi.soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: context.xi.line, width: 0.8)),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.wifi_off_outlined, size: 16, color: context.xi.muted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                _sessionBlocked
                    ? '离线 · 还没连上${CharacterStore.I.profile.name}的会话'
                    : '连不上${CharacterStore.I.profile.name}了，正在重连…',
                style: TextStyle(fontSize: 12, color: context.xi.muted)),
          ),
        ],
      ),
    );
  }

  /// 顶部状态条组：展开时逐条显示 + 一行「收起」；收起后只剩
  /// 一条摘要，点一下展开。没有状态条时什么都不占。
  List<Widget> _topBars() {
    final bars = <Widget>[
      if ((_perm != null && _perm!.isNotEmpty) || _mood != null) _permMoodBar(),
      if (_autoAllow) _autoAllowBar(),
      if (_goal != null && ((_goal!['phase'] ?? '').toString()) != 'cleared')
        _goalBar(),
      if (_planActive) _planBar(),
    ];
    if (bars.isEmpty) return const [];
    final xi = context.xi;
    if (_topBarsCollapsed) {
      return [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _topBarsCollapsed = false),
          child: Container(
            width: double.infinity,
            color: xi.soft,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            child: Row(children: [
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 15, color: xi.muted),
              const SizedBox(width: 4),
              Text('状态条已收起 · 点展开',
                  style: TextStyle(fontSize: 11, color: xi.muted)),
            ]),
          ),
        ),
      ];
    }
    return [
      ...bars,
      Align(
        alignment: Alignment.centerRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _topBarsCollapsed = true),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 12, 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('收起状态条', style: TextStyle(fontSize: 11, color: xi.muted)),
              Icon(Icons.keyboard_arrow_up_rounded, size: 15, color: xi.muted),
            ]),
          ),
        ),
      ),
    ];
  }

  /// 顶部状态胶囊（成品图 A4）：权限 + 此刻心情合成一条整宽胶囊，
  /// 点开去权限页。心情是真实数据，没拉到就不写，不编。
  Widget _permMoodBar() {
    final xi = context.xi;
    final p = _perm ?? '';
    final permText = switch (p) {
      'read-only' => '只看看',
      'workspace-write' => '先问我再动',
      'danger-full-access' => '放手干',
      _ => '权限状态还没确认',
    };
    final moodParts = [
      if ((_mood?['mood'] ?? '').isNotEmpty) _mood!['mood']!,
      if ((_mood?['energy'] ?? '').isNotEmpty) _mood!['energy']!,
    ];
    final text = [
      permText,
      if (moodParts.isNotEmpty && !AppPrefs.I.simpleMode)
        '此刻 ${moodParts.join(' · ')}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
      child: Semantics(
        button: true,
        label: '$text，点开看权限',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const PermissionPage()),
            );
            _loadPerm();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              gradient: xiGlassGradient(
                  dark: Theme.of(context).brightness == Brightness.dark,
                  tier: XiGlassTier.capsule),
              borderRadius: BorderRadius.circular(999),
              border: xiGlassBorder(
                  dark: Theme.of(context).brightness == Brightness.dark,
                  tier: XiGlassTier.capsule),
            ),
            child: Row(children: [
              Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                      color: p == 'danger-full-access'
                          ? XiBrand.warning
                          : XiBrand.teal,
                      shape: BoxShape.circle)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: xi.muted)),
              ),
              Icon(Icons.chevron_right, size: 17, color: xi.muted),
            ]),
          ),
        ),
      ),
    );
  }

  /// 表情面板（成品图）：常用表情 20 个真 emoji，点一个插进输入框
  /// 光标处、面板不关可以连点；底部退格删字、发送直接发。
  void _showEmojiPanel() {
    const emojis = [
      '😀',
      '😂',
      '🥰',
      '😍',
      '😎',
      '🤔',
      '😴',
      '😭',
      '😡',
      '👍',
      '👏',
      '🙏',
      '❤️',
      '🔥',
      '🎉',
      '🐳',
      '🌙',
      '⭐',
      '🍀',
      '💡',
    ];
    void insert(String e) {
      final sel = _controller.selection;
      final text = _controller.text;
      final at = sel.isValid ? sel.start : text.length;
      final end = sel.isValid ? sel.end : text.length;
      _controller.value = TextEditingValue(
        text: text.replaceRange(at, end, e),
        selection: TextSelection.collapsed(offset: at + e.length),
      );
    }

    showGlassSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Text('常用表情',
                    style: TextStyle(fontSize: 13, color: ctx.xi.muted)),
                const Spacer(),
                IconButton(
                  tooltip: '收起表情',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(ctx),
                  icon: Icon(Icons.keyboard_arrow_down,
                      size: 20, color: ctx.xi.muted),
                ),
              ]),
              GridView.count(
                crossAxisCount: 5,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                children: [
                  for (final e in emojis)
                    Semantics(
                      button: true,
                      label: '表情 $e',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => insert(e),
                        child: Center(
                            child:
                                Text(e, style: const TextStyle(fontSize: 30))),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(children: [
                XiSecondaryButton(
                  label: '退格',
                  icon: Icons.backspace_outlined,
                  onTap: () {
                    final text = _controller.text;
                    if (text.isEmpty) return;
                    // 按码点删并带走变体选择符，emoji 不删半个
                    final runes = text.runes.toList();
                    runes.removeLast();
                    while (runes.isNotEmpty &&
                        (runes.last == 0xFE0F || runes.last == 0x200D)) {
                      runes.removeLast();
                      if (runes.isNotEmpty) runes.removeLast();
                    }
                    final next = String.fromCharCodes(runes);
                    _controller.value = TextEditingValue(
                      text: next,
                      selection: TextSelection.collapsed(offset: next.length),
                    );
                  },
                ),
                const Spacer(),
                XiPrimaryButton(
                  label: '发送',
                  onTap: () {
                    Navigator.pop(ctx);
                    _sendFromBar();
                  },
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Map<String, dynamic>? _quoteJson() {
    final q = _quote;
    if (q == null || q.text.trim().isEmpty) return null;
    return {'id': q.id, 'text': q.text, 'role': q.role};
  }

  Widget _pendingBar() {
    final xi = context.xi;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: xi.soft,
        borderRadius: BorderRadius.circular(24),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.6), width: 1),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final a in _pendingAtts) ...[
              _pendingChip(a),
              const SizedBox(width: 8),
            ],
            GestureDetector(
              onTap: _showAttachMenu,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: xi.surface,
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.7)),
                ),
                child: Icon(Icons.add, size: 18, color: xi.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pendingChip(Map<String, dynamic> a) {
    final xi = context.xi;
    final kind = (a['kind'] ?? '').toString();
    final id = (a['id'] ?? '').toString();
    final name = (a['name'] ?? '附件').toString();
    final isImg =
        kind == 'image' || (a['mime'] ?? '').toString().startsWith('image/');
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: xi.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.7)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isImg && id.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    '${XiApi.base}/api/att?id=$id',
                    headers: {'cookie': XiApi.I.cookie ?? ''},
                    width: 32,
                    height: 32,
                    cacheWidth: 96, // 缩略图别把原图整张解码进内存
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        Icon(Icons.image_outlined, size: 18, color: xi.primary),
                  ),
                )
              else
                Icon(
                    kind == 'voice'
                        ? Icons.graphic_eq
                        : Icons.insert_drive_file_outlined,
                    size: 16,
                    color: xi.primary),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Text(
                    (a['size'] as num?) != null && (a['size'] as num) > 0
                        ? '$name · ${AttachmentSize.human(a['size'] as num)}'
                        : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: xi.text)),
              ),
            ],
          ),
        ),
        Positioned(
          right: -6,
          top: -6,
          child: GestureDetector(
            onTap: () => setState(() => _pendingAtts.remove(a)),
            child: Container(
              width: 18,
              height: 18,
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: xi.danger),
              child: const Icon(Icons.close, size: 12, color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  /// 引用条（贴输入栏上方）：谁说的 + 原文摘要，点 × 取消引用。
  Widget _quoteBar() {
    final q = _quote!;
    final xi = context.xi;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
          color:
              xiOverlaySurface(Theme.of(context).brightness == Brightness.dark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: xi.line, width: 0.8)),
      child: Row(
        children: [
          Container(
              width: 3,
              height: 32,
              decoration: BoxDecoration(
                  color: XiBrand.teal, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    q.role == 'user'
                        ? '引用我说的'
                        : '引用${CharacterStore.I.profile.name}说的',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: xi.primary)),
                const SizedBox(height: 2),
                Text(displayChatText(q.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: xi.muted)),
              ],
            ),
          ),
          IconButton(
            tooltip: '取消引用',
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _quote = null),
            icon: Icon(Icons.close, size: 17, color: xi.muted),
          ),
        ],
      ),
    );
  }

  /// 顶栏更多菜单（成品图）：常用在前（权限/导出/收藏/刷新），
  /// 高级功能（先出方案/自动目标/上下文）折叠收纳、开着标状态，
  /// 删除聊天最后红色隔离。规矩由 showXiMenuSheet 保证。
  void _showMoreMenu() {
    showXiMenuSheet(context, actions: [
      XiMenuAction(
        icon: Icons.verified_user_outlined,
        label: '权限',
        subtitle: '它能动什么、什么要先问你',
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const PermissionPage()))
            .then((_) => _loadPerm()),
      ),
      XiMenuAction(
        icon: Icons.save_alt_rounded,
        label: '导出聊天记录',
        onTap: _exportChat,
      ),
      XiMenuAction(
        icon: Icons.star_border_rounded,
        label: '我的收藏',
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const FavoritesPage())),
      ),
      XiMenuAction(
        icon: Icons.refresh_rounded,
        label: '刷新',
        onTap: _refreshSession,
      ),
      XiMenuAction(
        icon: Icons.fact_check_outlined,
        label: '先出方案',
        subtitle: _planActive && !_planNative ? '靠提醒先给方案，不是硬拦截' : '先给方案，你批了才动手',
        state: _planPending ? '下一轮生效' : (_planActive ? '开着' : null),
        stateOn: _planActive || _planPending,
        advanced: true,
        onTap: _togglePlan,
      ),
      XiMenuAction(
        icon: Icons.flag_outlined,
        label: '自动目标',
        subtitle: _goalAvailable ? '设个目标，让它自己接着做' : '当前引擎还不支持，升级运行环境后可用',
        state: _goal != null ? '进行中' : (_goalAvailable ? null : '暂不可用'),
        stateOn: _goal != null,
        advanced: true,
        // 不可用也点得开说明弹窗，不装死
        onTap: _goalDialog,
      ),
      XiMenuAction(
        icon: Icons.compress_rounded,
        label: '上下文与压缩',
        subtitle: '聊天太长时整理记忆，省额度',
        advanced: true,
        onTap: _compactDialog,
      ),
      XiMenuAction(
        icon: Icons.delete_outline_rounded,
        label: '删除聊天',
        subtitle: '只删这个聊天的记录，角色和记忆不删',
        danger: true,
        onTap: _deleteCurrentChat,
      ),
    ]);
  }

  /// 输入栏发送：正在干活/等点头时走并行聊天立即回复，主任务不停；
  /// 空闲时走主会话，保留完整上下文。
  void _sendFromBar() {
    if (_busy) return;
    if (_status == 'thinking' || _approvals.isNotEmpty) {
      _sendParallel();
    } else {
      _send();
    }
  }

  void _showAttachMenu() {
    showGlassSheet<void>(
      context: context,
      builder: (ctx) => ChatAttachMenuSheet(onAction: (action) {
        switch (action) {
          case 'image':
          case 'video':
          case 'file':
            _pickAttachment(action);
          case 'camera':
            _takePhoto();
          case 'browser':
            _openBrowser();
          case 'gen-image':
            _generateMedia('image');
          case 'gen-video':
            _generateMedia('video');
        }
      }),
    );
  }

  Future<void> _openBrowser() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BrowserPage(
        onSendToCharacter: (text) {
          // 只回填输入框，用户确认后再发，不替用户直接发送
          final cur = _controller.text.trim();
          _controller.text = cur.isEmpty ? text : '$cur\n\n$text';
          _controller.selection =
              TextSelection.collapsed(offset: _controller.text.length);
        },
      ),
    ));
  }

  /// 生成图片/视频：真生成完附件放进输入框，和相册选图一样确认再发。
  Future<void> _generateMedia(String kind) async {
    if (_pendingAtts.length >= 8) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('一次最多带 8 个附件')));
      return;
    }
    final att = await showMediaGenerateDialog(context, kind);
    if (!mounted || att == null || (att['id'] ?? '').toString().isEmpty) {
      return;
    }
    setState(() => _pendingAtts.add(att));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(kind == 'video' ? '视频生成好了，已放进输入框' : '图片生成好了，已放进输入框')));
  }

  /// 图片发送前压缩：长边压到 1600 再编码；压完不比原图小就用原图，
  /// 不假装压了。返回 (base64, mime, 压缩后字节) 或 null=压不了用原图。
  Future<(String, String, int)?> _compressImage(String b64) async {
    try {
      final bytes = base64Decode(b64);
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1600);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      if (img.width <= 1600 && bytes.length < 800 * 1024) return null;
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final out = data.buffer.asUint8List();
      if (out.length >= bytes.length) return null;
      return (base64Encode(out), 'image/png', out.length);
    } catch (_) {
      return null; // 压不了就原图发，不挡发送
    }
  }

  Future<void> _pickAttachment(String kind) async {
    Map<String, dynamic>? f;
    try {
      f = await XiPicker.pick(kind);
    } on XiPickerException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('没选上：${_humanErr(e)}')));
      }
      return;
    }
    if (f == null || !mounted) return;
    await _attachPicked(f, kind);
  }

  /// 拍照（成品图附件面板）：先讲清会打开系统相机、照片只放进
  /// 输入框确认后才发、不需要给 XiCore 相机权限；被拒/没相机
  /// 给去相册的退路。拍完走和相册选图同一条压缩上传流程。
  Future<void> _takePhoto() async {
    final go = await showGlassDialog<bool>(
      context: context,
      builder: (ctx) => XiDialog(
        icon: Icons.photo_camera_outlined,
        title: const Text('拍照'),
        content: Text(
            '会打开手机相机拍一张，照片先放进输入框，你确认后才发出去。'
            '用的是系统相机，不用给 XiCore 开相机权限。',
            style: TextStyle(fontSize: 13, height: 1.5, color: ctx.xi.text)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('先不')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('去拍照')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    Map<String, dynamic>? f;
    try {
      f = await XiCamera.takePhoto();
    } on XiCameraException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.message),
        action: e.denied
            ? SnackBarAction(
                label: '去相册', onPressed: () => _pickAttachment('image'))
            : null,
      ));
      return;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('没拍成：${_humanErr(e)}'),
          action: SnackBarAction(
              label: '去相册', onPressed: () => _pickAttachment('image')),
        ));
      }
      return;
    }
    if (f == null || !mounted) return; // 取消拍照，什么都不做
    await _attachPicked(f, 'image');
  }

  /// 选好/拍好的附件统一处理：大小检查、图片压缩确认、上传待发。
  Future<void> _attachPicked(Map<String, dynamic> f, String kind) async {
    var name = (f['name'] ?? 'file').toString();
    var mime = (f['mime'] ?? 'application/octet-stream').toString();
    var b64 = (f['base64'] ?? '').toString();
    if (b64.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这个文件读不出来，没加上，换一个试试')));
      return;
    }
    if (_pendingAtts.length >= 8) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('一次最多带 8 个附件')));
      return;
    }
    // 文件大小提前提示：上传前就算好，超上限直接拦、大文件先确认，
    // 不等传半天被引擎拒。
    final sizeBytes = AttachmentSize.bytesFromBase64(b64);
    if (sizeBytes > AttachmentSize.pickerLimitBytes) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '这个文件 ${AttachmentSize.human(sizeBytes)}，超过上限 ${AttachmentSize.human(AttachmentSize.pickerLimitBytes)}，发不了，换个小一点的')));
      return;
    }
    final isImage = kind == 'image' || mime.startsWith('image/');
    if (isImage && sizeBytes > 800 * 1024) {
      final compressed = await _compressImage(b64);
      if (!mounted) return;
      if (compressed != null) {
        final choice = await showGlassDialog<String>(
          context: context,
          builder: (ctx) => XiDialog(
            title: const Text('图片有点大'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(base64Decode(compressed.$1),
                      height: 160, fit: BoxFit.cover),
                ),
                const SizedBox(height: 10),
                Text(
                    '原图 ${AttachmentSize.human(sizeBytes)}，压缩后 ${AttachmentSize.human(compressed.$3)}（长边 1600，看着基本一样、发得快也省额度）',
                    style: TextStyle(
                        fontSize: 12, height: 1.4, color: ctx.xi.text)),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, 'original'),
                  child: const Text('原图发送')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, 'compressed'),
                  child: const Text('压缩后发送')),
            ],
          ),
        );
        if (!mounted || choice == null) return;
        if (choice == 'compressed') {
          b64 = compressed.$1;
          mime = compressed.$2;
          if (!name.toLowerCase().endsWith('.png')) name = '$name.png';
        }
      }
    } else if (sizeBytes > AttachmentSize.warnBytes) {
      final ok = await showGlassDialog<bool>(
        context: context,
        builder: (ctx) => XiDialog(
          title: const Text('文件比较大'),
          content: Text(
              '这个文件 ${AttachmentSize.human(sizeBytes)}，上传要等一会儿，也更费流量。还要发吗？',
              style: TextStyle(fontSize: 12, height: 1.4, color: ctx.xi.text)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('先不发')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('还是发')),
          ],
        ),
      );
      if (!mounted || ok != true) return;
    }
    setState(() {
      _busy = true;
      _uploadingName = name;
    });
    try {
      final att = await XiApi.I.upload(name: name, mime: mime, base64Data: b64);
      if (!mounted) return;
      setState(() => _pendingAtts.add(att));
      if (!AppPrefs.I.attachHintSeen) {
        AppPrefs.I.setAttachHintSeen();
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已放进输入框，可以继续打字或说话一起发')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '${kind == 'video' ? '视频' : kind == 'image' ? '图片' : '文件'}没加上：${_humanErr(e)}')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _uploadingName = null;
        });
      }
    }
  }

  /// 顶栏状态胶囊：连接状态只认 EngineStatus，有 cookie 不等于已连接。
  (String, Color, IconData) _statusCapsule(bool typing) {
    final xi = context.xi;
    if (_recording)
      return (
        _speechPartial.isEmpty ? '正在听…' : _speechPartial,
        xi.danger,
        Icons.mic_rounded
      );
    if (_sessionBlocked)
      return ('离线 · 会话还没连上', xi.danger, Icons.wifi_off_rounded);
    if (_offline || EngineStatus.I.isOffline)
      return ('离线 · 重连中', xi.danger, Icons.wifi_off_rounded);
    if (_engineWaiting) return ('引擎启动中', xi.muted, Icons.hourglass_top_rounded);
    if (_stopping) return ('正在停下…', xi.muted, Icons.stop_circle_outlined);
    // 等点头时不是在输入：顶栏照成品图显示已连接，进度卡里写等你点头
    if (_approvals.isNotEmpty && EngineStatus.I.isConnected)
      return ('已连接', XiBrand.mint, Icons.circle);
    if (typing) return ('正在输入…', xi.primary, Icons.more_horiz_rounded);
    if (EngineStatus.I.isConnected) return ('已连接', XiBrand.mint, Icons.circle);
    if (EngineStatus.I.isChecking)
      return ('连接中', xi.muted, Icons.hourglass_top_rounded);
    return ('还没连上', xi.muted, Icons.circle_outlined);
  }

  @override
  Widget build(BuildContext context) {
    if (_needPin || _engineWaiting) return _pinView();
    final thinking = _status == 'thinking';
    final typing = thinking || _revealActive > 0;
    // 行表每次 build 都要过一遍全部已加载消息（流式 80ms 一帧），
    // 所以这里只做整数比较：5 分钟间隔用毫秒差、跨天用缓存的
    // 当天边界，不再每条消息都构造 DateTime（口径与旧版一致：
    // 首条/间隔>=5分钟/跨天才出时间行）。
    final rows = <_Row>[];
    final nowForFmt = DateTime.now();
    int? lastMs;
    var dayStartMs = 0;
    var nextDayMs = 0;
    for (final m in _msgs) {
      if (m.time > 0) {
        if (lastMs == null ||
            m.time - lastMs >= 300000 ||
            m.time >= nextDayMs ||
            m.time < dayStartMs) {
          rows.add(_Row.time(_fmtTime(m.time, now: nowForFmt)));
          final t = DateTime.fromMillisecondsSinceEpoch(m.time);
          final dayStart = DateTime(t.year, t.month, t.day);
          dayStartMs = dayStart.millisecondsSinceEpoch;
          nextDayMs =
              DateTime(t.year, t.month, t.day + 1).millisecondsSinceEpoch;
          // 间隔从上一个时间行算（与旧口径一致），不是从上一条消息算
          lastMs = m.time;
        }
      }
      if (m.role == 'system') {
        rows.add(_Row.system(m.text));
        continue;
      }
      final parts = m.role == 'assistant' ? _parts[m.id] : null;
      if (parts != null) {
        final n = (_shown[m.id] ?? parts.length).clamp(0, parts.length);
        for (var i = 0; i < n; i++) {
          rows.add(_Row(m, parts[i], i == parts.length - 1, i));
        }
      } else {
        rows.add(_Row(m, null, true));
      }
    }
    final extras = <Widget>[
      if (_showWorkCard) _stepsCard(),
      if (_failedUserText != null && _status != 'thinking') _retryCard(),
      if (thinking &&
          !_showWorkCard &&
          _revealActive == 0 &&
          (_msgs.isEmpty ||
              _msgs.last.role == 'user' ||
              (_msgs.last.role == 'assistant' &&
                  (_shown[_msgs.last.id] ?? 1) == 0)))
        _typing(),
    ];
    // 行 key 去重：时间/系统行可能同文案，重复 key 会让列表报错。
    // 同时建 key->下标索引：findChildIndexCallback 以前每找一个孩子
    // 就全表扫一遍，往顶部插分页时是 O(n²)。
    final rowKeys = <String>[];
    final rowIndexByKey = <String, int>{};
    final seenKeys = <String, int>{};
    for (var i = 0; i < rows.length; i++) {
      final base = rows[i].rowKey;
      final n = seenKeys[base] ?? 0;
      seenKeys[base] = n + 1;
      final key = n == 0 ? base : '$base#$n';
      rowKeys.add(key);
      rowIndexByKey[key] = i;
    }
    // 气泡缓存只留当前行表的，分页/删消息后不越积越多
    if (_bubbleCache.length > rows.length + 64) {
      _bubbleCache.removeWhere((k, _) => !rowIndexByKey.containsKey(k));
    }
    // 排队标签：离线队列只读一次（以前每条待发气泡 build 都读文件）
    final queuedIds = _msgs.any((m) => m.pending)
        ? OutboxStore.forSession(_sessionId)
            .map((e) => (e['localId'] ?? '').toString())
            .toSet()
        : const <String>{};
    return GlassRoot(
        child: Scaffold(
      // 输入栏贴键盘：关 resize，XiChatComposer 跟 viewInsets 走，
      // 键盘弹起不跳、不闪白边（成品图聊天-键盘弹起）。
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 64,
        titleSpacing: Navigator.of(context).canPop() ? 0 : 16,
        title: GestureDetector(
          onDoubleTap: _patPat,
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CharacterAvatar(
                      character: CharacterStore.I.profile, size: 42),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: _statusCapsule(typing).$2,
                        shape: BoxShape.circle,
                        border: Border.all(color: XiBrand.deepSea, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(CharacterStore.I.profile.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 17,
                            height: 1.15,
                            color: context.xi.text)),
                    Text(_statusCapsule(typing).$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: 12, color: context.xi.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          Tooltip(
              message: '搜聊天记录',
              child: XiIconButton(Icons.search_rounded,
                  label: '搜聊天记录', onTap: _searchChat)),
          Tooltip(
              message: '语音聊天',
              child: XiIconButton(Icons.call_outlined,
                  label: '语音聊天', onTap: () => VoiceCallSession.open(context))),
          Tooltip(
              message: '更多',
              child: XiIconButton(Icons.more_horiz,
                  label: '更多', onTap: _showMoreMenu)),
          const SizedBox(width: 12),
        ],
      ),
      body: Stack(
        children: [
          if (_patNotice != null)
            Positioned(
              top: 10,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    // 浮在消息之上的提示用实色底，xi.surface 深色下
                    // 只有 12% 白，压在气泡上看不清（同顶部横幅）。
                    decoration: BoxDecoration(
                      color: xiOverlaySurface(
                          Theme.of(context).brightness == Brightness.dark),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                          color: XiBrand.cyan.withValues(alpha: 0.55),
                          width: 1),
                    ),
                    child: Text(_patNotice!,
                        style: TextStyle(fontSize: 12, color: context.xi.text)),
                  ),
                ),
              ),
            ),
          Column(
            children: [
              ..._topBars(),
              if (_offline) _offlineBar(),
              if (_historyLoadFailed && rows.isNotEmpty)
                Container(
                  width: double.infinity,
                  color: context.xi.soft,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline_rounded,
                          size: 16, color: context.xi.danger),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text('聊天记录没加载全：$_historyLoadError。先显示已有的，点重试补齐',
                            style: TextStyle(
                                fontSize: 12, color: context.xi.muted)),
                      ),
                      TextButton(
                        onPressed: _sessionRetrying ? null : _refreshSession,
                        child: Text(_sessionRetrying ? '重试中…' : '重试',
                            style: const TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _sessionBlocked
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 36),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.wifi_off_rounded,
                                  size: 34, color: context.xi.muted),
                              const SizedBox(height: 12),
                              Text('还没连上${CharacterStore.I.profile.name}的会话',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: context.xi.text)),
                              const SizedBox(height: 6),
                              Text('怕串到其他角色，先不显示旧记录。连上后点重试，就会打开这个角色的聊天。',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 12,
                                      height: 1.5,
                                      color: context.xi.muted)),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: 160,
                                child: TidePillButton(
                                  label: _sessionRetrying ? '重试中…' : '重试',
                                  onTap:
                                      _sessionRetrying ? null : _refreshSession,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : rows.isEmpty
                        ? (_historyLoadFailed
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 36),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.cloud_off_rounded,
                                          size: 34, color: context.xi.muted),
                                      const SizedBox(height: 12),
                                      Text('聊天记录没加载出来',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                              color: context.xi.text)),
                                      const SizedBox(height: 6),
                                      Text(
                                          '$_historyLoadError。这不是空聊天，记录还在，点重试再拉一次。',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontSize: 12,
                                              height: 1.5,
                                              color: context.xi.muted)),
                                      const SizedBox(height: 16),
                                      SizedBox(
                                        width: 160,
                                        child: TidePillButton(
                                          label:
                                              _sessionRetrying ? '重试中…' : '重试',
                                          onTap: _sessionRetrying
                                              ? null
                                              : _refreshSession,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : (_historyLoading && !_everLoaded) ||
                                    !_sessionReady
                                ? Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: context.xi.primary)),
                                        const SizedBox(height: 10),
                                        Text('正在加载聊天记录…',
                                            style: TextStyle(
                                                color: context.xi.muted)),
                                      ],
                                    ),
                                  )
                                : Center(
                                    child: Text(
                                        '和${CharacterStore.I.profile.name}说句话吧',
                                        style: TextStyle(
                                            color: context.xi.muted))))
                        : ListView.builder(
                            cacheExtent: 400,
                            controller: _scroll,
                            findChildIndexCallback: (key) {
                              if (key is! ValueKey<String>) return null;
                              final idx = rowIndexByKey[key.value];
                              if (idx == null) return null;
                              return idx + (_loadingOlder ? 1 : 0);
                            },
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 110),
                            itemCount: rows.length +
                                extras.length +
                                (_loadingOlder ? 1 : 0),
                            itemBuilder: (_, i) {
                              if (_loadingOlder && i == 0) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Center(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: context.xi.primary)),
                                        const SizedBox(width: 6),
                                        Text('正在加载更早的消息…',
                                            style: TextStyle(
                                                fontSize: 11,
                                                color: context.xi.muted)),
                                      ],
                                    ),
                                  ),
                                );
                              }
                              final idx = i - (_loadingOlder ? 1 : 0);
                              if (idx >= rows.length)
                                return extras[idx - rows.length];
                              final r = rows[idx];
                              if (r.msg == null) {
                                return KeyedSubtree(
                                    key: ValueKey(rowKeys[idx]),
                                    child: r.system
                                        ? _systemLine(r.timeLabel ?? '')
                                        : _timeLabel(r.timeLabel ?? ''));
                              }
                              // 外层稳定 key 供列表复用；附件行内层
                              // 仍挂 _keyFor，跳到消息定位靠它找位置。
                              return KeyedSubtree(
                                  key: ValueKey(rowKeys[idx]),
                                  child: KeyedSubtree(
                                      key:
                                          r.showAtt ? _keyFor(r.msg!.id) : null,
                                      child: _cachedBubble(
                                          rowKeys[idx], r, queuedIds)));
                            },
                          ),
              ),
            ],
          ),
          if (_recording) _recordingOverlay(),
          // 未读定位胶囊（成品图）：居中玻璃 + 红点数字，点跳第一条
          if (_firstUnreadId != null && _firstUnreadCount > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.of(context).padding.bottom + 96,
              child: Center(
                child: Semantics(
                  button: true,
                  label: '$_firstUnreadCount 条未读，点这里定位',
                  child: GestureDetector(
                    onTap: () {
                      final target = _msgs
                          .where((m) => m.id == _firstUnreadId)
                          .firstOrNull;
                      setState(() {
                        _firstUnreadId = null;
                        _firstUnreadCount = 0;
                      });
                      if (target != null) _jumpToMessage(target);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 9),
                      decoration: BoxDecoration(
                        color: xiOverlaySurface(
                            Theme.of(context).brightness == Brightness.dark),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: context.xi.line, width: 0.8),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black.withValues(alpha: 0.3),
                              blurRadius: 12,
                              offset: const Offset(0, 4))
                        ],
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.arrow_upward,
                            size: 15, color: context.xi.primary),
                        const SizedBox(width: 6),
                        Text('$_firstUnreadCount 条未读 · 点这里定位',
                            style: TextStyle(
                                fontSize: 13, color: context.xi.text)),
                        const SizedBox(width: 8),
                        Container(
                          constraints:
                              const BoxConstraints(minWidth: 18, minHeight: 18),
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              color: XiGlass.stop,
                              borderRadius: BorderRadius.circular(999)),
                          child: Text(
                              _firstUnreadCount > 99
                                  ? '99+'
                                  : '$_firstUnreadCount',
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          if (_showJump)
            Positioned(
              right: 12,
              bottom: MediaQuery.of(context).padding.bottom + 96,
              child: Material(
                color: context.xi.surface,
                elevation: 3,
                shape: StadiumBorder(
                    side: BorderSide(color: context.xi.line, width: 0.6)),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => _toBottom(),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.keyboard_arrow_down,
                            size: 18, color: context.xi.primary),
                        const SizedBox(width: 2),
                        Text('最新',
                            style: TextStyle(
                                fontSize: 12, color: context.xi.primary)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      // 输入区（成品图）：整宽胶囊，语音/表情/附件/发送键全在栏内；
      // 引用/待发附件/排队/上传进度贴在栏上方。
      bottomNavigationBar: XiChatComposer(
        above: (_queue.isEmpty &&
                _uploadingName == null &&
                _pendingAtts.isEmpty &&
                _quote == null)
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_queue.isNotEmpty) _queueBar(),
                  if (_uploadingName != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                        color: xiOverlaySurface(
                            Theme.of(context).brightness == Brightness.dark),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: context.xi.line, width: 0.8),
                      ),
                      child: Row(children: [
                        SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: context.xi.primary)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('正在上传 $_uploadingName…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12.5, color: context.xi.text)),
                        ),
                      ]),
                    ),
                  if (_pendingAtts.isNotEmpty) _pendingBar(),
                  if (_quote != null) _quoteBar(),
                ],
              ),
        bar: Listener(
          // 上滑取消：按住说话时手指上滑超过 60 就武装取消，
          // 松手时 _stopRecordSend 先看这个标记丢弃录音。
          onPointerDown: (e) => _recordStartY = e.position.dy,
          onPointerMove: (e) {
            if (!_recording || _recordStartY == null) return;
            final armed = _recordStartY! - e.position.dy > 60;
            if (armed != _recordCancelArmed) {
              setState(() => _recordCancelArmed = armed);
            }
          },
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (_, value, __) => XiChatInputBar(
              controller: _controller,
              focusNode: _inputFocus,
              hint: '说点什么…',
              canSend: value.text.trim().isNotEmpty || _pendingAtts.isNotEmpty,
              voiceMode: _voiceMode,
              voiceHoldLabel: _recording
                  ? (_recordCancelArmed ? '松开取消' : '松开发送，上滑取消')
                  : '按住说话',
              onSend: _sendFromBar,
              onVoiceToggle: () {
                setState(() => _voiceMode = !_voiceMode);
                if (!_voiceMode) _inputFocus.requestFocus();
              },
              onEmoji: _showEmojiPanel,
              onAttach: _showAttachMenu,
              onVoiceHoldStart: (_) => _startRecord(),
              onVoiceHoldEnd: (_) => _stopRecordSend(),
            ),
          ),
        ),
      ),
    ));
  }

  /// 录音浮层（成品图聊天-按住说话）：红麦克风 + 秒数 + 松开发送，
  /// 上滑武装取消时变「松开取消」。秒数是真实计时。
  Widget _recordingOverlay() {
    final xi = context.xi;
    final mm = _recordSec ~/ 60;
    final ss = (_recordSec % 60).toString().padLeft(2, '0');
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Container(
            width: 190,
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
            decoration: BoxDecoration(
              color: xiOverlaySurface(
                  Theme.of(context).brightness == Brightness.dark),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: xi.line, width: 0.8),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.4),
                    blurRadius: 24,
                    offset: const Offset(0, 8))
              ],
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _recordCancelArmed ? xi.muted : XiGlass.stop,
                ),
                child: const Icon(Icons.mic, size: 32, color: Colors.white),
              ),
              const SizedBox(height: 14),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                          color: XiGlass.stop, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                  Text('正在录音  $mm:$ss',
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: xi.text)),
                ]),
              ),
              const SizedBox(height: 6),
              Text(_recordCancelArmed ? '松开取消，不发了' : '松开发送',
                  style: TextStyle(fontSize: 13, color: xi.muted)),
              const SizedBox(height: 10),
              Divider(height: 1, color: xi.line),
              const SizedBox(height: 10),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.keyboard_arrow_up, size: 16, color: xi.muted),
                const SizedBox(width: 4),
                Text('上滑取消', style: TextStyle(fontSize: 12.5, color: xi.muted)),
              ]),
              if (_speechPartial.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(_speechPartial,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: xi.primary)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  String _fmtTime(int ms, {DateTime? now}) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    now ??= DateTime.now();
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return '$hh:$mm';
    }
    return '${d.month}/${d.day} $hh:$mm';
  }

  Widget _systemLine(String label) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 24),
        child: Text(label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: context.xi.danger)),
      ),
    );
  }

  Widget _timeLabel(String label) {
    final wave = _MiniWave(color: context.xi.line);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 34, height: 8, child: CustomPaint(painter: wave)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(label,
                  style: TextStyle(fontSize: 11, color: context.xi.muted)),
            ),
            SizedBox(width: 34, height: 8, child: CustomPaint(painter: wave)),
          ],
        ),
      ),
    );
  }

  /// 角色帮调声音提议卡：用户点确认才真保存（沿用已配的服务地址/钥匙，
  /// 只换音色 ID/模型），保存后回读验证并真合成试听播放。
  Widget _voiceProposalCard(_Msg m) {
    final xi = context.xi;
    final voice = (m.voiceProposal!['voice'] ?? '').toString();
    final model = (m.voiceProposal!['model'] ?? '').toString();
    final key = '${m.id}|$voice';
    final state = _voiceProposalState[key] ?? '';
    return Container(
      margin: const EdgeInsets.only(top: 2, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.74),
      decoration: BoxDecoration(
        color: xi.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: xi.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('帮你把音色 ID 填成这个？',
            style: TextStyle(
                fontSize: 13, fontWeight: FontWeight.w600, color: xi.text)),
        const SizedBox(height: 4),
        SelectableText(model.isEmpty ? voice : '$voice（模型 $model）',
            style: TextStyle(fontSize: 12, color: xi.muted)),
        const SizedBox(height: 8),
        if (state == 'done')
          Text('已保存，试听在上面播放了；不喜欢再让我换',
              style: TextStyle(fontSize: 12, color: xi.muted))
        else if (state == 'dismissed')
          Text('好，没改', style: TextStyle(fontSize: 12, color: xi.muted))
        else
          Row(mainAxisSize: MainAxisSize.min, children: [
            FilledButton(
              onPressed: state == 'busy' ? null : () => _applyVoiceProposal(m),
              child: Text(state == 'busy' ? '保存试听中…' : '确认保存并试听'),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: state == 'busy'
                  ? null
                  : () =>
                      setState(() => _voiceProposalState[key] = 'dismissed'),
              child: const Text('不用'),
            ),
          ]),
      ]),
    );
  }

  Future<void> _applyVoiceProposal(_Msg m) async {
    final voice = (m.voiceProposal!['voice'] ?? '').toString().trim();
    final model = (m.voiceProposal!['model'] ?? '').toString().trim();
    final key = '${m.id}|$voice';
    void snack(String msg) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }

    setState(() => _voiceProposalState[key] = 'busy');
    try {
      final cfg = await XiApi.I.voice(force: true);
      final tts = cfg['tts'] is Map
          ? Map<String, dynamic>.from(cfg['tts'] as Map)
          : <String, dynamic>{};
      final provider = (tts['provider'] ?? '').toString();
      final base = (tts['baseURL'] ?? '').toString();
      if ((provider != 'openai' && provider != 'breeze') || base.isEmpty) {
        setState(() => _voiceProposalState.remove(key));
        snack('还没添加自定义声音：先去「语音 → 自定义声音」选好服务、填好钥匙（要你自己填），再回来点确认');
        return;
      }
      final useModel =
          model.isNotEmpty ? model : (tts['model'] ?? '').toString();
      await XiApi.I.voiceSave({
        'kind': 'tts',
        'provider': provider,
        'baseURL': base,
        'model': useModel,
        'voice': voice,
        'apiKey': '',
        'speed': AppPrefs.I.ttsSpeed,
      });
      // 回读验证真存上了
      final back = await XiApi.I.voice(force: true);
      final backTts = back['tts'] is Map
          ? Map<String, dynamic>.from(back['tts'] as Map)
          : <String, dynamic>{};
      if ((backTts['voice'] ?? '').toString() != voice ||
          (backTts['model'] ?? '').toString() != useModel) {
        setState(() => _voiceProposalState.remove(key));
        snack('没存上，读回来对不上，再点一次确认');
        return;
      }
      // 切到这个声音并记到角色身上，切换/重启不丢
      await AppPrefs.I.setTtsMode(provider);
      final ch = CharacterStore.I.profile;
      if (provider == 'breeze') {
        ch.voiceId = 'breeze';
        ch.savedBreezeVoice = voice;
      } else {
        ch.voiceId = voice;
        ch.savedCustomVoice = voice;
      }
      await CharacterStore.I.persistOnly();
      // 真合成试听播放
      final j = await XiApi.I.voiceTest({
        'kind': 'tts',
        'provider': provider,
        'baseURL': base,
        'model': useModel,
        'voice': voice,
        'apiKey': '',
      });
      final att = j['attachment'];
      final attId = att is Map ? (att['id'] ?? '').toString() : '';
      if (attId.isNotEmpty) {
        await XiAudio.play('${XiApi.base}/api/att?id=$attId',
            cookie: XiApi.I.cookie);
      }
      if (mounted) setState(() => _voiceProposalState[key] = 'done');
      snack('音色 ID 已保存，这个声音行不行？');
    } catch (e) {
      if (mounted) setState(() => _voiceProposalState.remove(key));
      snack('没保存成：${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  /// 气泡缓存入口：指纹覆盖气泡画面依赖的一切外部状态——消息本身
  /// （identical 判断，换了新 _Msg 对象即重建）、段文本、附件行、
  /// 高亮、转文字展开、音色提议状态、排队标签、角色头像、主题色、
  /// 屏宽。任一变了就重建并更新缓存；没变就返回同一 widget 实例，
  /// 列表跳过这条气泡的 rebuild（流式/干活时绝大多数气泡走这里）。
  Widget _cachedBubble(String rowKey, _Row r, Set<String> queuedIds) {
    final m = r.msg!;
    final xi = context.xi;
    final profile = CharacterStore.I.profile;
    final voice = (m.voiceProposal?['voice'] ?? '').toString();
    final fingerprint = [
      r.showAtt,
      _highlightId == m.id,
      _transcriptOpen.contains(m.id),
      m.voiceProposal == null
          ? ''
          : (_voiceProposalState['${m.id}|$voice'] ?? ''),
      queuedIds.contains(m.id),
      profile.id,
      profile.avatarPath,
      profile.name,
      Theme.of(context).brightness,
      MediaQuery.of(context).size.width.round(),
      xi.primary,
      xi.accent,
      xi.text,
      xi.muted,
      xi.surface,
      xi.soft,
      xi.line,
      xi.danger,
      xi.onMine,
      AppPrefs.I.blindMode,
      AppPrefs.I.professionalMode,
      AppPrefs.I.language,
      // 最新回复操作胶囊/收藏态变了要重建这条
      _msgs
          .lastWhere((x) => x.role == 'assistant',
              orElse: () => _Msg(id: '', role: '', text: '', time: 0))
          .id,
      FavoriteMessages.isFavorite(m.id),
      _status,
    ].join('|');
    final hit = _bubbleCache[rowKey];
    if (hit != null &&
        identical(hit.msg, m) &&
        hit.text == r.text &&
        hit.showAtt == r.showAtt &&
        hit.fingerprint == fingerprint) {
      return hit.widget;
    }
    final w = _bubble(m,
        text: r.text,
        showAttachments: r.showAtt,
        queued: queuedIds.contains(m.id));
    _bubbleCache[rowKey] = _CachedBubble(m, r.text, r.showAtt, fingerprint, w);
    return w;
  }

  Widget _bubble(_Msg m,
      {String? text, bool showAttachments = true, bool queued = false}) {
    final xi = context.xi;
    final mine = m.role == 'user';
    final shown = displayChatText(text ?? m.text);
    // 附件只分一次类（以前每条气泡每帧过滤三遍）
    final voiceAtts = <Map<String, dynamic>>[];
    final otherAtts = <Map<String, dynamic>>[];
    if (showAttachments) {
      for (final a in m.attachments) {
        (attachmentKind(a) == 'voice' ? voiceAtts : otherAtts).add(a);
      }
    }
    final radius = mine
        ? const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(6))
        : const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomRight: Radius.circular(18),
            bottomLeft: Radius.circular(6));
    return Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!mine)
          Padding(
            padding: const EdgeInsets.only(right: 8, top: 6),
            child: GestureDetector(
              onDoubleTap: _patPat,
              child: CharacterAvatar(
                  character: CharacterStore.I.profile, size: 32),
            ),
          ),
        Flexible(
          child: Column(
            crossAxisAlignment:
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: () => _showMsgMenu(m),
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.78),
                  decoration: BoxDecoration(
                    // 我的气泡深青蓝绿渐变（成品图），对方轻玻璃；
                    // 列表行无实时模糊，滚动不卡。
                    gradient: mine
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                                XiBrand.primaryGradA,
                                XiBrand.primaryGradB
                              ])
                        : xiGlassGradient(
                            dark:
                                Theme.of(context).brightness == Brightness.dark,
                            tier: XiGlassTier.group),
                    borderRadius: radius,
                    border: Border.all(
                        color: _highlightId == m.id
                            ? xi.accent
                            : Theme.of(context).brightness == Brightness.dark
                                ? XiBrand.glassBorder
                                : XiBrand.glassFillLight,
                        width: _highlightId == m.id ? 2.2 : 1),
                    boxShadow: [
                      BoxShadow(
                        color: (Theme.of(context).brightness == Brightness.dark
                                ? Colors.black
                                : XiBrand.deepSea3)
                            .withValues(alpha: 0.07),
                        blurRadius: 7,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showAttachments)
                        for (final a in voiceAtts)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: VoiceStrip(attachment: a, mine: mine),
                          ),
                      if (shown.isNotEmpty &&
                          !(showAttachments &&
                              voiceAtts.isNotEmpty &&
                              !_transcriptOpen.contains(m.id)))
                        _msgText(shown, mine),
                      // 转文字改长按：气泡下不再挂「转文字」小字，
                      // 长按语音气泡在菜单里选（见 _showMsgMenu）。
                      if (showAttachments && otherAtts.isNotEmpty)
                        MediaAttachments(
                          attachments: otherAtts,
                          mine: mine,
                          onOpenFile: _openFile,
                        ),
                    ],
                  ),
                ),
              ),
              if (!mine && m.voiceProposal != null) _voiceProposalCard(m),
              // 最新一条回复的操作胶囊（成品图引用与操作）：
              // 重新生成/收藏都是真功能；置顶消息没有真功能不放假钮。
              if (!mine &&
                  showAttachments &&
                  _status != 'thinking' &&
                  shown.trim().isNotEmpty &&
                  _msgs
                          .lastWhere((x) => x.role == 'assistant',
                              orElse: () =>
                                  _Msg(id: '', role: '', text: '', time: 0))
                          .id ==
                      m.id)
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    XiPill('重新生成',
                        icon: Icons.refresh_rounded,
                        onTap: () => _regenerate(m)),
                    XiPill(FavoriteMessages.isFavorite(m.id) ? '已收藏' : '收藏',
                        icon: FavoriteMessages.isFavorite(m.id)
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        active: FavoriteMessages.isFavorite(m.id), onTap: () {
                      try {
                        final nowFav = FavoriteMessages.toggle({
                          'id': m.id,
                          'sessionId': _sessionId,
                          'role': m.role,
                          'text': m.text,
                          'time': m.time,
                          'savedAt': DateTime.now().millisecondsSinceEpoch,
                        });
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content:
                                Text(nowFav ? '收藏好了，在「我的收藏」里看' : '已取消收藏')));
                      } catch (_) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('收藏没存上，再试一次')));
                      }
                    }),
                  ]),
                ),
              if (mine && m.failed)
                Padding(
                  padding: const EdgeInsets.only(right: 4, bottom: 2),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _retryFailedMsg(m),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.error_rounded,
                          size: 13, color: context.xi.danger),
                      const SizedBox(width: 3),
                      Text('发送失败 · 点这里重试',
                          style: TextStyle(
                              fontSize: 11, color: context.xi.danger)),
                    ]),
                  ),
                ),
              if (mine && m.pending && !m.failed)
                Padding(
                  padding: const EdgeInsets.only(right: 4, bottom: 2),
                  child: Text(queued ? '已排队，连上自动发' : '发送中…',
                      style: TextStyle(fontSize: 10, color: xi.muted)),
                ),
              // 链接防钓鱼：只显示真域名和风险提示，点开先看清再决定，
              // 不自动打开、不联网抓预览。Markdown 链接/图片正文里已可点
              // 且走同一风险提示，这里只给裸链接出风险条，不重复。
              for (final (url, host, warnings) in shown.contains('://')
                  ? [
                      for (final u in LinkSafety.extractUrls(
                          shown.replaceAll(_mdLinkStripRe, ' ')))
                        (u, LinkSafety.assess(u).$1, LinkSafety.assess(u).$2)
                    ]
                  : const <(String, String, List<String>)>[])
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 2),
                  child: GestureDetector(
                    onTap: () => _linkDialog(url),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: xi.soft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: xi.line),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(
                            warnings.isEmpty
                                ? Icons.link_rounded
                                : Icons.warning_amber_rounded,
                            size: 13,
                            color: warnings.isEmpty ? xi.muted : xi.danger),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                              warnings.isEmpty
                                  ? '链接 · $host'
                                  : '可疑链接 · $host，点开看清再说',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11,
                                  color:
                                      warnings.isEmpty ? xi.muted : xi.danger)),
                        ),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _linkDialog(String url) => showLinkRiskDialog(context, url);

  /// 重新生成：把这条回复前面的用户原话再发一遍（新一轮，不删旧回复）。
  Future<void> _regenerate(_Msg m) async {
    final idx = _msgs.indexWhere((x) => x.id == m.id);
    String? prompt;
    for (var i = idx - 1; i >= 0; i--) {
      if (_msgs[i].role == 'user' && _msgs[i].text.trim().isNotEmpty) {
        prompt = _msgs[i].text.trim();
        break;
      }
    }
    if (prompt == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('找不到这条回复对应的原话，没法重新生成')));
      return;
    }
    _controller.text = prompt;
    await _send();
  }

  /// 长按消息菜单：常用在前（复制/引用/收藏…），保存类收进
  /// 高级折叠，删除最后红色隔离——与顶栏更多/长按列表同规矩。
  void _showMsgMenu(_Msg m) {
    HapticFeedback.selectionClick();
    // 复制/引用用界面上看到的文本，不带内部标记
    final shownText = displayChatText(m.text).trim();
    final hasText = shownText.isNotEmpty;
    final voices = m.attachments
        .where((a) =>
            (a['kind'] ?? '').toString() == 'voice' ||
            (a['mime'] ?? '').toString().startsWith('audio/'))
        .toList();
    final hasVoice = voices.isNotEmpty;
    final imgs = m.attachments
        .where((a) =>
            (a['kind'] ?? '').toString() == 'image' ||
            (a['mime'] ?? '').toString().startsWith('image/'))
        .toList();
    final files = m.attachments
        .where((a) =>
            (a['kind'] ?? '').toString() != 'image' &&
            (a['kind'] ?? '').toString() != 'voice' &&
            !(a['mime'] ?? '').toString().startsWith('image/') &&
            !(a['mime'] ?? '').toString().startsWith('audio/'))
        .toList();
    void snack(String msg) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    }

    showXiMenuSheet(context, actions: [
      if (hasVoice && hasText && displayChatText(m.text) != '语音')
        XiMenuAction(
          icon: Icons.text_snippet_outlined,
          label: _transcriptOpen.contains(m.id) ? '收起文字' : '转文字',
          onTap: () => setState(() {
            if (!_transcriptOpen.remove(m.id)) _transcriptOpen.add(m.id);
          }),
        ),
      if (hasText)
        XiMenuAction(
          icon: Icons.copy_rounded,
          label: '复制',
          onTap: () {
            Clipboard.setData(ClipboardData(text: shownText));
            snack('已复制');
          },
        ),
      if (hasText)
        XiMenuAction(
          icon: Icons.format_quote_rounded,
          label: '引用',
          onTap: () => setState(() => _quote = m),
        ),
      if (hasText)
        XiMenuAction(
          icon: FavoriteMessages.isFavorite(m.id)
              ? Icons.star_rounded
              : Icons.star_border_rounded,
          label: FavoriteMessages.isFavorite(m.id) ? '取消收藏' : '收藏',
          onTap: () {
            try {
              final nowFav = FavoriteMessages.toggle({
                'id': m.id,
                'sessionId': _sessionId,
                'role': m.role,
                'text': m.text,
                'time': m.time,
                'savedAt': DateTime.now().millisecondsSinceEpoch,
              });
              snack(nowFav ? '收藏好了，在「我的收藏」里看' : '已取消收藏');
            } catch (_) {
              snack('收藏没存上，再试一次');
            }
          },
        ),
      if (hasText && m.role == 'assistant')
        XiMenuAction(
          icon: Icons.refresh_rounded,
          label: '重新生成',
          subtitle: '把你上一句再发一遍，旧回复不删',
          onTap: () => _regenerate(m),
        ),
      if (hasText && m.role != 'user')
        XiMenuAction(
          icon: Icons.volume_up_outlined,
          label: '朗读',
          onTap: () => _readAloud(m),
        ),
      if (hasText && m.role == 'user')
        XiMenuAction(
          icon: Icons.edit_note_rounded,
          label: '填回输入框（改一改再发）',
          advanced: true,
          onTap: () => setState(() {
            _controller.text = shownText;
            _controller.selection =
                TextSelection.collapsed(offset: shownText.length);
          }),
        ),
      if (voices.isNotEmpty && hasText)
        XiMenuAction(
          icon: Icons.text_snippet_outlined,
          label: '复制转文字',
          advanced: true,
          onTap: () {
            Clipboard.setData(ClipboardData(text: shownText));
            snack('转文字已复制');
          },
        ),
      if (voices.isNotEmpty)
        XiMenuAction(
          icon: Icons.download_rounded,
          label: voices.length > 1 ? '保存语音（${voices.length} 条）' : '保存语音',
          advanced: true,
          onTap: () {
            for (final a in voices) {
              _saveAttachment(a);
            }
          },
        ),
      if (imgs.isNotEmpty)
        XiMenuAction(
          icon: Icons.download_rounded,
          label: imgs.length > 1 ? '保存图片（${imgs.length} 张）' : '保存图片',
          advanced: true,
          onTap: () {
            for (final a in imgs) {
              _saveAttachment(a);
            }
          },
        ),
      if (files.isNotEmpty)
        XiMenuAction(
          icon: Icons.download_rounded,
          label: files.length > 1 ? '保存文件（${files.length} 个）' : '保存文件',
          advanced: true,
          onTap: () {
            for (final a in files) {
              _saveAttachment(a);
            }
          },
        ),
      XiMenuAction(
        icon: Icons.delete_outline_rounded,
        label: '删除这条',
        subtitle: '只在本机隐藏；引擎记录只追加，真删不掉，不骗你',
        danger: true,
        onTap: () {
          final ok = HiddenMessages.hide(_sessionId, m.id);
          if (ok) {
            setState(() {
              _msgs.removeWhere((x) => x.id == m.id);
              _parts.remove(m.id);
              _shown.remove(m.id);
            });
          }
          snack(ok ? '已在本机隐藏这条' : '没隐藏成，再试一次');
        },
      ),
    ]);
  }

  Future<void> _saveAttachment(Map<String, dynamic> a) async {
    final id = (a['id'] ?? '').toString();
    final name = (a['name'] ?? '文件').toString();
    final mime = (a['mime'] ?? 'application/octet-stream').toString();
    if (id.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这个文件太旧了，保存不了')));
      return;
    }
    try {
      final bytes = await XiApi.I.attachmentBytes(id);
      final ok = await XiAudio.saveBytes(name, mime, base64Encode(bytes));
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(ok ? '存好了：$name' : '没保存')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存没成：${_humanErr(e)}')));
      }
    }
  }

  Future<void> _readAloud(_Msg m, {bool forceSystem = false}) async {
    if (m.text.trim().isEmpty) return;
    if (forceSystem || AppPrefs.I.systemTts) {
      final ok = await XiAudio.speakSystem(m.text);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('手机朗读没成')));
      }
      return;
    }
    try {
      final j = await XiApi.I.tts(m.id,
          mode:
              AppPrefs.I.ttsMode == 'system' ? 'deepseek' : AppPrefs.I.ttsMode,
          voice: customVoiceName(CharacterStore.I.profile.voiceId));
      final att = j['attachment'];
      final attId = att is Map ? (att['id'] ?? '').toString() : '';
      if (attId.isEmpty) throw Exception('没有返回语音');
      if (!mounted) return; // 合成期间已离开聊天，不突然出声
      final ok = await XiAudio.play(
        '${XiApi.base}/api/att?id=$attId',
        cookie: XiApi.I.cookie,
      );
      if (!ok && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('朗读没成')));
      }
    } catch (e) {
      // DeepSeek/自定义合成没成（插件不在、服务连不上）不让朗读
      // 整条死掉：落手机自带声音读出来，并明说换了哪种。
      if (!mounted) return;
      final ok = await XiAudio.speakSystem(m.text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text(ok ? '刚才那种声音用不了，先用手机自带声音读了' : '朗读没成：${_humanErr(e)}')));
      }
    }
  }

  Future<void> _startRecord() async {
    if (!mounted || _recording) return;
    // 插话先停掉正在播的朗读/语音条，别让它盖着录音说话
    XiAudio.stop();
    setState(() {
      _recording = true;
      _speechPartial = '';
      _recordSec = 0;
      _recordCancelArmed = false;
    });
    _recordTimer?.cancel();
    _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _recording) setState(() => _recordSec++);
    });
    _speechTimer?.cancel();
    _speechTimer = Timer.periodic(const Duration(milliseconds: 350), (_) async {
      final t = await XiAudio.speechPartial();
      if (mounted && _recording && t.isNotEmpty && t != _speechPartial) {
        setState(() => _speechPartial = t);
      }
    });
    // 手机自带识别并行听：引擎识别插件不在/没配自定义识别时，
    // 语音条也能带上转好的文字，角色不再回「没转成文字」。
    XiAudio.startSpeech(
        lang: AppPrefs.I.asrLang.isEmpty ? 'zh-CN' : AppPrefs.I.asrLang);
    final ok = await XiAudio.startRecord();
    if (!ok && mounted) {
      XiAudio.cancelSpeech();
      _recordTimer?.cancel();
      setState(() => _recording = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('麦克风没允许，说不了话'),
        action:
            SnackBarAction(label: '去设置', onPressed: XiAudio.openAppSettings),
      ));
    }
  }

  Future<void> _stopRecordSend() async {
    _speechTimer?.cancel();
    _recordTimer?.cancel();
    if (!_recording) return;
    // 上滑取消：丢弃这段录音，不发送、不转文字，草稿原样留着
    if (_recordCancelArmed) {
      _recordCancelArmed = false;
      setState(() => _recording = false);
      XiAudio.cancelSpeech();
      try {
        await XiAudio.stopRecord();
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('取消了，没发')));
      }
      return;
    }
    if (_sessionBlocked || !_sessionReady) {
      setState(() => _recording = false);
      try {
        await XiAudio.stopRecord();
      } catch (_) {}
      _sessionBlockedHint();
      return;
    }
    setState(() {
      _recording = false;
      // 有草稿或转文字模式：松手就回打字栏，草稿/识别结果看得见、
      // 能改能发，不藏在按住说话后面像丢了。
      if (_controller.text.trim().isNotEmpty || !AppPrefs.I.voiceAsMessage) {
        _voiceMode = false;
      }
    });
    // 语音归属在松手这一刻定死：识别/上传期间切角色，结果不能串过去，
    // 草稿和识别文字要还回这个角色（见 _restoreDraftText）。
    final gen = _sessionGen;
    final characterId = _boundCharacterId;
    final sessionId = _sessionId;
    final draftAtStart = _controller.text;
    try {
      final path = await XiAudio.stopRecord();
      if (path == null) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('没录上，按住多说一会儿')));
        }
        return;
      }
      final bytes = await File(path).readAsBytes();
      if (bytes.length < 2000) {
        XiAudio.cancelSpeech();
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('太短了，按住多说一会儿')));
        }
        return;
      }
      // 手机自带识别的结果（最多等 4 秒，拿不到就走引擎识别/原样发）
      String? nativeText;
      try {
        nativeText = await XiAudio.stopSpeech()
            .timeout(const Duration(seconds: 4), onTimeout: () => null);
      } catch (_) {}
      if (AppPrefs.I.voiceAsMessage) {
        final name = 'voice-${DateTime.now().millisecondsSinceEpoch}.wav';
        final att = await XiApi.I.upload(
          name: name,
          mime: 'audio/wav',
          base64Data: base64Encode(bytes),
        );
        if (!mounted) return;
        if (!_isCurrentSession(gen, characterId)) {
          // 上传期间切了角色：语音不发进新角色，草稿还回旧角色
          _restoreDraftText(gen, sessionId, draftAtStart);
          return;
        }
        final pendingSnapshot =
            _pendingAtts.map((a) => Map<String, dynamic>.from(a)).toList();
        final atts = <Map<String, dynamic>>[..._pendingAtts, att];
        final typed = _controller.text.trim();
        // 转好的文字随语音一起发：引擎转写失败时角色也能看懂说了啥；
        // 气泡里有语音条，文字只是给角色看的，不重复显示成长文。
        final text = typed.isNotEmpty
            ? typed
            : (nativeText != null && nativeText.isNotEmpty
                ? '[语音消息]\n$nativeText'
                : '');
        final draftText = _controller.text;
        _controller.clear();
        final now = DateTime.now().millisecondsSinceEpoch;
        final localId = 'local-voice-$now';
        final keepProgress = _status == 'thinking' || _approvals.isNotEmpty;
        setState(() {
          _pendingAtts.clear();
          if (!keepProgress) {
            _steps.clear();
            _failedUserText = null;
          }
          _msgs.add(_Msg(
              id: localId,
              role: 'user',
              text: typed.isEmpty ? '语音' : typed,
              time: now,
              pending: true,
              attachments: atts));
          _parts[localId] = <String>[typed.isEmpty ? '语音' : typed];
          _shown[localId] = 1;
          _status = 'thinking';
        });
        _maybeFollow();
        try {
          if (_sessionBlocked ||
              !_sessionReady ||
              !_isCurrentSession(gen, characterId)) {
            // 没发出去：撤掉本地气泡、复位「正在输入」，草稿和待发附件
            // 还回去，不丢稿（切角色时还回旧角色草稿文件）
            if (mounted) {
              setState(() {
                _msgs.removeWhere((m) => m.id == localId);
                _parts.remove(localId);
                _shown.remove(localId);
                if (gen == _sessionGen && _pendingAtts.isEmpty) {
                  _pendingAtts.addAll(pendingSnapshot);
                }
                if (!keepProgress && gen == _sessionGen) _status = 'idle';
              });
              _restoreDraftText(gen, sessionId, draftText);
            }
            if (gen == _sessionGen) _sessionBlockedHint();
            return;
          }
          // 正在回复/等点头时语音也排队，不插话打断这一轮
          // （以前没带 steer，引擎按插话处理，当前回复被顶掉）。
          await XiApi.I.send(text,
              attachments: atts,
              steer: keepProgress ? false : null,
              requestId: localId);
          if (keepProgress && mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('语音已排队，等这轮说完就发')));
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
          await _reload();
          await _loadQueue();
        } catch (e) {
          if (mounted) {
            if (gen == _sessionGen) {
              // 语音没发出去：气泡留着标失败可点重试，不无声消失；
              // 草稿文字就在气泡里，重试会一起发，不另还输入框防重复。
              setState(() {
                final i = _msgs.indexWhere((m) => m.id == localId);
                if (i >= 0) {
                  _msgs[i] = _msgs[i].copyWith(pending: false, failed: true);
                }
                if (!keepProgress) _status = 'idle';
              });
              // 草稿也还回输入框（不丢稿），气泡留着可点重试一起发
              _restoreDraftText(gen, sessionId, draftText);
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(
                      '语音没发出去：${_humanErr(e)}。气泡留着点重试${draftText.trim().isEmpty ? '' : '，输入框里的字已还回来'}')));
            } else {
              setState(() {
                _msgs.removeWhere((m) => m.id == localId);
                _parts.remove(localId);
                _shown.remove(localId);
              });
              _restoreDraftText(gen, sessionId, draftText);
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('语音没发出去：${_humanErr(e)}')));
            }
          }
        }
        return;
      }
      final String text;
      if (nativeText != null && nativeText.isNotEmpty) {
        text = nativeText;
      } else {
        final dataUrl = 'data:audio/wav;base64,${base64Encode(bytes)}';
        final am = AppPrefs.I.asrMode;
        text = await XiApi.I.asr(
          dataUrl,
          mode: am == 'auto' ? null : am,
          lang: AppPrefs.I.asrLang,
        );
      }
      if (!mounted) return;
      if (text.trim().isEmpty) {
        // 没听清不碰输入框：已输入的草稿原样留着
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(_controller.text.trim().isEmpty
                ? '没听清，再说一次'
                : '没听清，再说一次。输入框里的字还在')));
        return;
      }
      if (!_isCurrentSession(gen, characterId)) {
        // 识别期间切了角色：识别文字存回旧角色草稿，不串进新角色输入框
        _restoreDraftText(
            gen,
            sessionId,
            draftAtStart.trim().isEmpty
                ? text.trim()
                : '$draftAtStart${text.trim()}');
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('识别的文字已存回上个角色的草稿，切回去还在')));
        return;
      }
      // 转文字先放进输入框，用户改好再发；已有草稿原样保留、接在后面
      final cur = _controller.text;
      _controller.text = cur.isEmpty ? text.trim() : '$cur${text.trim()}';
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('转成文字了，改好点发送就行')));
    } catch (e) {
      // 识别/上传失败不碰输入框，草稿原样留着，明说没丢
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '语音没处理成：${_humanErr(e)}${_controller.text.trim().isEmpty ? '' : '。输入框里的字还在'}')));
      }
    }
  }

  List<Map<String, dynamic>> _atts(dynamic raw) {
    if (raw is! List) return const [];
    // mime 缺失/octet-stream 时按扩展名补：.mov/.mkv/.webm 进视频、
    // .ogg/.flac 进音频，老消息也一样分类对。
    return raw
        .whereType<Map>()
        .map((e) => normalizeAttachment(Map<String, dynamic>.from(e)))
        .toList();
  }

  Widget _msgText(String text, bool mine) {
    final xi = context.xi;
    return TideMarkdown(text,
        mine: mine, color: mine ? xi.onMine : xi.text, fontSize: 15);
  }

  void _openFile(Map<String, dynamic> a) {
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatFilePreviewPage(attachment: a)));
  }

  Widget _typing() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.xi.surface,
          borderRadius: BorderRadius.circular(XiRadius.bubble),
          border: Border.all(color: context.xi.line, width: 0.6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in [context.xi.muted, XiBrand.mist3, XiBrand.mist3])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pinView() {
    final xi = context.xi;
    return GlassRoot(
        child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: Text(CharacterStore.I.profile.name),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: XiHeroCard(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                    child: CharacterAvatar(
                        character: CharacterStore.I.profile, size: 72)),
                const SizedBox(height: 18),
                Text(
                    _engineWaiting
                        ? '本机引擎正在准备'
                        : '连接${CharacterStore.I.profile.name}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: xi.text)),
                const SizedBox(height: 8),
                Text(
                    _engineWaiting
                        ? '不用输暗号。第一次解包可能要几分钟，好了会自动连上；也可以先去配模型。'
                        : '输入连接暗号',
                    textAlign: TextAlign.center,
                    style: TextStyle(height: 1.5, color: xi.muted)),
                const SizedBox(height: 20),
                if (_engineWaiting) ...[
                  const Center(child: CircularProgressIndicator()),
                  const SizedBox(height: 20),
                  XiPrimaryButton(label: '再试连接', expand: true, onTap: _boot),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                        child: XiSecondaryButton(
                            label: '先配模型',
                            expand: true,
                            onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const ModelPage())))),
                    const SizedBox(width: 10),
                    Expanded(
                        child: XiSecondaryButton(
                            label: '看引擎',
                            expand: true,
                            onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const EnginePage())))),
                  ]),
                ] else ...[
                  TextField(
                      controller: _pinController,
                      obscureText: true,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(hintText: '暗号'),
                      onSubmitted: (_) => _login()),
                  const SizedBox(height: 14),
                  XiPrimaryButton(label: '连接', expand: true, onTap: _login),
                ],
              ],
            ),
          ),
        ),
      ),
    ));
  }
}

class _Row {
  final _Msg? msg;
  final String? text;
  final bool showAtt;
  final String? timeLabel;
  final bool system;

  /// 同一条回复拆成几段时的段号：拼进 key，段与段不串。
  final int part;

  /// 稳定 key（构造时算好，build 里不再反复拼字符串）：
  /// 加载更早消息往顶部插入时，已有气泡的 element 靠 key 认领复用，
  /// 不再因为下标整体平移把可见气泡全重建一遍。
  final String rowKey;
  _Row(this.msg, this.text, this.showAtt, [this.part = 0])
      : timeLabel = null,
        system = false,
        rowKey = 'msg-${msg!.id}-$part';
  _Row.time(this.timeLabel)
      : msg = null,
        text = null,
        showAtt = false,
        part = 0,
        system = false,
        rowKey = 'time-$timeLabel';
  _Row.system(this.timeLabel)
      : msg = null,
        text = null,
        showAtt = false,
        part = 0,
        system = true,
        rowKey = 'sys-$timeLabel';
}

/// 气泡 widget 缓存条目：指纹没变就把同一个 widget 实例还给列表，
/// Flutter 见到 identical widget 直接跳过该气泡的 rebuild/layout，
/// 流式/审批/工具事件整页 setState 时只有真变的那条重建。
class _CachedBubble {
  final _Msg msg;
  final String? text;
  final bool showAtt;
  final String fingerprint;
  final Widget widget;
  const _CachedBubble(
      this.msg, this.text, this.showAtt, this.fingerprint, this.widget);
}

class _Msg {
  final String id;
  final String role;
  final String text;
  final int time;
  final List<Map<String, dynamic>> attachments;
  final bool pending;

  /// 发送失败（图片/视频/语音）：气泡留着标红可点重试，
  /// 不再删掉只剩一闪而过的提示，用户以为发没了。
  final bool failed;

  /// 角色帮调声音的提议 {voice, model?}：用户点确认才真保存，不自动改。
  final Map<String, dynamic>? voiceProposal;
  _Msg({
    required this.id,
    required this.role,
    required this.text,
    required this.time,
    this.attachments = const [],
    this.pending = false,
    this.failed = false,
    this.voiceProposal,
  });

  _Msg copyWith({bool? pending, bool? failed}) => _Msg(
        id: id,
        role: role,
        text: text,
        time: time,
        attachments: attachments,
        pending: pending ?? this.pending,
        failed: failed ?? this.failed,
        voiceProposal: voiceProposal,
      );
}

class _MiniWave extends CustomPainter {
  final Color color;
  _MiniWave({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final path = Path();
    const waves = 3.0;
    for (double x = 0; x <= size.width; x += 1) {
      final y = size.height / 2 +
          (size.height / 2 - 1) * sin(x * waves * 2 * 3.14159 / size.width);
      if (x == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant _MiniWave oldDelegate) =>
      oldDelegate.color != color;
}

/// 聊天附件面板（成品图）：圆钮网格，相册/视频/拍照/文件在前，
/// 浏览器查资料/生成图片/生成视频在后。矮屏大字号可滚动，
/// 每项都够得着；简单/盲人模式圆钮和字自动加大。
class ChatAttachMenuSheet extends StatelessWidget {
  final void Function(String action) onAction;
  const ChatAttachMenuSheet({super.key, required this.onAction});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final big = AppPrefs.I.simpleMode || AppPrefs.I.blindMode;
    const items = <(IconData, String, String, String)>[
      (Icons.photo_outlined, '相册', '发图片', 'image'),
      (Icons.videocam_outlined, '视频', '发视频', 'video'),
      (Icons.photo_camera_outlined, '拍照', '现拍一张', 'camera'),
      (Icons.folder_outlined, '文件', '文档资料', 'file'),
      (Icons.travel_explore_rounded, '浏览器查资料', '联网搜索', 'browser'),
      (Icons.auto_awesome_outlined, '生成图片', 'AI 绘图', 'gen-image'),
      (Icons.movie_outlined, '生成视频', 'AI 短片', 'gen-video'),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
        child: GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            mainAxisSpacing: 18,
            crossAxisSpacing: 8,
            // 行高随系统字号长，大字号下文字不溢出格子
            mainAxisExtent: (big ? 132 : 118) *
                MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.6),
          ),
          children: [
            for (final (icon, title, sub, action) in items)
              Semantics(
                button: true,
                label: '$title，$sub',
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () {
                    Navigator.pop(context);
                    onAction(action);
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: big ? 68 : 60,
                        height: big ? 68 : 60,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: xiGlassGradient(
                              dark: Theme.of(context).brightness ==
                                  Brightness.dark,
                              tier: XiGlassTier.capsule),
                          border: xiGlassBorder(
                              dark: Theme.of(context).brightness ==
                                  Brightness.dark,
                              tier: XiGlassTier.capsule),
                        ),
                        child: Icon(icon, size: big ? 30 : 26, color: xi.text),
                      ),
                      const SizedBox(height: 8),
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: big ? 15 : 13.5,
                              fontWeight: FontWeight.w600,
                              color: xi.text)),
                      const SizedBox(height: 2),
                      Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: xi.muted)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
