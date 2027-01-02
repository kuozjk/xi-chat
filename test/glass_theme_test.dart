import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/widgets/glass.dart';
import 'package:xi_chat/widgets/tide.dart';

void main() {
  test('极光玻璃分级：hero20/group14 blur18 红停止', () {
    expect(XiGlass.fillDark, XiGlass.fillGroup);
    expect(XiGlass.blur, 18);
    expect(XiGlass.radius, 20);
    expect(XiRadius.card, 20);
    expect(XiRadius.hero, 20);
    expect(XiRadius.group, 14);
    expect(XiRadius.sheet, 24);
    expect(XiBrand.primaryGradA, const Color(0xFF12A594));
    expect(XiBrand.primaryGradB, const Color(0xFF0E7C86));
    expect(XiGlass.stop, const Color(0xFFFF4D4F));
    expect(XiPalette.dark.surface, XiGlass.fillDark);
    expect(XiPalette.dark.danger, XiGlass.stop);
    // 浅色保留
    expect(xiTheme(false).brightness, Brightness.light);
    expect(xiTheme(true).brightness, Brightness.dark);
  });

  testWidgets('滚动卡假玻璃不挂真模糊，固定层 blur18', (tester) async {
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
    expect(filters.single.filter, ImageFilter.blur(sigmaX: 18, sigmaY: 18));
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
  });
}
