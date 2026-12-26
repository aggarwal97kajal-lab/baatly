import 'package:baatly/screens/chat/capsule_animation.dart';
import 'package:baatly/data/e2e.dart';
import 'package:baatly/data/capsules.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/capsule_screens.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Message _capsule(DateTime at) => Message(
      id: 'c1',
      text: '',
      fromMe: false,
      time: DateTime(2026, 11, 8),
      kind: Messenger.kindOf('capsule'),
      media: {'type': 'capsule', 'title': 'Diwali 2026', 'at': at.millisecondsSinceEpoch, 'np': 4, 'na': 1, 'nt': 1},
    );

void main() {
  Widget app(Widget w) => MaterialApp(theme: AppTheme.dark(paletteAt(0)), home: w);

  test('A capsule survives being saved to the phone', () {
    final m = Message.fromJson(_capsule(DateTime(2027, 11, 8)).toJson());
    expect(m.kind, MsgKind.capsule);
    expect(Capsules.opensAt(m), DateTime(2027, 11, 8));
    expect(Capsules.isOpen(m), isFalse);
  });

  testWidgets('A locked capsule shows its date and does not open', (tester) async {
    await tester.pumpWidget(app(Scaffold(body: Center(child: CapsuleContent(m: _capsule(DateTime(2099, 11, 8)), fg: Colors.white, accent: Colors.white)))));
    expect(find.text('Diwali 2026'), findsOneWidget);
    expect(find.text('4 photos · 1 voice note · a message'), findsOneWidget);
    expect(find.text('Opens 8 November 2099'), findsOneWidget);
    await tester.tap(find.text('Diwali 2026'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('This capsule opens on 8 November 2099'), findsOneWidget);
    expect(find.byType(CapsuleViewScreen), findsNothing);
  });

  testWidgets('An opened capsule shows the message inside', (tester) async {
    final m = _capsule(DateTime(2020));
    m.media!['open'] = {'note': 'Happy Diwali!', 'items': <Map<String, dynamic>>[]};
    await tester.pumpWidget(app(CapsuleViewScreen(m: m)));
    expect(find.text('Happy Diwali!'), findsOneWidget);
  });

  test('A shared contact that lost its type is shown as a contact again', () {
    final m = Message(id: 'k1', text: '', fromMe: false, time: DateTime(2026, 12, 25), media: {'name': 'Asha', 'phone': '+911234567890'});
    expect(Message.fromJson(m.toJson()).kind, MsgKind.contact);
  });

  test('A box locked with a chosen key opens with that key only', () async {
    final key = List<int>.filled(32, 7);
    final box = await E2E.lockWith([1, 2, 3], key);
    expect(await E2E.unlockInBackground(box, key), [1, 2, 3]);
    await expectLater(E2E.unlockInBackground(box, List<int>.filled(32, 8)), throwsA(anything));
  });

  for (final lock in [true, false]) {
    testWidgets('The ${lock ? 'locking' : 'opening'} animation plays through and closes itself', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const pieces = [CapsulePiece('image'), CapsulePiece('video'), CapsulePiece('voice'), CapsulePiece('note', text: 'Merry Christmas')];
      Widget page(BuildContext context) => TextButton(onPressed: () => CapsuleAnimation.play(context, lock: lock, title: 'Xmas', date: '25 Dec', pieces: pieces), child: const Text('go'));
      await tester.pumpWidget(app(Scaffold(body: Builder(builder: page))));
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(CapsuleAnimation), findsOneWidget);
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(CapsuleAnimation), findsNothing);

      // A tap skips it.
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byType(CapsuleAnimation));
      await tester.pumpAndSettle();
      expect(find.byType(CapsuleAnimation), findsNothing);
    });
  }
}
