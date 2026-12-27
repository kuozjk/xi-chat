import 'package:flutter/material.dart';
import '../theme/tokens.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _controller = TextEditingController();
  final List<_Msg> _msgs = [];

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _msgs.add(_Msg(text, mine: true));
      _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: XiColors.bg,
        surfaceTintColor: Colors.transparent,
        title: const Row(
          children: [
            CircleAvatar(radius: 16, backgroundColor: XiColors.primary, child: Text('汐', style: TextStyle(fontSize: 14, color: Colors.white))),
            SizedBox(width: 8),
            Text('汐', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              reverse: true,
              itemCount: _msgs.length,
              itemBuilder: (_, i) {
                final m = _msgs[_msgs.length - 1 - i];
                return Align(
                  alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
                    decoration: BoxDecoration(
                      color: m.mine ? XiColors.primary : XiColors.surface,
                      borderRadius: BorderRadius.circular(XiRadius.bubble),
                    ),
                    child: Text(m.text, style: TextStyle(color: m.mine ? Colors.white : XiColors.text, fontSize: 16)),
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Row(
                children: [
                  IconButton(onPressed: () {}, icon: const Icon(Icons.mic_none)),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: '说点什么…',
                        filled: true,
                        fillColor: XiColors.surface,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  IconButton(onPressed: () {}, icon: const Icon(Icons.emoji_emotions_outlined)),
                  IconButton(onPressed: () {}, icon: const Icon(Icons.add_circle_outline)),
                  FilledButton.tonal(onPressed: _send, child: const Text('发送')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Msg {
  final String text;
  final bool mine;
  _Msg(this.text, {required this.mine});
}
