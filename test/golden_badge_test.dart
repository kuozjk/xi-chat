import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/design/badge_variants.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('NotoSansCJK');
    var has = false;
    for (final path in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc','/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']) {
      final f = File(path); if (!await f.exists()) continue; has = true;
      loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));
    }
    if (has) await loader.load();
  });
  for (var v = 0; v < 3; v++) {
    testWidgets('badge $v', (tester) async {
      tester.view.physicalSize = const Size(390, 844); tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: ThemeData(fontFamily: 'NotoSansCJK'), home: BadgeSamplePage(variant: v)));
      await tester.pump(const Duration(milliseconds: 200));
      await expectGoldenFile(find.byType(BadgeSamplePage), 'goldens/badge-$v.png');
    });
  }
}
