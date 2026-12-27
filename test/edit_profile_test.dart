import 'dart:async';

import 'package:baatly/data/api.dart';
import 'package:baatly/data/app_state.dart';
import 'package:baatly/screens/home/status_tab.dart';
import 'package:baatly/screens/settings/edit_profile.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget app(Widget w) => MaterialApp(theme: AppTheme.dark(), home: Scaffold(body: w));

  testWidgets('A taken username is said under the field, while typing and on Save, and the sheet stays', (t) async {
    AppState.instance.username = 'suraj';
    AppState.instance.name = 'Suraj';
    final saved = <String>[];
    await t.pumpWidget(app(Builder(
      builder: (c) => TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: c,
          builder: (_) => EditProfile(
            available: (u) async => u != 'riya',
            save: (n, u, a) async {
              if (u == 'late') throw ApiException(409, 'USERNAME_TAKEN', 'This username is already taken');
              saved.add(u);
            },
          ),
        ),
        child: const Text('go'),
      ),
    )));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('username'));
    await t.enterText(field, 'riya');
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.text('This username is already taken'), findsOneWidget);
    // Free a moment ago, taken when saving.
    await t.enterText(field, 'late');
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.text('Available'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pump();
    await t.pump();
    expect(find.text('This username is already taken'), findsOneWidget);
    expect(find.text('Edit profile'), findsOneWidget);
    expect(AppState.instance.username, 'suraj');
    await t.enterText(field, 'suraj.t');
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved, ['suraj.t']);
    expect(find.text('Edit profile'), findsNothing);
    expect(AppState.instance.username, 'suraj.t');
  });

  testWidgets('A story link turns while the story loads, and opens once', (t) async {
    final done = Completer<void>();
    var opened = 0;
    await t.pumpWidget(app(StoryLink(
      open: () {
        opened++;
        return done.future;
      },
      child: StoryLink.wait(const SizedBox(width: 60, height: 60)),
    )));
    await t.tap(find.byType(StoryLink));
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.tap(find.byType(StoryLink));
    done.complete();
    await t.pump();
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(opened, 1);
  });
}
