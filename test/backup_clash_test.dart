import 'dart:convert';

import 'package:baatly/data/api.dart';
import 'package:baatly/data/backup.dart';
import 'package:baatly/data/group_calls.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/call/group_call_screen.dart';
import 'package:baatly/screens/call/reactions.dart';
import 'package:baatly/screens/settings/chats_settings.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Backing up asks only when chats would be lost', () {
    bool q(int here, int? there, bool mine) => BackupService.loses(here: here, there: there, mine: mine);
    // A new phone, or BAATLY installed again.
    expect([q(36, 4812, false), q(0, 1, false), q(0, null, false)], [true, true, true]);
    expect([q(4812, 4812, false), q(5000, 4812, false)], [false, false]);
    // The same phone, day after day; a few chats deleted.
    expect([q(100, 90, true), q(4000, 4812, true), q(10, null, true), q(3, 40, true)], [false, false, false, false]);
    // The same phone, and nearly everything gone.
    expect(q(20, 4812, true), true);
  });

  test('Counts what a saved file has', () {
    Chat c(String id, int n) => Chat(id: id, name: id, initials: 'A', colorIndex: 1, peerId: id, messages: [for (var i = 0; i < n; i++) Message(id: '$id$i', text: 'x', fromMe: true, time: DateTime(2026))]);
    expect(BackupService.countIn(jsonEncode({'chats': [c('a', 3).toJson(), c('b', 2).toJson(), c('c', 0).toJson()], 'peers': {}})), 5);
    expect(BackupService.countIn('{}'), 0);
  });

  Widget app(Widget w) => MaterialApp(theme: AppTheme.light(paletteAt(0)), home: Scaffold(body: w));

  for (final (tap, want) in [('Restore old chats first', true), ('Replace it', false), ('Cancel', null)]) {
    testWidgets('The question: $tap', (tester) async {
      Object? said = 'nothing';
      await tester.pumpWidget(app(Builder(builder: (c) => TextButton(onPressed: () async => said = await askBackupClash(c, BackupClash(at: DateTime(2026, 12, 12, 9, 5), size: 214 << 20, here: 36, messages: 4812)), child: const Text('go')))));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('4,812 messages'), findsOneWidget);
      expect(find.text('36 messages'), findsOneWidget);
      expect(tester.takeException(), null);
      await tester.ensureVisible(find.text(tap));
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
      expect(said, want);
    });
  }

  testWidgets('An older backup, not counted yet, shows when it was made', (tester) async {
    await tester.pumpWidget(app(Builder(builder: (c) => TextButton(onPressed: () => askBackupClash(c, BackupClash(at: DateTime(2026, 12, 12, 9, 5), size: 214 << 20, here: 0)), child: const Text('go')))));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.textContaining('12 December'), findsOneWidget);
    expect(find.text('0 messages'), findsOneWidget);
  });

  testWidgets('A group call: who is in, who still rings, and emoji only over whoever sent it', (tester) async {
    final s = GroupCallSession(id: 'grp-1', groupId: 'g', groupName: 'Nukkad Team', outgoing: true, video: false, state: GroupCallState.live);
    s.peers['neh'] = GroupPeer('neh')
      ..connected = true
      ..muted = true;
    s.asked['neh'] = DateTime.now();
    s.asked['rak'] = DateTime.now();
    s.asked['old'] = DateTime.now().subtract(const Duration(minutes: 1));
    expect(s.ringing.toList(), ['rak']);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(paletteAt(0)), home: GroupCallScreen(session: s)));
    expect(tester.takeException(), null);
    expect(find.textContaining('ringing…'), findsOneWidget);
    expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
    await tester.tap(find.text('React'));
    await tester.pump();
    expect(find.byType(ReactionBar), findsOneWidget);
    s.reactions.add(('neh', '❤️'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.descendant(of: find.byType(FlyingEmoji), matching: find.text('❤️')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.descendant(of: find.byType(FlyingEmoji), matching: find.text('❤️')), findsNothing);
    expect(Api.instance.userId, null);
    await tester.pumpWidget(const SizedBox());
  });
}
