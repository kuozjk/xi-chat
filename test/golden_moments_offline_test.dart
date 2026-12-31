import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'golden_helper.dart';
import 'package:xi_chat/theme/tokens.dart';
import 'package:xi_chat/pages/home_page.dart';
import 'package:xi_chat/character/character.dart';
import 'package:xi_chat/moments/moments_cache.dart';
import 'package:xi_chat/xi_paths.dart';
void main(){
 setUpAll(() async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('xi/audio'),(c) async=>null);
  XiPaths.dirOverride = Directory.systemTemp.createTempSync('xicore_mom').path;
  final cid=CharacterStore.I.profile.id;
  await MomentsCache.save(cid,[
   {'id':'m1','by':'xi','text':'今天去看了海，风把头发吹得乱七八糟。','time':DateTime.now().millisecondsSinceEpoch-3600000,'liked':true,'characterId':cid,'comments':[{'by':'me','text':'下次一起'}]},
   {'id':'m2','by':'me','text':'晚自习后想吃热乎的面。','time':DateTime.now().millisecondsSinceEpoch-86400000,'liked':false,'characterId':cid,'comments':[]},
   {'id':'m3','by':'xi','text':'别的角色的动态不该出现','time':DateTime.now().millisecondsSinceEpoch,'characterId':'other','comments':[]},
  ]);
  final loader=FontLoader('NotoSansCJK'); var has=false;
  for(final p in ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc','/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']){final f=File(p); if(!await f.exists())continue; has=true; loader.addFont(Future.value(ByteData.sublistView(await f.readAsBytes())));}
  if(has) await loader.load();
  final root=Platform.environment['FLUTTER_ROOT'];
  if(root!=null){final f=File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'); if(await f.exists()){final i=FontLoader('MaterialIcons'); i.addFont(f.readAsBytes().then((b)=>ByteData.sublistView(b))); await i.load();}}
 });
 testWidgets('moments offline cache', (tester) async {
  tester.view.physicalSize=const Size(780,1688); tester.view.devicePixelRatio=2; addTearDown(tester.view.reset);
  final theme=xiTheme(true);
  await tester.runAsync(() async { await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner:false, theme:theme.copyWith(textTheme:theme.textTheme.apply(fontFamily:'NotoSansCJK')), home:const HomePage())); await Future.delayed(const Duration(milliseconds:500)); });
  await tester.tap(find.text('动态').last);
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds:500))); await tester.pump(const Duration(milliseconds:300));
  expect(find.textContaining('今天去看了海'), findsOneWidget);
  expect(find.textContaining('别的角色'), findsNothing);
  expect(find.text('离线 · 本机动态'), findsOneWidget);
  expect(find.text('重试'), findsOneWidget);
  await expectGoldenFile(find.byType(MaterialApp), 'goldens/moments-offline.png');
 });
}
