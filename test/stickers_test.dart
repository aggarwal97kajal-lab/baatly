import 'dart:io';
import 'dart:ui' as ui;

import 'package:baatly/data/sticker_packs.dart';
import 'package:baatly/screens/chat/sticker_panel.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('stk');
  final s = StickerPacks.instance;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
  });

  test('24 packs with 216 stickers are in the app, each with a see-through background', () async {
    await s.load();
    expect(s.packs.length, 24);
    final all = [for (final p in s.packs) ...s.of(p)];
    expect(all.length, 216);
    expect(all.map((x) => x.id).toSet().length, 216);
    for (final x in all) {
      expect(x.label, isNot('Sticker'));
      final b = await rootBundle.load(x.asset);
      final img = (await (await ui.instantiateImageCodec(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes))).getNextFrame()).image;
      final px = (await img.toByteData())!;
      expect([img.width, img.height, px.getUint8(3), px.getUint8(px.lengthInBytes - 1)], [512, 512, 0, 0], reason: x.name);
      img.dispose();
    }
  });

  test('it is sent exactly as it is in the app', () async {
    final x = s.of(s.packs[3]).first;
    final path = (await s.fileOf(x))!;
    final b = await rootBundle.load(x.asset);
    expect(File(path).readAsBytesSync(), b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    expect(await s.fileOf(x), path);
  });

  test('only real sticker names are taken from a message', () {
    expect(StickerPacks.known(s.packs.first.files.first), s.packs.first.files.first);
    for (final bad in [null, 5, '', '../brand/baatu.webp', '99_not_there_1.webp', '01_baatu_bolta_hai_1.webp/../x']) {
      expect(StickerPacks.known(bad), null);
    }
  });

  test('recent and favourites', () async {
    final a = s.of(s.packs[0])[0], b = s.of(s.packs[1])[1];
    await s.used(a);
    await s.used(b);
    await s.used(a);
    expect(s.recents.map((x) => x.id), [a.id, b.id]);
    await s.like(b, true);
    expect([s.liked(b), s.liked(a)], [true, false]);
    await s.like(b, false);
    expect(s.favourites, isEmpty);
    for (final p in s.packs) {
      for (final x in s.of(p)) {
        await s.used(x);
      }
    }
    expect(s.recents.length, 40);
  });

  testWidgets('pick a pack, hold to look, send', (t) async {
    final sent = <String?>[];
    await t.runAsync(() => s.load());
    await t.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: SizedBox(height: 330, child: StickerPanel(onSend: (p, {pack}) => sent.add(pack), onCreate: () {})))));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Baatu Bolta Hai').first);
    await t.pumpAndSettle();
    final x = s.of(s.packs.first).first;
    await t.longPress(find.byKey(ValueKey(x.id)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Add to favourites'));
    await t.pumpAndSettle();
    expect(s.liked(x), true);
    await t.runAsync(() async {
      await t.tap(find.text('Send'));
      await t.pump();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    expect(sent, [x.name]);
  });
}
