import '../widgets/tr_text.dart';
import 'package:flutter/services.dart';

import '../chat/chat_extras.dart';
import '../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/tide.dart';

/// 我的收藏：长按消息收藏的文字快照，本机保存，原文压缩/删聊天也不丢。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});
  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  List<Map<String, dynamic>> _items = FavoriteMessages.all();

  String _time(dynamic v) {
    final ms = (v as num?)?.toInt() ?? 0;
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.month}月${d.day}日 ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return GlassRoot(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
            title: Text('我的收藏',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w700))),
        body: SafeArea(
          bottom: false,
          child: _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 36),
                    child: Text('还没有收藏。长按一条消息，点「收藏」就会存到这里。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: xi.muted, height: 1.5)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text('共 ${_items.length} 条 · 长按一条消息，点「收藏」就会存到这里',
                          style: TextStyle(
                              fontSize: XiType.caption, color: xi.muted)),
                    ),
                    for (final item in _items)
                      TideCard(
                        radius: XiRadius.hero,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Icon(Icons.star_rounded,
                                  size: 15, color: xi.primary),
                              const SizedBox(width: 6),
                              Text(
                                  '${item['role'] == 'user' ? '我说的' : '对方说的'} · ${_time(item['time'])}',
                                  style:
                                      TextStyle(fontSize: 11, color: xi.muted)),
                              const Spacer(),
                              IconButton(
                                tooltip: '复制',
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.copy_rounded,
                                    size: 17, color: xi.muted),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(
                                      text: (item['text'] ?? '').toString()));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('已复制')));
                                },
                              ),
                              IconButton(
                                tooltip: '取消收藏',
                                visualDensity: VisualDensity.compact,
                                icon: Icon(Icons.delete_outline_rounded,
                                    size: 17, color: xi.danger),
                                onPressed: () {
                                  final ok = FavoriteMessages.remove(
                                      (item['id'] ?? '').toString());
                                  setState(
                                      () => _items = FavoriteMessages.all());
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(ok ? '已取消收藏' : '没删成')));
                                },
                              ),
                            ]),
                            const SizedBox(height: 4),
                            SelectableText((item['text'] ?? '').toString(),
                                style: TextStyle(
                                    fontSize: 14,
                                    height: 1.45,
                                    color: xi.text)),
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
