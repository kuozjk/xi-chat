import 'package:flutter/material.dart';
import '../theme/tokens.dart';
import 'chat_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [_ChatsTab(), _DiscoverTab(), _MeTab()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        height: 64,
        backgroundColor: XiColors.surface,
        indicatorColor: XiColors.accent.withValues(alpha: 0.22),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: '消息'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: '发现'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我'),
        ],
      ),
    );
  }
}

class _ChatsTab extends StatelessWidget {
  const _ChatsTab();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('汐', style: TextStyle(fontWeight: FontWeight.w700)),
        backgroundColor: XiColors.bg,
        surfaceTintColor: Colors.transparent,
        actions: [IconButton(onPressed: () {}, icon: const Icon(Icons.search))],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const CircleAvatar(
              backgroundColor: XiColors.primary,
              child: Text('汐', style: TextStyle(color: Colors.white)),
            ),
            title: const Text('汐'),
            subtitle: const Text('点开和小汐聊天', style: TextStyle(color: XiColors.muted)),
            trailing: const Text('技术验证版', style: TextStyle(fontSize: 12, color: XiColors.muted)),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ChatPage()),
            ),
          ),
        ],
      ),
    );
  }
}

class _DiscoverTab extends StatelessWidget {
  const _DiscoverTab();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('发现'),
        backgroundColor: XiColors.bg,
        surfaceTintColor: Colors.transparent,
      ),
      body: const Center(child: Text('朋友圈（后面接上）', style: TextStyle(color: XiColors.muted))),
    );
  }
}

class _MeTab extends StatelessWidget {
  const _MeTab();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我'),
        backgroundColor: XiColors.bg,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          ListTile(title: Text('我的汐'), subtitle: Text('人设、记忆、语音')),
          ListTile(title: Text('设置'), subtitle: Text('权限、通知、外观')),
          ListTile(title: Text('关于')), 
        ],
      ),
    );
  }
}
