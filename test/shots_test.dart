import 'package:baatly/screens/chat/ghost_send.dart';
import 'package:baatly/screens/settings/edit_profile.dart';
import 'package:baatly/screens/chat/topics.dart';
import 'package:baatly/screens/home/reshare_screen.dart';
import 'package:baatly/screens/settings/identities_screen.dart';
import 'package:baatly/data/identities.dart';
import 'package:baatly/screens/chat/media_widgets.dart';
import 'dart:convert';
import 'dart:io';
import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/calls.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/screens/call/call_screen.dart';
import 'package:baatly/screens/chat/chat_info_screen.dart';
import 'package:baatly/screens/chat/chat_screen.dart';
import 'package:baatly/screens/home/home_shell.dart';
import 'package:baatly/screens/home/status_tab.dart';
import 'package:baatly/screens/onboarding/phone_screen.dart';
import 'package:baatly/screens/onboarding/welcome_screen.dart';
import 'package:baatly/screens/settings/appearance_screen.dart';
import 'package:baatly/screens/settings/privacy_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:baatly/screens/chat/new_chat_screen.dart';
import 'package:baatly/screens/home/search_screen.dart';
import 'package:baatly/screens/home/status_privacy_screen.dart';
import 'package:baatly/screens/settings/chats_settings.dart';
import 'package:baatly/screens/settings/more_settings.dart';
import 'package:baatly/screens/settings/wallpaper_screen.dart';
import 'package:baatly/screens/onboarding/profile_setup_screen.dart';
import 'dart:ui' as ui;
import 'package:baatly/screens/chat/capsule_animation.dart';
import 'package:baatly/screens/settings/bubbles_screen.dart';
import 'package:baatly/screens/settings/you_tab.dart';
import 'package:baatly/screens/onboarding/splash_screen.dart';
import 'package:baatly/screens/chat/group_screens.dart';
import 'package:baatly/widgets/privacy_shield.dart';
import 'package:baatly/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'tour_done': true});
    for (final f in jsonDecode(await rootBundle.loadString('FontManifest.json')) as List) {
      final l = FontLoader(f['family'] as String);
      for (final a in f['fonts'] as List) {
        l.addFont(rootBundle.load(a['asset'] as String));
      }
      await l.load();
    }
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final c in ['FlutterWebRTC.Method', 'app.baatly/screen', 'flutter_keyboard_visibility', 'com.llfbandit.record/messages', 'com.ryanheise.just_audio.methods']) {
      m.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    final s = AppState.instance;
    s.name = 'Suraj Kumar';
    s.about = 'Building BAATLY';
    s.username = 'suraj';
    s.phone = '+91 98••• ••210';
    s.myPhoto = 'assets/brand/welcome.webp';
    s.statuses[1].slides.insert(0, StatusSlide.photo('assets/wallpapers/mausam.jpg', caption: 'Banaras, abhi abhi'));
    s.statuses[3].slides.insert(0, StatusSlide.photo('assets/brand/silk_warm.webp'));
    s.statuses.add(StatusItem('Sona Chacha', 'SC', 3, '12:04 AM', [StatusSlide.text('Good night', 0xFF2F6F8F)], ownerId: 'u2', seen: true));
    s.statuses.add(StatusItem('Papa', 'P', 4, 'Yesterday', [for (var i = 0; i < 4; i++) StatusSlide.photo('assets/brand/welcome.webp')..seen = i < 2], ownerId: 'u3'));
    s.chats[0].photo = 'assets/brand/silk_warm.webp';
    s.chats[0].presence = 'online';
    s.chats[0].messages.insert(3, Message(id: 'ph', text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.image, mediaPath: 'assets/wallpapers/mausam.jpg', media: {'name': 'a.jpg', 'type': 'image'}));
    s.chats[0].messages.last.reaction = '❤️';
  });

  Future<void> shot(WidgetTester t, String name, Widget w, {bool dark = false, int palette = 0, Size size = const Size(390, 844), Future<void> Function()? then}) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = size * 2;
    t.view.padding = const FakeViewPadding(top: 80, bottom: 40);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: dark ? AppTheme.dark(paletteAt(palette)) : AppTheme.light(paletteAt(palette)), home: w));
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await t.pump(const Duration(milliseconds: 400));
      }
    }
    await settle();
    await settle();
    if (then != null) {
      await then();
      await settle();
    }
    final e = t.takeException();
    if (e != null) stdout.writeln('EXC $name: $e');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/$name.png'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 30));
    t.takeException();
  }

  final c = AppState.instance.chats;
  void one(String n, Widget Function() w, {bool dark = false, int palette = 0, Size size = const Size(390, 844), Future<void> Function(WidgetTester t)? then}) =>
      testWidgets(n, (t) => shot(t, n, w(), dark: dark, palette: palette, size: size, then: then == null ? null : () => then(t)));

  Chat who(String n, {bool req = false}) => Chat(id: n, name: n, initials: Messenger.initialsOf(n), colorIndex: 3, about: 'Logos and brands', peerId: 'p_$n', phone: '')
    ..username = 'riya.designs'
    ..request = req
    ..messages.add(Message(id: 'r1', text: 'Hi! I need a logo for my shop', fromMe: !req, time: DateTime.now()));
  Chat top({bool group = false}) {
    final c = Chat(id: 'tp$group', name: group ? 'Ghar Wale' : 'Shivani', initials: 'S', colorIndex: 3, peerId: group ? null : 'p_s', groupId: group ? 'g1' : null, isGroup: group, phone: '+919800000000')
      ..presence = 'online'
      ..topics.addAll([Topic('g', 'Goa trip', 0)..unread = 2, Topic('h', 'House rent', 1)..unread = 1, Topic('o', 'Office', 2)]);
    var n = 0;
    void add(String x, bool me, [String? tp]) => c.messages.add(Message(id: 't${n++}', text: x, fromMe: me, time: DateTime.now().subtract(const Duration(minutes: 5)))..topic = tp..from = me ? null : 'u1');
    add('Train or flight?', false, 'g');
    add('Train, booking opens on Friday', true, 'g');
    add('Rent is due on the 5th', false, 'h');
    add('Did you eat?', false);
    add('Yes, just now', true);
    add('Can you send the April sheet?', false, 'o');
    c.messages.add(Message(id: 'im', text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.image, mediaPath: 'assets/wallpapers/mausam.jpg', media: {'name': 'a.jpg', 'type': 'image'})..topic = 'g');
    add('Booked the hotel. Two rooms!', false, 'g');
    return c;
  }
  Message pic(String id, {bool me = false, Map<String, dynamic> md = const {}, String text = ''}) => Message(id: id, text: text, fromMe: me, time: DateTime.now(), kind: MsgKind.image, mediaPath: 'assets/wallpapers/mausam.jpg', media: {'name': 'a.jpg', 'type': 'image', 'w': 4, 'h': 3, ...md});
  Message voice(String id, {bool me = false, bool opened = false}) => Message(id: id, text: '', fromMe: me, time: DateTime.now(), kind: MsgKind.voice, voiceSeconds: 14, media: {'type': 'voice', 'once': true})..opened = opened;
  Chat one1() {
    final x = top();
    x.topics.clear();
    x.messages.clear();
    x.messages.addAll([
      pic('s1', md: {'sp': true}, text: 'Guess what I got'),
      pic('s2', me: true, md: {'sp': true}),
      voice('v1'), voice('v2', opened: true), voice('v3', me: true),
      Message(id: 'q1', text: 'I will, keep it between us', fromMe: true, time: DateTime.now(), media: {'gq': {'g': 'Goa Gang', 'n': 'Rakesh', 't': 'Who pays the hotel advance?'}}),
    ]);
    return x;
  }
  Chat notes({bool empty = false}) {
    final c = Chat(id: 'notes', name: 'Suraj (You)', initials: 'S', colorIndex: 2, peerId: 'me');
    if (empty) return c;
    var n = 0;
    void add(String x, [Map<String, dynamic>? md, MsgKind k = MsgKind.text]) => c.messages.add(Message(id: 'n${n++}', text: x, fromMe: true, time: DateTime.now(), kind: k, media: md));
    final tm = DateTime.now(), at = DateTime(tm.year, tm.month, tm.day + 1, 10).millisecondsSinceEpoch;
    add('Remind me to pay the rent tomorrow at 10', {'as': {'t': 'Pay the rent', 'at': at}});
    Messenger.instance.reminders['n0'] = at;
    add('Remind me to buy milk', {'as': {'t': 'Buy milk'}});
    add('', {'type': 'doc', 'name': 'Light bill December.pdf', 'size': 240000}, MsgKind.doc);
    add('', {'type': 'doc', 'name': 'DOC-2026-WA0004.pdf', 'size': 90000}, MsgKind.doc);
    add('Todo: call the plumber', {'tk': 1, 'tt': 'Call the plumber'});
    add('Pay the light bill', {'tk': 1});
    add('Book the hall', {'tk': 1, 'dn': 1});
    add('', {'type': 'doc', 'name': 'Aadhaar card.pdf', 'size': 90000}, MsgKind.doc);
    add('Remind me yesterday thing', {'as': {'t': 'Call Neha', 'at': at - 3 * 86400000}});
    c.messages.last.starred = true;
    return c;
  }
  one('as_empty', () => ChatScreen(chat: notes(empty: true)));
  one('as_all', () => ChatScreen(chat: notes()));
  for (final (n, tab, dark) in [('as_rem', 'Reminders', false), ('as_doc', 'Documents', true), ('as_imp', 'Important', false), ('as_task', 'Tasks', false)]) {
    one(n, () => ChatScreen(chat: notes()), dark: dark, then: (t) async {
      if (tab == 'Tasks') { await t.drag(find.text('Reminders'), const Offset(-300, 0)); await t.pump(const Duration(milliseconds: 400)); }
      final f = find.text(tab);
      await t.ensureVisible(f); await t.pump(const Duration(milliseconds: 400));
      await t.tap(f); await t.pump(const Duration(milliseconds: 400));
    });
  }
  one('as_live', () => ChatScreen(chat: notes(empty: true)), then: (t) async {
    await t.enterText(find.byType(TextField).last, 'Remind me to call Neha tomorrow at 6 pm'); await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byIcon(Icons.arrow_upward_rounded)); await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Call Neha'), findsOneWidget);
    expect(find.textContaining('6:00 PM'), findsOneWidget);
    await t.tap(find.text('Call Neha')); await t.pump(const Duration(milliseconds: 600));
  });
}
