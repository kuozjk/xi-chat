import 'package:flutter/material.dart';
import '../theme/theme_controller.dart';
import '../theme/tokens.dart';
import 'model_page.dart';
import 'permission_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final xi = context.xi;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('外观', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: ThemeController.I,
            builder: (_, __) => Column(
              children: [
                _modeTile(context, '跟随系统', ThemeMode.system),
                _modeTile(context, '浅色', ThemeMode.light),
                _modeTile(context, '深色', ThemeMode.dark),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('使用', style: TextStyle(fontSize: 13, color: xi.muted)),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            color: xi.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: xi.line, width: 0.6)),
            child: Column(
              children: [
                ListTile(
                  title: const Text('模型'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ModelPage())),
                ),
                Divider(height: 1, color: xi.line),
                ListTile(
                  title: const Text('权限'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PermissionPage())),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('其他设置后面做', style: TextStyle(fontSize: 12, color: xi.muted)),
        ],
      ),
    );
  }

  Widget _modeTile(BuildContext context, String label, ThemeMode mode) {
    final xi = context.xi;
    final selected = ThemeController.I.mode == mode;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(label),
      trailing: selected
          ? Icon(Icons.check_circle, color: xi.primary)
          : Icon(Icons.circle_outlined, color: xi.line),
      onTap: () => ThemeController.I.set(mode),
    );
  }
}
