import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/identities.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/settings/identities_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final ids = Identities.instance;
  final boss = Chat(id: 'boss', name: 'Rakesh Sir', initials: 'R', colorIndex: 0, peerId: 'boss');
  final mom = Chat(id: 'mom', name: 'Mummy', initials: 'M', colorIndex: 1, peerId: 'mom');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppState.instance.name = 'Suraj';
    AppState.instance.chats
      ..clear()
      ..addAll([boss, mom]);
    ids.mine
      ..clear()
      ..['family'] = Identity('family', 'Beta', 'Ghar', 0, null)
      ..['office'] = Identity('office', 'Suraj Kumar Thakur', 'Accounts & Finance', 0, null);
    ids.people
      ..clear()
      ..addAll({'boss': 'office', 'mom': 'family'});
    ids.groups.clear();
  });

  Widget app(Widget w) => MaterialApp(theme: AppTheme.dark(), home: w);
  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('The list shows every identity on a small phone', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(const SplitIdentityScreen()));
    await tester.pump();
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Suraj Kumar Thakur'), findsOneWidget);
    expect(find.text('1 person'), findsNWidgets(2));
    expect(find.text('Set a photo, name and about'), findsOneWidget); // Friends isn't set up
  });

  testWidgets('Editing one: its people are ticked, others say where they are', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(const EditIdentityScreen(kind: 'office')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Accounts & Finance'), findsOneWidget);
    expect(find.text('In Family'), findsOneWidget);
    await tester.tap(find.text('Mummy'));
    await tester.pump();
    expect(find.text('Moves here from Family'), findsOneWidget);
  });

  testWidgets('Strangers get only the first letter to start with', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(const EditIdentityScreen(kind: 'unknown')));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'S');
  });

  testWidgets('The strip says who I am here, and warns in a mixed group', (tester) async {
    phone(tester);
    final group = Chat(id: 'g_1', name: 'Diwali Party', initials: 'D', colorIndex: 0, isGroup: true, groupId: '1')..members = ['boss', 'mom', 'x'];
    await tester.pumpWidget(app(Scaffold(body: Column(children: [IdentityStrip(chat: boss), IdentityStrip(chat: group)]))));
    expect(find.text('Rakesh Sir sees you like this'), findsOneWidget);
    expect(find.text('People from Family and Office are here'), findsOneWidget);
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('Main profile'), findsOneWidget);
  });

  test('In a group, the name someone chose there is shown', () {
    final g = Chat(id: 'g_2', name: 'G', initials: 'G', colorIndex: 0, isGroup: true, groupId: '2')..faces = {'u9': {'n': 'S K Thakur', 'v': 0}};
    expect(Messenger.instance.nameIn(g, 'u9'), 'S K Thakur');
    expect(Chat.fromJson(g.toJson()).faces['u9']!['n'], 'S K Thakur');
  });
}
