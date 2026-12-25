import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/memory_lane_screen.dart';
import 'package:baatly/screens/chat/rewind_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:baatly/widgets/mini_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget home) => MaterialApp(theme: AppTheme.dark(paletteAt(0)), home: home);

void main() {
  final chat = AppState.instance.chats.firstWhere((c) => !c.isGroup && c.messages.length > 2);

  test('Reactions from others are saved and counted', () {
    final m = Message(id: 'x1', text: 'Hi', fromMe: true, time: DateTime(2026, 3, 14), reaction: '👍');
    m.reactions['u1'] = '👍';
    m.reactions['u2'] = '❤️';
    final back = Message.fromJson(m.toJson());
    expect(back.reactions, {'u1': '👍', 'u2': '❤️'});
    expect(back.reactionLine, '👍❤️ 3');
  });

  test('Vanish mode messages never show up in memories', () {
    final all = keepsakes(chat);
    chat.vanishKeep = [all.first.id];
    expect(keepsakes(chat).map((m) => m.id), [all.first.id]);
    chat.vanishKeep = null;
  });

  testWidgets('Chat Rewind plays the picked day to the end', (tester) async {
    // Tall like a phone, so the whole calendar and the button are on screen.
    tester.view.physicalSize = const Size(800, 1700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(RewindScreen(chat: chat)));
    final replay = find.byType(FilledButton);
    await tester.tap(replay);
    for (var i = 0; i < 400 && find.text('That was the whole day').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('That was the whole day'), findsOneWidget);
  });

  testWidgets('Memory Lane goes through all its pages', (tester) async {
    final year = chat.messages.last.time.year;
    await tester.pumpWidget(_app(MemoryLaneScreen(chat: chat, year: year)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Your $year together'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tapAt(const Offset(700, 300));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Share recap'), findsOneWidget);
  });
}
