import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/password_vault_page.dart';
import 'package:xi_chat/xi_paths.dart';

// 全部是演示假数据，不是任何真实密码
const _demoPass = 'demo-only-123';
final _added = <Map<String, dynamic>>[];

void main() {
  final calls = <String>[];

  setUpAll(() async {
    XiPaths.dirOverride =
        Directory.systemTemp.createTempSync('xicore_vault').path;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xi/audio'),
            (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'deviceSecure':
          return true;
        case 'verifyDevice':
          return true;
        case 'vaultExport':
          return 'sealed-demo';
        case 'saveText':
          return true;
        case 'vaultList':
          return [
            {'id': 'a', 'site': '邮箱', 'username': 'demo@example.com', 'note': '注册邮箱'},
            {'id': 'b', 'site': '学习网站', 'username': 'student01', 'note': ''},
            {'id': 'a', 'site': '邮箱', 'username': '重复的一份不该出现'},
            ..._added,
          ];
        case 'vaultReveal':
          return _demoPass;
        case 'vaultCopy':
          return true;
        case 'vaultAdd':
          final a = Map<String, dynamic>.from(call.arguments as Map);
          _added.add({
            'id': 'added-${_added.length}',
            'site': a['site'],
            'username': a['username'],
            'note': a['note'],
          });
          return true;
        default:
          return null;
      }
    });
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final p in [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc'
    ]) {
      final f = File(p);
      if (!await f.exists()) continue;
      has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      final f = File(
          '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (await f.exists()) {
        final i = FontLoader('MaterialIcons');
        i.addFont(f.readAsBytes().then((b) => ByteData.sublistView(b)));
        await i.load();
      }
    }
  });

  ThemeData theme() {
    final base = xiTheme(true);
    return base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSansCJK'),
      dialogTheme: base.dialogTheme.copyWith(
        titleTextStyle:
            base.dialogTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSansCJK'),
        contentTextStyle: base.dialogTheme.contentTextStyle
            ?.copyWith(fontFamily: 'NotoSansCJK'),
      ),
    );
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme(),
          home: const PasswordVaultPage()));
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('vault list search add, password hidden until tapped',
      (tester) async {
    await pump(tester);
    expect(find.text('共 2 条'), findsOneWidget);
    expect(find.text('本机加密'), findsOneWidget);
    expect(find.text('新增'), findsOneWidget);
    // 加密导出/导入入口在（验证通过后才可点）
    expect(find.text('加密导出'), findsOneWidget);
    expect(find.text('导入'), findsOneWidget);
    expect(find.textContaining('重复的一份'), findsNothing);
    // 列表默认隐藏密码
    expect(find.textContaining('••••••••'), findsNWidgets(2));
    expect(find.textContaining(_demoPass), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/password-vault-list.png');

    // 搜索过滤
    await tester.enterText(find.byType(TextField).first, '学习');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('学习网站'), findsOneWidget);
    expect(find.text('邮箱'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump(const Duration(milliseconds: 300));

    // 点开一条：先隐藏，点眼睛才看，15 秒自动藏回
    await tester.tap(find.text('邮箱'));
    await tester.pumpAndSettle();
    expect(find.text('复制密码'), findsOneWidget);
    expect(find.textContaining(_demoPass), findsNothing);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/password-vault-detail.png');
    await tester.tap(find.byTooltip('看一眼'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(_demoPass), findsOneWidget);
    expect(calls, contains('vaultReveal'));
    await tester.pump(const Duration(seconds: 16));
    expect(find.textContaining(_demoPass), findsNothing);

    // 复制走原生（30 秒自动清剪贴板在原生侧）
    await tester.tap(find.text('复制密码'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, contains('vaultCopy'));
    expect(find.textContaining('30 秒后自动清掉剪贴板'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    // 等复制提示条消失，免得截进新增子页
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 新增子页：标签在上，空着先校验不发请求
    calls.clear();
    await tester.tap(find.text('新增'));
    await tester.pumpAndSettle();
    expect(find.text('记一条密码'), findsOneWidget);
    expect(find.text('网站 / 应用'), findsOneWidget);
    await expectGoldenFile(find.byType(MaterialApp), 'goldens/password-vault-add.png');
    await tester.tap(find.text('存起来'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('先写网站或应用名'), findsOneWidget);
    expect(calls, isNot(contains('vaultAdd')));
    await tester.enterText(find.byType(TextField).at(1), '演示站');
    await tester.enterText(find.byType(TextField).at(3), _demoPass);
    await tester.tap(find.text('存起来'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, contains('vaultAdd'));
    await tester.pump(const Duration(milliseconds: 600));
  });
}
