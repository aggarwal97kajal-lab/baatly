import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/ghost_send.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Message mine(int ago, {Map<String, dynamic>? md, String? error}) => Message(id: 'm$ago', text: 'x', fromMe: true, time: DateTime.now().subtract(Duration(seconds: ago)), media: md)..error = error;

  test('slow mode: only my own sent messages count', () {
    final g = Chat(id: 'g', name: 'G', initials: 'G', colorIndex: 0, groupId: 'g', isGroup: true)..slow = 30;
    final m = Messenger.instance;
    expect(m.slowUntil(g), isNull);
    g.messages.add(mine(40));
    expect(m.slowUntil(g), isNull);
    g.messages.add(mine(10, error: 'Not sent'));
    g.messages.add(mine(5, md: {'sched': 1}));
    expect(m.slowUntil(g), isNull);
    g.messages.add(mine(10));
    expect(m.slowUntil(g)!.difference(DateTime.now()).inSeconds, inInclusiveRange(18, 20));
    g.slow = 0;
    expect(m.slowUntil(g), isNull);
    final back = Chat.fromJson((g..slow = 60).toJson());
    expect(back.slow, 60);
  });

  test('a multi-reply reads well as plain text', () {
    expect(multiReplyText([(who: 'Neha', asked: 'Which hotel?', answer: 'Sea View'), (who: '', asked: 'When?', answer: 'At 6')]), 'Neha: “Which hotel?”\nSea View\n\n“When?”\nAt 6');
  });

  testWidgets('the countdown ends by itself', (t) async {
    var over = false;
    await t.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: SlowStrip(until: DateTime.now().add(const Duration(seconds: 2)), of: 10, onOver: () => over = true))));
    await t.pump(const Duration(seconds: 1));
    expect(over, isFalse);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 100));
    expect(over, isTrue);
  });
}
