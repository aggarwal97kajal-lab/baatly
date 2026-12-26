import 'dart:io';

import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/screen_share_ui.dart';
import 'package:baatly/screens/home/status_editor.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  Widget app(Widget w) => MaterialApp(theme: AppTheme.dark(paletteAt(0)), home: w);
  late String photo;
  setUpAll(() {
    final im = img.Image(width: 300, height: 400);
    img.fill(im, color: img.ColorRgb8(20, 120, 200));
    photo = '${Directory.systemTemp.createTempSync().path}/p.jpg';
    File(photo).writeAsBytesSync(img.encodeJpg(im));
  });

  testWidgets('The photo opens in the editor, and the pencil draws and undoes', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(app(PhotoStatusScreen(paths: [photo])));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.text('Add a caption…'), findsOneWidget);
    for (final tip in ['Music', 'Crop and rotate', 'Stickers', 'Text', 'Draw']) {
      expect(find.byTooltip(tip), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Draw'));
    await tester.pump();
    await tester.dragFrom(const Offset(400, 600), const Offset(100, 100));
    await tester.pump();
    expect(find.byTooltip('Undo'), findsOneWidget);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(find.byTooltip('Undo'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Add a caption…'), findsOneWidget);
  });

  test('A label can be grabbed where it is, also when moved', () {
    final l = PhotoLabel('Hello')..at = const Offset(0.25, 0.75);
    expect(l.hit(const Offset(100, 300), const Size(400, 400)), isTrue);
    expect(l.hit(const Offset(300, 60), const Size(400, 400)), isFalse);
  });

  testWidgets('A finished screen share shows how long it was, without Watch', (tester) async {
    final chat = Chat(id: 'c', name: 'Asha', initials: 'A', colorIndex: 0);
    final m = Message(id: 's1', text: '', fromMe: false, time: DateTime(2026, 12, 26), kind: Messenger.kindOf('screen'), media: {'type': 'screen'});
    Widget card() => app(Scaffold(body: ScreenContent(chat: chat, m: m, fg: Colors.white, accent: Colors.white)));
    await tester.pumpWidget(card());
    expect(find.text('Watch'), findsOneWidget);
    m.media!.addAll({'stopped': true, 'secs': 65});
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(card());
    expect(find.text('Ended · 1 min'), findsOneWidget);
    expect(find.text('Watch'), findsNothing);
  });
}
