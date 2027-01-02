import 'package:flutter/material.dart';

import '../theme/app_prefs.dart';
import '../theme/tokens.dart';

/// 上下文与用量：聊天页弹窗和聊天设置共用同一份 /api/compact 数据，
/// 真实 usage 就报真实、估算标明估算、窗口探不到明说不知道，不编数字。

const tokenModeLabels = <String, String>{
  'save': '省额度',
  'balance': '均衡',
  'quality': '效果优先',
};

String tokenModeLabel(String mode) => tokenModeLabels[mode] ?? '均衡';

String _fmtNum(num n) {
  final v = n.toInt();
  if (v >= 10000) return '${(v / 10000).toStringAsFixed(1)} 万';
  return '$v';
}

String _fmtTime(num? ms) {
  if (ms == null || ms <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.month}月${d.day}日 ${two(d.hour)}:${two(d.minute)}';
}

/// 把 /api/compact 的返回翻成人话行（纯函数，可测）。
List<String> contextStatusLines(Map<String, dynamic>? st) {
  if (st == null) return const ['上下文用量还没拉到，连上引擎后这里会显示真实数据。'];
  final lines = <String>[];
  final usage = st['usage'] is Map
      ? Map<String, dynamic>.from(st['usage'] as Map)
      : const <String, dynamic>{};
  final tokens = (usage['tokens'] as num?)?.toInt() ?? 0;
  final window = (st['window'] as num?)?.toInt();
  if (usage['source'] == 'real' && tokens > 0) {
    final input = (usage['input'] as num?)?.toInt() ?? 0;
    final output = (usage['output'] as num?)?.toInt() ?? 0;
    final cacheRead = (usage['cacheRead'] as num?)?.toInt() ?? 0;
    lines.add('当前上下文约 ${_fmtNum(tokens)}（上一轮真实用量：'
        '输入 ${_fmtNum(input)} + 回复 ${_fmtNum(output)}'
        '${cacheRead > 0 ? '，其中缓存命中 ${_fmtNum(cacheRead)}' : ''}）');
    final cumIn = (usage['cumulativeInput'] as num?)?.toInt() ?? 0;
    final cumOut = (usage['cumulativeOutput'] as num?)?.toInt() ?? 0;
    if (cumIn > 0 || cumOut > 0) {
      // 累计只算引擎真报过、且本机记下的轮次，不冒充全程总量
      lines.add('这个聊天已记录的累计真实用量：输入 ${_fmtNum(cumIn)} + '
          '回复 ${_fmtNum(cumOut)}');
    }
  } else if (tokens > 0) {
    lines.add('当前上下文约 ${_fmtNum(tokens)} 字（估算：按历史消息字数粗算，'
        '引擎还没报真实用量）');
  } else {
    lines.add('当前上下文用量还不知道：引擎没报真实用量，也没法估算。');
  }
  if (window != null && window > 0) {
    final pct = tokens > 0 ? '，约占 ${(tokens * 100 / window).round()}%' : '';
    lines.add('模型窗口 ${_fmtNum(window)}$pct');
  } else {
    lines.add('模型窗口上限不知道（引擎没报），就不乱写百分比了。');
  }
  final mode = (st['tokenMode'] ?? 'balance').toString();
  final threshold = (st['thresholdTokens'] as num?)?.toInt();
  final thresholdPct = (st['thresholdPercent'] as num?)?.toInt();
  lines.add('自动压缩：${tokenModeLabel(mode)}档'
      '${threshold != null ? '，用到约 ${_fmtNum(threshold)} ${window != null ? '' : '字'}${thresholdPct != null ? '（窗口的 $thresholdPct%）' : ''}时发送前先压缩' : ''}'
      '；压失败照常发送，不挡聊天。');
  final last = st['lastCompact'] is Map
      ? Map<String, dynamic>.from(st['lastCompact'] as Map)
      : null;
  if (last == null) {
    lines.add('上次压缩：还没压过。');
  } else {
    final when = _fmtTime(last['at'] as num?);
    final how = last['auto'] == true ? '自动触发' : '手动';
    final result = last['ok'] == true
        ? (last['compacted'] == true ? '已收成摘要' : '当时还不用压')
        : '没压成';
    lines.add('上次压缩：$when（$how，$result）'
        '${(last['message'] ?? '').toString().isNotEmpty ? '：${last['message']}' : ''}');
  }
  if (st['available'] != true) {
    lines.add('当前这台引擎版本还没启用上下文压缩（自动和手动都暂时不可用）；'
        '升级自带运行环境后就能用。现在不影响聊天，长期记忆也照样单独保存。');
  }
  return lines;
}

/// tokenMode 三档选择（省额度/均衡/效果优先），真接阈值、不是假开关。
class TokenModeChips extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;
  const TokenModeChips(
      {super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final e in tokenModeLabels.entries)
          ChoiceChip(
            label:
                Text(e.value, style: const TextStyle(fontSize: XiType.label)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            showCheckmark: false,
            selected: value == e.key,
            onSelected: (_) => onChanged(e.key),
          ),
      ],
    );
  }
}

/// 用量行列表（弹窗与设置页同一份渲染）。
class ContextStatusView extends StatelessWidget {
  final Map<String, dynamic>? status;
  const ContextStatusView({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in contextStatusLines(status))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(line,
                style: TextStyle(fontSize: 12, height: 1.4, color: xi.text)),
          ),
        Text(
            '压缩只改“聊天上下文”，不会删长期记忆：人设、记忆、我们的日子、动态都单独保存；'
            '保留最近原文，更早的收成摘要。',
            style: TextStyle(fontSize: 12, height: 1.4, color: xi.muted)),
      ],
    );
  }
}

/// 选档：先存本机偏好，再同步引擎阈值；引擎没连上时本机档位仍会在
/// 下次发送时随消息带过去（/api/send 的 tokenMode），不会假报已生效。
/// 返回本机偏好是否真存上；没存上就不往引擎同步，免得两边档位
/// 对不上，调用方明说+可重试。
Future<bool> applyTokenMode(String mode,
    {required Future<void> Function(String) syncEngine}) async {
  if (!await AppPrefs.I.setTokenMode(mode)) return false;
  try {
    await syncEngine(mode);
  } catch (_) {
    // fail-open：发送时还会带 tokenMode 给引擎
  }
  return true;
}
