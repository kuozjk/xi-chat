import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/chat/session_cache.dart';
import 'package:xi_chat/xi_paths.dart';
void main(){
 setUpAll(() async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('xi/audio'),(c) async=>null);
  XiPaths.dirOverride = Directory.systemTemp.createTempSync('xicore_msg').path;
  await SessionCache.save(CharacterStore.I.profile.id,[
   {'sessionId':'s1','title':'晚自习后聊聊','preview':'今天复习得怎么样？','updatedAt':DateTime(2026,12,30,20,18).millisecondsSinceEpoch},
   {'sessionId':'s2','title':'周末计划','preview':'想去看海吗','updatedAt':DateTime(2026,12,30,20,18).millisecondsSinceEpoch-3600000},
  ]);
  final loader=FontLoader('NotoSansCJK'); var has=false;
  for(final p in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc','/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']){final f=File(p); if(!await f.exists())continue; has=true; loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));}
  if(has) await loader.load();
  final root=Platform.environment['FLUTTER_ROOT'];
  if(root!=null){final f=File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'); if(await f.exists()){final i=FontLoader('MaterialIcons'); i.addFont(f.readAsBytes().then((b)=>ByteData.sublistView(b))); await i.load();}}
 });
 testWidgets('messages offline cache', (tester) async {
  tester.view.physicalSize=const Size(780,1688); tester.view.devicePixelRatio=2; addTearDown(tester.view.reset);
  final theme=xiTheme(true);
  await tester.runAsync(() async { await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner:false, theme:theme.copyWith(textTheme:theme.textTheme.apply(fontFamily:'NotoSansCJK')), home:const HomePage())); await Future.delayed(const Duration(milliseconds:500)); });
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds:300))); await tester.pump(const Duration(milliseconds:300));
  expect(find.text('晚自习后聊聊'), findsOneWidget);
  expect(find.text('重试'), findsOneWidget);
  await expectGoldenFile(find.byType(MaterialApp), 'goldens/messages-offline.png');
 });
}
