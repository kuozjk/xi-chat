import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/chat/file_kind.dart';
import 'package:xi_chat/pages/chat_page.dart';
import 'package:xi_chat/pages/professional_page.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/tide_markdown.dart';

ThemeData testTheme() {
  final theme = xiTheme(true);
  return theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'NotoSansCJK'));
}

Widget wrap(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: testTheme(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  group('媒体格式识别', () {
    test('.mov/.mkv/.webm 是视频，.ogg/.flac 是音频', () {
      for (final name in ['a.mov', 'a.mkv', 'a.webm', 'a.MP4']) {
        final a = normalizeAttachment(
            {'name': name, 'mime': 'application/octet-stream', 'kind': 'file'});
        expect(a['kind'], 'video', reason: name);
        expect((a['mime'] as String).startsWith('video/'), isTrue,
            reason: name);
      }
      for (final name in ['a.ogg', 'a.flac', 'a.opus']) {
        final a =
            normalizeAttachment({'name': name, 'mime': '', 'kind': 'file'});
        expect(a['kind'], 'voice', reason: name);
        expect((a['mime'] as String).startsWith('audio/'), isTrue,
            reason: name);
      }
    });

    test('已有真 mime 不被扩展名覆盖（语音条 audio/webm 不变视频）', () {
      final a = normalizeAttachment(
          {'name': 'voice-1.webm', 'mime': 'audio/webm', 'kind': 'voice'});
      expect(a['mime'], 'audio/webm');
      expect(a['kind'], 'voice');
    });

    test('apk/pdf/office 识别', () {
      expect(isApkFile('x.apk', 'application/octet-stream'), isTrue);
      expect(isExternallyOpenable('x.pdf', ''), isTrue);
      expect(isExternallyOpenable('x.docx', ''), isTrue);
      expect(isExternallyOpenable('x.txt', 'text/plain'), isFalse);
      expect(safeLocalFileName('../etc/passwd'), 'etc_passwd');
      expect(safeLocalFileName('a/b.apk'), 'a_b.apk');
    });
  });

  group('诊断脱敏', () {
    test('JSON 引号、查询参数、cookie、非 sk 前缀都藏', () {
      final fake = 'FAKEVALUE0123456789';
      final raw = [
        '{"api_key": "$fake", "model": "m1"}',
        "{'token': '$fake'}",
        'GET https://example.com/v1?key=$fake&model=m1',
        'GET https://example.com/v1?api_key=$fake&x=1',
        'Cookie: session=$fake; theme=dark',
        'Set-Cookie: sid=$fake; HttpOnly',
        'auth ghp_${'A' * 24} done',
        'auth AKIA${'B' * 16} done',
        'password: "$fake"',
      ].join('\n');
      final safe = redactDiagnosticText(raw);
      expect(safe, isNot(contains(fake)));
      expect(safe, isNot(contains('ghp_')));
      expect(safe, isNot(contains('AKIA')));
      expect(safe, contains('"model": "m1"'));
      expect(safe, contains('model=m1'));
      expect(safe, contains('[已隐藏]'));
    });
  });

  group('Markdown 链接与图片', () {
    testWidgets('Markdown 链接点开先风险提示，不直接跳', (tester) async {
      await tester
          .pumpWidget(wrap(const TideMarkdown('看[这个页面](https://bit.ly/abc)吧')));
      await tester.pump();
      await tester.tap(find.text('这个页面'));
      await tester.pumpAndSettle();
      expect(find.text('这个链接有点可疑'), findsOneWidget);
      expect(find.textContaining('真域名：bit.ly'), findsOneWidget);
      expect(find.text('不打开'), findsOneWidget);
    });

    testWidgets('动态裸链接可点且走风险提示', (tester) async {
      await tester.pumpWidget(wrap(const TideMarkdown(
          '链接 https://example.com/page 好',
          linkifyBareUrls: true)));
      await tester.pump();
      await tester.tap(find.text('https://example.com/page'));
      await tester.pumpAndSettle();
      expect(find.text('打开这个链接？'), findsOneWidget);
      expect(find.textContaining('真域名：example.com'), findsOneWidget);
    });

    testWidgets('https 图片渲染，http 先占位，file 不加载', (tester) async {
      await tester.pumpWidget(
          wrap(const TideMarkdown('![风景](https://example.com/a.png)\n\n'
              '![旧图](http://example.com/b.png)\n\n'
              '![本地](file:///etc/passwd)')));
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining('http 图片不加密'), findsOneWidget);
      expect(find.textContaining('不安全，没加载'), findsOneWidget);
    });
  });

  group('文件页打开方式', () {
    testWidgets('APK 有安装入口，强确认后才安装', (tester) async {
      String? installed;
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: testTheme(),
        home: ChatFilePreviewPage(
          attachment: const {
            'id': 'a1',
            'name': 'tool.apk',
            'mime': 'application/octet-stream',
            'size': 1024,
          },
          loader: (id) async => utf8.encode('apk-bytes'),
          saver: (n, m, b) async => true,
          installer: (name, bytes) async => installed = name,
        ),
      ));
      await tester.pump();
      expect(find.text('安装这个应用'), findsOneWidget);
      expect(find.text('下载到手机'), findsOneWidget);
      await tester.tap(find.text('安装这个应用'));
      await tester.pumpAndSettle();
      expect(find.text('安装这个应用？'), findsOneWidget);
      expect(installed, isNull);
      await tester.tap(find.text('确认安装'));
      await tester.pumpAndSettle();
      expect(installed, 'tool.apk');
    });

    testWidgets('PDF 有用其他应用打开入口', (tester) async {
      String? openedMime;
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: testTheme(),
        home: ChatFilePreviewPage(
          attachment: const {
            'id': 'p1',
            'name': '讲义.pdf',
            'mime': 'application/octet-stream',
          },
          loader: (id) async => utf8.encode('%PDF-fake'),
          saver: (n, m, b) async => true,
          externalOpener: (name, mime, bytes) async => openedMime = mime,
        ),
      ));
      await tester.pump();
      expect(find.text('用其他应用打开'), findsOneWidget);
      await tester.tap(find.text('用其他应用打开'));
      await tester.pumpAndSettle();
      expect(openedMime, 'application/pdf');
    });
  });
}
