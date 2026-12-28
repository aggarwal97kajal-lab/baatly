import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/emoji_motion.dart';
import 'package:baatly/data/stickers.dart';
import 'package:baatly/screens/chat/emoji_message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EmojiMotion.load();
    // Read before the widgets ask: files can't be read while a test holds the clock.
    for (final e in ['😂', '❤️', '🔥', '🙏', '🎂', '🎉']) {
      await EmojiMotion.of(e);
    }
  });
  setUp(EmojiMessage.forget);
  tearDown(() => AppState.instance.movingEmoji = true);

  Future<EmojiMessageState> show(WidgetTester t, String text, {bool fresh = true, bool still = false, bool calm = false}) async {
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(data: MediaQueryData(disableAnimations: calm), child: Scaffold(body: Center(child: EmojiMessage(id: 'm', text: text, fresh: fresh, still: still)))),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return t.state<EmojiMessageState>(find.byType(EmojiMessage));
  }

  test('which messages it is for', () {
    expect([isBigEmoji('😂'), isBigEmoji('❤️🔥'), isBigEmoji('😂😂😂'), isBigEmoji('😂😂😂😂'), isBigEmoji('Haha 😂')], [true, true, true, false, false]);
    expect(EmojiMotion.split('❤️ 👍🏽'), ['❤️', '👍🏽']);
    expect([EmojiMotion.codeOf('❤️'), EmojiMotion.codeOf('👍🏽')], ['2764', '1f44d_1f3fd']);
  });

  test('pairs, in either order and with any skin tone', () {
    expect(EmojiCombo.count, greaterThan(40));
    expect(EmojiCombo.of(['❤️', '🔥'])!.style, ComboStyle.rise);
    expect(EmojiCombo.of(['🔥', '❤️'])!.style, ComboStyle.rise);
    expect(EmojiCombo.of(['🎉', '🎂'])!.style, ComboStyle.burst);
    expect(EmojiCombo.of(['🙏🏽', '🌸'])!.style, ComboStyle.rain);
    expect(EmojiCombo.of(['😂', '😂', '😂'])!.bits, ['😂']);
    expect([EmojiCombo.of(['😂']), EmojiCombo.of(['😂', '🙏']), EmojiCombo.of(['😂', '🙏', '❤️'])], [null, null, null]);
  });

  testWidgets('one emoji moves once, and again when tapped', (t) async {
    final s = await show(t, '😂');
    expect(find.byType(Lottie), findsOneWidget);
    expect(s.playing, true);
    await t.pumpAndSettle();
    expect(s.playing, false);
    expect([EmojiMotion.restOf('😂'), EmojiMotion.restOf('🎂')], [0, 0.5]);
    await t.tap(find.byType(EmojiMessage));
    await t.pump(const Duration(milliseconds: 50));
    expect(s.playing, true);
    await t.pumpAndSettle();
  });

  testWidgets('three different ones each move, two that belong together play together', (t) async {
    final s = await show(t, '😂🙏❤️');
    expect(find.byType(Lottie), findsNWidgets(3));
    expect([s.playing, s.playingTogether], [true, false]);
    await t.pumpAndSettle();
    EmojiMessage.forget();
    await t.pumpWidget(const SizedBox());
    final c = await show(t, '❤️🔥');
    expect(c.playingTogether, true);
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), null);
    await t.pumpAndSettle();
    expect(c.playing, false);
  });

  testWidgets('an older pair waits for a tap', (t) async {
    final s = await show(t, '🎂🎉', fresh: false);
    expect(s.playingTogether, false);
    await t.pumpAndSettle();
    await t.tap(find.byType(Lottie).first);
    await t.pump(const Duration(milliseconds: 50));
    expect(s.playingTogether, true);
    await t.pumpAndSettle();
  });

  testWidgets('turned off, or the phone asks for less movement: only the picture', (t) async {
    AppState.instance.movingEmoji = false;
    final s = await show(t, '😂');
    expect([find.byType(Lottie).evaluate().length, find.text('😂').evaluate().length, s.playing], [0, 1, false]);
    AppState.instance.movingEmoji = true;
    await t.pumpWidget(const SizedBox());
    expect((await show(t, '❤️🔥', calm: true)).playing, false);
  });

  testWidgets('one without a drawing of its own still jumps', (t) async {
    final s = await show(t, '🧾');
    expect(find.text('🧾'), findsOneWidget);
    expect(s.playing, true);
    await t.pumpAndSettle();
  });
}
