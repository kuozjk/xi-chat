import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';

void main() {
  test('深色玻璃参考值：rgba(18,18,22,.55) blur24 圆角24 红停止', () {
    expect(XiGlass.fillDark, const Color(0x8C121216));
    expect(XiGlass.blur, 24);
    expect(XiGlass.radius, 24);
    expect(XiRadius.card, 24);
    expect(XiRadius.sheet, 24);
    expect(XiGlass.stop, const Color(0xFFFF453A));
    expect(XiPalette.dark.surface, XiGlass.fillDark);
    expect(XiPalette.dark.danger, XiGlass.stop);
    // 浅色保留
    expect(xiTheme(false).brightness, Brightness.light);
    expect(xiTheme(true).brightness, Brightness.dark);
  });

  testWidgets('滚动卡假玻璃不挂真模糊，固定层 blur24', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: xiTheme(true),
      home: const Scaffold(
        body: Column(children: [
          XiGlassCard(child: Text('card')),
          TideCard(child: Text('tide')),
          GlassBlur(child: Text('bar')),
          XiStopButton(onTap: null),
        ]),
      ),
    ));
    final filters =
        tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
    expect(filters, hasLength(1)); // 只有固定层 GlassBlur
    expect(filters.single.filter, ImageFilter.blur(sigmaX: 24, sigmaY: 24));
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
  });
}
