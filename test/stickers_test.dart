import 'dart:io';
import 'dart:ui' as ui;

import 'package:baatly/data/sticker_packs.dart';
import 'package:baatly/data/stickers.dart';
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

  test('all packs are in the app, each sticker with a see-through background, and the animated ones move', () async {
    await s.load();
    expect([for (final x in StickerSet.values) s.packsOf(x).length], [24, 24, 3]);
    final all = [for (final p in s.packs) ...s.of(p)];
    expect(all.length, 216 + 216 + 36);
    expect(all.map((x) => x.id).toSet().length, all.length);
    for (final x in all) {
      expect(x.label, isNot('Sticker'));
      final b = await rootBundle.load(x.asset);
      final codec = await ui.instantiateImageCodec(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
      expect(codec.frameCount, x.name.startsWith('motion_') ? 12 : s.moves(x) ? 20 : 1, reason: x.name);
      final img = (await codec.getNextFrame()).image;
      final px = (await img.toByteData())!;
      expect([img.width, img.height, px.getUint8(3), px.getUint8(px.lengthInBytes - 1)], [img.height, x.name.startsWith('motion_') ? 256 : 512, 0, 0], reason: x.name);
      img.dispose();
    }
  });

  test('it is sent exactly as it is in the app', () async {
    for (final x in [s.of(s.packs[3]).first, s.of(s.packsOf(StickerSet.motion)[2])[4], s.of(s.packsOf(StickerSet.duo)[2])[0]]) {
    final path = (await s.fileOf(x))!;
    final b = await rootBundle.load(x.asset);
    expect(File(path).readAsBytesSync(), b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    expect(await s.fileOf(x), path);
    // Saved to My stickers: the same file, still moving.
    await StickerStore.instance.add(path);
    expect(StickerStore.instance.mine.first, endsWith('.webp'));
    expect(File(StickerStore.instance.mine.first).readAsBytesSync(), File(path).readAsBytesSync());
    }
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
    for (final p in s.packs.take(6)) {
      for (final x in s.of(p)) {
        await s.used(x);
      }
    }
    expect(s.recents.length, 40);
  });

  testWidgets('pick a pack, hold to look, send', (t) async {
    final sent = <String?>[];
    await t.runAsync(() => s.load());
    await t.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: SizedBox(height: 400, child: StickerPanel(onSend: (p, {pack}) => sent.add(pack), onCreate: () {})))));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('tab_Baatu Bolta Hai')));
    await t.pumpAndSettle();
    final x = s.of(s.packs.first).first;
    await t.longPress(find.byKey(ValueKey(x.id)));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Add to favourites'));
    await t.pumpAndSettle();
    expect(s.liked(x), true);
    await t.tap(find.text('Send'));
    await t.pumpAndSettle();
    // Files are read in real time, one step after another.
    for (var i = 0; i < 40 && sent.isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump();
    }
    expect(sent, [x.name]);
    // The animated ones have a place of their own.
    await t.tap(find.text('Baatu & Lyra'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('a:baatu_01.webp')), findsOneWidget);
    await t.tap(find.text('Animated'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('a:motion_1_1.webp')), findsOneWidget);
  });
}
