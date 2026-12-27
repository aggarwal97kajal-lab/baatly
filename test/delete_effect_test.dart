import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/once_voice.dart';
import 'package:baatly/screens/home/status_tab.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/widgets/dust.dart';
import 'package:baatly/widgets/mini_bubble.dart';
import 'package:baatly/widgets/spoiler.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final c in ['com.ryanheise.just_audio.methods', 'com.ryanheise.audio_session']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
  });
  Widget app(Widget w, {bool still = false}) => MaterialApp(
        theme: AppTheme.light(),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: still), child: child!),
        home: Scaffold(body: w),
      );
  Message m(String id, {bool me = true, MsgKind kind = MsgKind.text, Map<String, dynamic>? md}) => Message(id: id, text: id, fromMe: me, time: DateTime.now(), kind: kind, media: md, voiceSeconds: 4);
  Widget list(Chat c) => ListenableBuilder(
        listenable: AppState.instance,
        builder: (_, __) => Column(children: [
          for (final x in c.messages)
            x.leaving ? DustSettle(key: ValueKey('g${x.id}'), id: x.id) : Dustable(key: ValueKey(x.id), id: x.id, child: Container(height: 60, width: 200, color: Colors.red, child: Text(x.id))),
        ]),
      );

  testWidgets('A deleted message falls to dust, then the gap closes and it is gone', (t) async {
    final c = Chat(id: 'c', name: 'C', initials: 'C', colorIndex: 0, messages: [m('one'), m('two'), m('three')]);
    await t.pumpWidget(app(list(c)));
    final y = t.getTopLeft(find.text('three')).dy;
    AppState.instance.deleteMessage(c, c.messages[1]);
    // Never written to the phone again, and no longer the last message, from this moment.
    expect([for (final x in c.toJson()['msgs'] as List) (x as Map)['id']], ['one', 'three']);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('two'), findsNothing);
    expect(t.getTopLeft(find.text('three')).dy, y); // the dust is still flying
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 200));
    expect(t.getTopLeft(find.text('three')).dy, inExclusiveRange(y - 60, y));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(c.messages.map((x) => x.id), ['one', 'three']);
    expect(t.getTopLeft(find.text('three')).dy, y - 60);
    await t.pump(const Duration(seconds: 3));
    expect(t.takeException(), isNull);
  });

  testWidgets('Without animations, or off the screen, it is simply gone', (t) async {
    final c = Chat(id: 'c', name: 'C', initials: 'C', colorIndex: 0, messages: [m('one'), m('two')]);
    await t.pumpWidget(app(list(c), still: true));
    AppState.instance.deleteMessage(c, c.messages[0]);
    expect(c.messages.map((x) => x.id), ['two']);
    expect(Dust.burst('nowhere'), false);
  });

  testWidgets('A spoiler stays covered until it is tapped', (t) async {
    final x = m('s', me: false, kind: MsgKind.video, md: {'type': 'video', 'sp': true});
    expect(messagePreview(x).$2, 'Spoiler');
    var opened = 0;
    await t.pumpWidget(app(Center(child: SpoilerCover(m: x, child: GestureDetector(onTap: () => opened++, child: const SizedBox(width: 200, height: 200, child: ColoredBox(color: Colors.green)))))));
    await t.tap(find.text('Tap to view'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect((opened, x.hidden), (0, false));
    expect(find.text('Tap to view'), findsNothing);
    await t.tap(find.byType(SpoilerCover));
    expect(opened, 1);
    // My own is never covered for me, only marked.
    expect(m('t', kind: MsgKind.image, md: {'sp': true}).hidden, false);
  });

  testWidgets('A one-time voice message says so, and what it is after', (t) async {
    final c = Chat(id: 'c', name: 'C', initials: 'C', colorIndex: 0);
    final x = m('v', me: false, kind: MsgKind.voice, md: {'type': 'voice', 'once': true});
    Widget w() => app(Center(child: OnceVoiceContent(key: UniqueKey(), chat: c, m: x, fg: Colors.black, accent: Colors.red)));
    await t.pumpWidget(w());
    expect(find.text('0:04 · plays once'), findsOneWidget);
    // Begun, and BAATLY was closed half way: it counts as played.
    x.media!['started'] = true;
    await t.pumpWidget(w());
    await t.pump(const Duration(seconds: 3));
    expect(x.opened, true);
    await t.pumpWidget(w());
    expect(find.text('Voice message, played'), findsOneWidget);
  });

  testWidgets('A private reply shows the group message it answers', (t) async {
    await t.pumpWidget(app(const GroupQuote(q: {'n': 'Rakesh', 'g': 'Goa Gang', 't': 'Who pays the hotel?'}, fg: Colors.black, accent: Colors.red)));
    expect(find.text('Rakesh in Goa Gang', findRichText: true), findsOneWidget);
    expect(find.text('Who pays the hotel?'), findsOneWidget);
  });

  testWidgets('A story grows between two fingers and goes back; not while a song plays', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('flutter_keyboard_visibility'), (_) async => null);
    Future<double> pinch(StatusSlide s) async {
      await t.pumpWidget(MaterialApp(key: UniqueKey(), theme: AppTheme.light(), home: StatusViewer(item: StatusItem('Riya', 'R', 1, 'now', [s]))));
      await t.pump(const Duration(milliseconds: 400));
      final a = await t.startGesture(const Offset(350, 300)), b = await t.startGesture(const Offset(450, 300), pointer: 7);
      for (var i = 0; i < 8; i++) {
        await a.moveBy(const Offset(-15, 0));
        await b.moveBy(const Offset(15, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      double now() => t.widget<Transform>(find.ancestor(of: find.text(s.text!), matching: find.byType(Transform)).last).transform.storage[0];
      final z = [for (final e in find.ancestor(of: find.text(s.text!), matching: find.byType(Transform)).evaluate()) (e.widget as Transform).transform.storage[0]].reduce((x, y) => x > y ? x : y);
      final closed = find.byTooltip('Close').evaluate().isEmpty;
      expect(closed, z > 1.2);
      await a.up();
      await b.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(now().abs(), closeTo(1, 0.01));
      expect(find.byTooltip('Close'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      return z;
    }

    expect(await pinch(StatusSlide.text('Hello', 0xFF2F6F8F)), greaterThan(1.5));
    expect(await pinch(StatusSlide.text('Song', 0xFF2F6F8F)..audio = {'name': 'X', 'start': 0, 'dur': 15000}), 1);
    await t.pump(const Duration(seconds: 1));
  });
}
