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
}
