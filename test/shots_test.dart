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
  one('tags_chat', () => ChatScreen(chat: grp()));
  one('tags_chat_dark', () => ChatScreen(chat: grp()), dark: true);
  one('group_info', () => GroupInfoScreen(chat: grp()), then: (t) async {
    await t.drag(find.byType(ListView).first, const Offset(0, -700)); await t.pump(const Duration(milliseconds: 500));
  });
  one('tag_edit', () => Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => editTag(c, grp(), 'u1'), child: const Text('go')))), then: (t) async {
    await t.tap(find.text('go')); await t.pump(const Duration(milliseconds: 600));
    expect(find.text('CA'), findsWidgets);
  });
  final now = DateTime.now().millisecondsSinceEpoch;
  one('links', () => InviteLinksScreen(chat: grp(), source: ({String? off}) async => [
    {'code': 'k7Qm2xAb9_Zq4Lpt', 'expires_at': now + 80000000, 'max_uses': 10, 'uses': 7, 'off': 0, 'joined': [for (final u in ['u1', 'u2', 'u3', 'u1', 'u2']) {'id': u, 'at': now}]},
    {'code': 'Zz7Qm2xAb9_Zq4Lp', 'expires_at': null, 'max_uses': 1, 'uses': 1, 'off': 0, 'joined': []},
    {'code': 'Ab7Qm2xAb9_Zq4Lp', 'expires_at': null, 'max_uses': null, 'uses': 0, 'off': 0, 'joined': []},
  ]));
  one('link_new', () => NewLinkScreen(chat: grp()), dark: true);
  one('invite', () => Scaffold(body: Align(alignment: Alignment.bottomCenter, child: InviteSheet(load: () async => {'name': 'Goa Gang', 'members': 12, 'about': 'Trip in January', 'joined': false}, join: () async => grp()))));
  one('invite_over', () => Scaffold(body: Align(alignment: Alignment.bottomCenter, child: InviteSheet(load: () async => throw ApiException(410, 'LINK_OVER', 'x'), join: () async => grp()))));
  one('noshare_menu', () => ChatScreen(chat: dm()), then: (t) async {
    await t.longPress(find.text('Only for you').first); await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Forward')); await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Sharing is off in this chat'), findsOneWidget);
    expect(find.text('Forward to…'), findsNothing);
    await t.longPress(find.text('Only for you').first); await t.pump(const Duration(milliseconds: 600));
  });
  one('noshare_info', () => ChatInfoScreen(chat: dm()), then: (t) async {
    await t.drag(find.byType(ListView).first, const Offset(0, -420)); await t.pump(const Duration(milliseconds: 500));
  });
  one('as_empty', () => ChatScreen(chat: Chat(id: 'notes', name: 'Suraj (You)', initials: 'S', colorIndex: 2, peerId: 'me')..messages.add(Message(id: 'n1', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.doc, media: {'type': 'doc', 'name': 'Light bill.pdf', 'size': 9000}))));
}
