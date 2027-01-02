import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/character/template_avatar.dart';

void main() {
  testWidgets('AI娘 .b64 头像能解码显示（文件带换行）', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: TemplateAvatar(asset: 'assets/avatars/gpt.webp.b64', size: 64),
      ),
    ));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.person_rounded), findsNothing);
  });
}
