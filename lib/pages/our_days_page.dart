import 'package:flutter/material.dart';
import '../api/xi_auto_login.dart';
import '../api/xi_api.dart';
import '../theme/tokens.dart';
import '../widgets/tide.dart';
import '../widgets/glass.dart';

/// 我们的日子：用真实记忆条目按日期排成时间线（定稿 07）。
class OurDaysPage extends StatefulWidget {
  const OurDaysPage({super.key});

  @override
  State<OurDaysPage> createState() => _OurDaysPageState();
}

class _OurDaysPageState extends State<OurDaysPage> {
  bool _loading = true;
  String _err = '';
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await XiAutoLogin.ensure();
    try {
      final j = await XiApi.I.memory();
      if (!mounted) return;
      final items = (j['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      items.sort((a, b) => _ts(b).compareTo(_ts(a)));
      setState(() {
        _items = items;
        _loading = false;
        _err = '';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _err = '$e';
        });
      }
    }
  }

  int _ts(Map<String, dynamic> m) {
    final v = m['at'];
    if (v is num) return v.toInt();
    final d = DateTime.tryParse(v?.toString() ?? '');
    return d?.millisecondsSinceEpoch ?? 0;
  }

  String _dateLabel(int ts) {
    if (ts <= 0) return '以前';
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (d.year == now.year) return '${d.month}月${d.day}日';
    return '${d.year}年${d.month}月${d.day}日';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    final tsList = _items.map(_ts).where((t) => t > 0).toList();
    final days = tsList.isEmpty
        ? null
        : DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(tsList.reduce((a, b) => a < b ? a : b))).inDays;
    return GlassRoot(child: return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: xi.text),
                ),
                const Spacer(),
              ],
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _err.isNotEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text('读不到：$_err',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: xi.muted)),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                          children: [
                            Text('我们的日子',
                                style: TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    color: xi.text)),
                            const SizedBox(height: 4),
                            Text('只有你们俩知道的小事',
                                style: TextStyle(fontSize: 13, color: xi.muted)),
                            const SizedBox(height: 14),
                            Container(
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                gradient: const LinearGradient(colors: [
                                  Color(0xFF1B7D8F),
                                  Color(0xFF2E9FB5)
                                ]),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('在一起',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: Color(0xFFD3F0F5))),
                                        const SizedBox(height: 6),
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.baseline,
                                          textBaseline: TextBaseline.alphabetic,
                                          children: [
                                            Text(
                                                days == null ? '—' : '$days',
                                                style: const TextStyle(
                                                    fontSize: 32,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white)),
                                            const SizedBox(width: 4),
                                            const Text('天',
                                                style: TextStyle(
                                                    fontSize: 14,
                                                    color: Colors.white)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('${_items.length} 条回忆',
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFFD3F0F5))),
                                      const SizedBox(width: 4),
                                      const Icon(Icons.chevron_right,
                                          size: 18, color: Color(0xFFD3F0F5)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            if (_items.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 40),
                                child: Center(
                                  child: Text('还没有记下的回忆',
                                      style: TextStyle(color: xi.muted)),
                                ),
                              )
                            else
                              for (var i = 0; i < _items.length; i++)
                                _timelineItem(context, _items[i], i == _items.length - 1),
                          ],
                        ),
            ),
          ],
        ),
      ),
    ));
  }

  Widget _timelineItem(BuildContext context, Map<String, dynamic> m, bool last) {
    final xi = context.xi;
    final ts = _ts(m);
    final text = (m['text'] ?? '').toString();
    final cut = text.indexOf('\n');
    final title = cut > 0 ? text.substring(0, cut) : (text.length > 18 ? '${text.substring(0, 18)}…' : text);
    final quote = cut > 0 ? text.substring(cut + 1).trim() : '';
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 26,
            child: Column(
              children: [
                const SizedBox(height: 22),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: xi.primary,
                    border: Border.all(color: xi.bg, width: 2),
                  ),
                ),
                if (!last)
                  Expanded(child: Container(width: 1.5, color: xi.line)),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 6, left: 2),
                    child: Text(_dateLabel(ts),
                        style: TextStyle(fontSize: 12, color: xi.muted)),
                  ),
                  TideCard(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: TideIconCircle(
                              child: Icon(Icons.auto_awesome, size: 14, color: xi.primary)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: xi.text)),
                              if (quote.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text('“$quote”',
                                      style: TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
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
          ),
        ],
      ),
    );
  }
}
