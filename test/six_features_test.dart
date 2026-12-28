import 'package:baatly/theme/palettes.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:baatly/screens/chat/undo_pill.dart';
import 'dart:async';
import 'dart:convert';

import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/downloads.dart';
import 'package:baatly/data/living.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Living messages: the whole message, in English and Hinglish', () {
    const yes = {
      'I miss you': Living.miss, 'I miss youuu ❤️': Living.miss, 'Love you 👨‍👩‍👧': Living.love, 'Good night': Living.night, 'Good night jaan 😘': Living.night, 'Shubh ratri': Living.night,
      'Congratulations!!': Living.congrats, 'Bahut bahut badhai ho': Living.congrats, 'Badhai ho 🎉': Living.congrats, 'Sorry': Living.sorry, 'Sorry yaar': Living.sorry, 'Maaf karna': Living.sorry,
      'I love you': Living.love, 'Love you too': Living.love, 'Happy Birthday': Living.birthday, 'Janamdin mubarak bhai': Living.birthday, 'Chai piyoge?': Living.chai,
      'शुभ रात्रि': Living.night, 'चाय पियोगे?': Living.chai,
    };
    yes.forEach((t, l) => expect(LivingMessages.of(t), l, reason: t));
    for (final t in ['Sorry, I am in a meeting', 'Good night, call me tomorrow', 'I miss you at work, bro said no', 'love', 'happy', '', '❤️', 'no sorry', 'Kal chai piyoge kya']) {
      expect(LivingMessages.of(t), null, reason: t);
    }
  });

  testWidgets('Undo time: the tapped choice stays, also when the whole app redraws', (t) async {
    SharedPreferences.setMockInitialValues({});
    final s = AppState.instance..undoSeconds = 0;
    // Like the app: everything is built again, with a new theme, on every change.
    await t.pumpWidget(ListenableBuilder(listenable: s, builder: (_, __) => MaterialApp(theme: AppTheme.light(paletteAt(s.undoSeconds ~/ 5)), home: const UndoTimeScreen())));
    for (final (i, v) in UndoTimeScreen.choices.indexed) {
      await t.tap(find.text(UndoTimeScreen.label(v)));
      await t.pumpAndSettle();
      expect(s.undoSeconds, v);
      final on = [for (final x in t.widgetList<Icon>(find.byType(Icon))) if (x.icon == Icons.radio_button_checked_rounded || x.icon == Icons.radio_button_off_rounded) x.icon == Icons.radio_button_checked_rounded];
      expect(on, [for (var k = 0; k < 4; k++) k == i]);
    }
    s.undoSeconds = 0;
  });

  test('A scene plays once, and only for something fresh', () {
    final now = DateTime.now();
    Message m(String id, String t, Duration ago, {bool me = false}) => Message(id: id, text: t, fromMe: me, time: now.subtract(ago));
    final l = [m('a', 'Good night', const Duration(hours: 3)), m('b', 'ok', Duration.zero)];
    expect(LivingMessages.next(l, now)?.$2, Living.night);
    expect(LivingMessages.next(l, now), null);
    expect(LivingMessages.next([m('c', 'Sorry', const Duration(days: 1))], now), null);
    expect(LivingMessages.next([m('d', 'Sorry', const Duration(minutes: 5), me: true)], now), null);
    expect(LivingMessages.next([m('e', 'Sorry', Duration.zero, me: true)..media = {'un': 1}], now), null); // can still be taken back
  });

  test('A branch keeps its origin, and its messages stay out of All', () {
    final c = Chat(id: 'c', name: 'Rakesh', initials: 'R', colorIndex: 0, peerId: 'p', messages: [
      for (final i in ['a', 'b']) Message(id: i, text: i, fromMe: false, time: DateTime(2026)),
    ]);
    c.applyTopic({'op': 'set', 'i': 'g', 'n': 'Goa', 'c': 0, 'a': 5, 'f': {'m': 'a', 'u': 'p', 't': 'x' * 500, 'a': 1}});
    expect((c.topicById('g')!.from!['t'] as String).length, Topic.maxWords);
    c.applyTopic({'op': 'set', 'i': 'g', 'n': 'Goa trip', 'c': 0, 'a': 6}); // renamed on an older BAATLY
    expect((c.topicById('g')!.name, c.topicById('g')!.from!['m']), ('Goa trip', 'a'));
    c.messages[1].topic = 'g';
    c.topicById('g')!.unread = 1;
    final back = Chat.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
    expect([for (final m in back.messages) back.inBranch(m)], [false, true]);
    expect((back.branchUnread, back.branchesOf(back.messages.first).length), (1, 1));
    // Reading the chat doesn't read the branch.
    AppState.instance.chats.add(back);
    AppState.instance.readReceipts = true;
    Messenger.instance.markRead(back);
    expect([for (final m in back.messages) m.readSent], [true, false]);
    back.applyTopic({'op': 'del', 'i': 'g'});
    expect(back.inBranch(back.messages[1]), false);
    AppState.instance.chats.remove(back);
  });

  test('Downloads: two at a time, "first" goes alone, pause and go on', () async {
    final run = <String, Completer<String?>>{};
    final d = Downloads.test((m) {
      m.busy = true;
      final c = run[m.id] = Completer<String?>();
      return c.future.whenComplete(() => m.busy = false);
    });
    Message f(String id) => Message(id: id, text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.doc, media: {'id': id, 'name': id, 'size': 50 << 20, 'cv': 2});
    final l = [for (final x in ['a', 'b', 'c', 'd']) f(x)];
    // What the messenger does when a transfer is stopped.
    Future<void> settle() async {
      for (final x in d.list.toList()) {
        if (x.m.stopped && run[x.m.id]?.isCompleted == false) run[x.m.id]!.complete(null);
      }
      await Future<void>.delayed(Duration.zero);
    }

    final got = [for (final m in l) d.add(m)];
    List<String> going() => [for (final x in d.list) if (x.running) x.m.id];
    expect(going(), ['a', 'b']);
    expect((l[2].waiting, d.why(d.of(l[2])!)), (true, 'Waiting'));
    d.putFirst(l[2]);
    await settle();
    expect(going(), ['c']);
    expect(d.why(d.of(l[0])!), 'Waiting for c');
    run['c']!.complete('/c');
    await settle();
    expect(await got[2], '/c');
    expect(going(), ['a', 'b']);
    expect(d.done.length, 1);
    d.pause(l[0]);
    await settle();
    expect(await got[0], null);
    expect(going(), ['b', 'd']);
    expect(d.why(d.of(l[0])!), 'Paused');
    d.remove(l[1]);
    run['b']!.complete(null); // it stops
    await settle();
    expect(await got[1], null);
    expect([for (final x in d.list) x.m.id], ['a', 'd']);
    d.resume(l[0]);
    expect(going(), ['a', 'd']);
    run['a']!.complete(null); // the connection broke
    await settle();
    expect(d.why(d.of(l[0])!), 'Stopped. Tap to try again');
    d.wifi = false;
    d.setWifiOnly(l[0], true);
    d.resume(l[0]);
    expect(d.why(d.of(l[0])!), 'Waiting for Wi-Fi');
  });
}
