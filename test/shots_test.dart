import 'package:baatly/screens/settings/downloads_screen.dart';
import 'package:baatly/screens/home/channels_ui.dart';
import 'package:baatly/screens/chat/welcome_ui.dart';
import 'package:baatly/screens/chat/undo_pill.dart';
import 'package:baatly/screens/chat/living_scene.dart';
import 'package:baatly/data/channels.dart';
import 'package:baatly/data/downloads.dart';
import 'package:baatly/data/living.dart';
import 'dart:async';
import 'package:baatly/data/day_profile.dart';
import 'package:baatly/screens/settings/dynamic_profile.dart';
import 'package:baatly/screens/chat/notif_style.dart';
import 'package:baatly/data/api.dart';
import 'package:baatly/screens/chat/member_tags.dart';
import 'package:baatly/screens/chat/group_links.dart';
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
  Chat grp() {
    final g = Chat(id: 'gg', name: 'Nukkad Team', initials: 'N', colorIndex: 4, groupId: 'g9', isGroup: true)..admins.add(Messenger.instance.myId ?? 'me');
    g.members.addAll([Messenger.instance.myId ?? 'me', 'u1', 'u2', 'u3']);
    g.tags = {'u1': ('CA', 1), 'u2': ('Designer', 2), 'u3': ('Chartered accountant', 3)};
    for (final (i, x) in const [('u1', 'GST return is filed'), ('u2', 'Sent the new logo, have a look'), ('u3', 'ok')].indexed) {
      g.messages.add(Message(id: 'a$i', text: x.$2, fromMe: false, time: DateTime.now())..from = x.$1);
    }
    return g;
  }
  Chat dm() {
    final x = top();
    x.topics.clear();
    x.messages.clear();
    x.noShareTheirs = true;
    x.messages.addAll([
      Message(id: 'sys_1', text: 'Shivani turned off sharing in this chat', fromMe: false, time: DateTime.now(), kind: MsgKind.system),
      Message(id: 'n1', text: 'Only for you', fromMe: false, time: DateTime.now()),
    ]);
    return x;
  }

  Chat rk(List<Message> l) => Chat(id: 'rk', name: 'Rakesh Verma', initials: 'RV', colorIndex: 2, peerId: 'p_rk')..presence = 'online'..messages.addAll(l);
  Message say(String id, String t, bool me, {int ago = 5, Map<String, dynamic>? md, MsgStatus st = MsgStatus.read}) => Message(id: id, text: t, fromMe: me, time: DateTime.now().subtract(Duration(minutes: ago)), media: md, status: st);
  one('undo', () {
    AppState.instance.undoSeconds = 10;
    return ChatScreen(chat: rk([say('1', 'Send me the price list', false), say('2', 'The price is Rs 45,000 per month', true, ago: 0, md: {'un': DateTime.now().millisecondsSinceEpoch + 10000, 'uq': 1}, st: MsgStatus.sending)]));
  });
  one('undo_dark', () => ChatScreen(chat: rk([say('1', 'Send me the price list', false), say('2', 'The price is Rs 45,000 per month', true, ago: 0, md: {'un': DateTime.now().millisecondsSinceEpoch + 10000, 'uq': 1}, st: MsgStatus.sending)])), dark: true);
  one('undo_time', () => UndoTimeScreen(now: 10, onPick: (_) {}));
  one('chats_settings', () => const ChatsSettingsScreen());
  Chat br({bool open = false}) {
    final x = rk([say('o', 'Shall we go to Goa in January?', false, ago: 30), say('p', 'Did the payment reach you?', false, ago: 20), say('q', 'Yes, got it. Thanks!', true, ago: 19)]);
    x.topics.add(Topic('b', 'Goa in January', 0, from: {'m': 'o', 'u': 'p_rk', 't': 'Shall we go to Goa in January?', 'a': DateTime.now().millisecondsSinceEpoch - 1800000})..unread = 1);
    x.topics.add(Topic('w', 'Office', 2));
    x.messages.addAll([say('r', 'Train or flight?', false, ago: 10)..topic = 'b', say('s', 'Flight. Trains are full', true, ago: 9)..topic = 'b']);
    if (open) x.openTopic = 'b';
    return x;
  }
  one('branch_all', () => ChatScreen(chat: br()));
  one('branch_open', () => ChatScreen(chat: br(open: true)));
  one('branch_open_dark', () => ChatScreen(chat: br(open: true)), dark: true);
  one('branch_menu', () => ChatScreen(chat: rk([say('o', 'Shall we go to Goa in January?', false)])), then: (t) async {
    await t.longPress(find.text('Shall we go to Goa in January?').first); await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Start a branch')); await t.pump(const Duration(milliseconds: 900));
  });
  Downloads dl() {
    final d = Downloads.test((m) => Completer<String?>().future);
    Message f(String n, int mb, double p, MsgKind k) => Message(id: n, text: '', fromMe: false, time: DateTime.now(), kind: k, media: {'id': n, 'name': n, 'size': mb << 20, 'cv': 2})..progress = p;
    final l = [f('Wedding video.mp4', 512, .42, MsgKind.video), f('Site plan.pdf', 18, .7, MsgKind.doc), f('Songs.zip', 90, 0, MsgKind.doc), f('Reel_24.mp4', 64, 0, MsgKind.video)];
    for (final m in l) { d.add(m); }
    d.of(l[0])!.speed = 3.4 * (1 << 20);
    d.pause(l[1]); l[1].have = .7;
    d.setWifiOnly(l[3], true);
    d.done.add(f('Invoice March.pdf', 6, 1, MsgKind.doc));
    return d;
  }
  one('downloads', () => DownloadsScreen(of: dl()));
  one('downloads_dark', () => DownloadsScreen(of: dl()..putFirst(Message(id: 'Songs.zip', text: '', fromMe: false, time: DateTime.now()))), dark: true);
  one('downloads_more', () => DownloadsScreen(of: dl()), then: (t) async { await t.tap(find.byIcon(Icons.more_vert_rounded).at(1)); await t.pump(const Duration(milliseconds: 600)); });
  one('downloads_none', () => DownloadsScreen(of: Downloads.test((m) async => null)));
  Channel ch(String n, int f, String tp, {bool on = false}) => Channel.fromJson({'id': n, 'name': n, 'followers': f, 'topic': tp, 'following': on});
  final chs = [ch('Pahad Diaries', 48200, 'travel'), ch('Chai Stops of India', 12600, 'food', on: true), ch('Weekend Treks', 9100, 'travel'), ch('Camera Wala', 1, 'photography')];
  one('similar', () => SimilarChannelsScreen(start: (chs, ['Sasta Safar', 'Street Food Trail'])));
  one('similar_strip', () => Scaffold(appBar: AppBar(), body: Column(children: [SimilarStrip(of: 'x', list: chs, onClose: () {})])));
  one('new_channel', () => const NewChannelScreen());
  one('welcome_editor', () => WelcomeEditor(chat: grp()..description = 'Be kind', start: (on: true, text: 'Welcome to Nukkad Team!\nWe meet every Sunday at 7 AM at the park gate. Tell us your name and where you live.', about: true)));
  one('welcome_card', () => ChatScreen(chat: grp()..description = 'Be kind'..messages.add(Message(id: 'wel_g9', text: 'Welcome to Nukkad Team', fromMe: false, time: DateTime.now(), kind: MsgKind.system, media: {'wl': 1, 'a': 1, 't': 'We meet every Sunday at 7 AM at the park gate. Tell us your name and where you live.'}))));
  for (final (l, words, at) in const [(Living.miss, 'I miss you', [1000, 3300]), (Living.night, 'Good night', [2500]), (Living.congrats, 'Congratulations!', [2300]), (Living.sorry, 'Sorry yaar', [3700]), (Living.love, 'I love you', [2500]), (Living.birthday, 'Happy Birthday', [1200, 2500, 3600]), (Living.chai, 'Chai piyoge?', [1500, 4000])]) {
    for (final ms in at) {
      testWidgets('live_${l.name}_$ms', (t) async {
        t.view.devicePixelRatio = 2; t.view.physicalSize = const Size(390, 844) * 2; t.view.padding = const FakeViewPadding(top: 80, bottom: 40); addTearDown(t.view.reset);
        final dark = l == Living.love;
        await t.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: dark ? AppTheme.dark(paletteAt(0)) : AppTheme.light(paletteAt(0)), home: ChatScreen(chat: rk([say('1', 'Hey', true, ago: 9, md: {'lv': 1}), say('2', words, false, ago: 1)]))));
        await t.pump(); await t.pump(const Duration(milliseconds: 400));
        expect(find.byType(LivingScene), findsOneWidget);
        for (var i = 0; i < 14; i++) { await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150))); await t.pump(Duration.zero); }
        await t.pump(Duration(milliseconds: ms));
        final e = t.takeException(); if (e != null) stdout.writeln('EXC live_${l.name}: $e');
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('shots/live_${l.name}_$ms.png'));
        await t.pump(const Duration(seconds: 6)); await t.pump();
        expect(find.byType(LivingScene), findsNothing);
        await t.pumpWidget(const SizedBox()); await t.pump(const Duration(seconds: 30)); t.takeException();
      });
    }
  }
}
