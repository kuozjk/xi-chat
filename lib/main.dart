import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

void main() => runApp(const XiApp());

class XiApp extends StatelessWidget {
  const XiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '汐',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF5F7FB),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F4E79)),
      ),
      home: const VerifyPage(),
    );
  }
}

class VerifyPage extends StatefulWidget {
  const VerifyPage({super.key});

  @override
  State<VerifyPage> createState() => _VerifyPageState();
}

class _VerifyPageState extends State<VerifyPage> {
  String _status = '技术验证版 · 还没测试连接';

  Future<void> _test() async {
    setState(() => _status = '正在连引擎…');
    try {
      final r = await http
          .get(Uri.parse('http://127.0.0.1:3082/'))
          .timeout(const Duration(seconds: 5));
      setState(() => _status = '引擎有响应（HTTP ${r.statusCode}）');
    } catch (_) {
      setState(() => _status = '没连上：先打开原来的汐 App 让引擎跑着');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('汐',
                  style: TextStyle(
                      fontSize: 72,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1F4E79))),
              const SizedBox(height: 8),
              const Text('技术验证版 0.1.0',
                  style: TextStyle(fontSize: 13, color: Color(0xFF7A8290))),
              const SizedBox(height: 40),
              Text(_status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _test,
                child: const Text('测试连接引擎'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
