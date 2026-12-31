import 'package:baatly/data/share_in.dart';
import 'package:baatly/screens/chat/share_screen.dart';
import 'package:baatly/screens/chat/chat_tools.dart' show ChatPicker;
import 'package:baatly/data/backup.dart';
import 'package:baatly/screens/call/group_call_screen.dart';
import 'package:baatly/screens/home/status_video.dart';
import 'package:baatly/data/call_about.dart';
import 'package:baatly/data/file_finder.dart';
import 'package:baatly/screens/chat/file_suggest.dart';
import 'package:baatly/screens/call/call_about_ui.dart';
import 'package:baatly/data/voice_rooms.dart';
import 'package:baatly/data/group_calls.dart';
import 'package:baatly/screens/call/voice_ui.dart';
import 'package:baatly/data/emoji_motion.dart';
import 'package:baatly/screens/chat/emoji_message.dart';
import 'package:baatly/data/sticker_packs.dart';
import 'package:baatly/screens/chat/sticker_panel.dart';
import 'package:baatly/screens/settings/web_devices.dart';
import 'package:baatly/screens/settings/change_number.dart';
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
  one('ns_settings', () => const NotificationsScreen());
  one('ns_all', () { AppState.instance.notifAll = const NotifStyle(color: 3, who: 'd', vibration: 1, sound: 2); return const NotifStyleScreen(chat: null); });
  one('ns_all_dark', () => const NotifStyleScreen(chat: null), dark: true);
  one('ns_one', () => NotifStyleScreen(chat: AppState.instance.chats[1]));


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

  GroupCallSession room(Chat c, {bool muted = false}) => GroupCallSession(voice: true, chatKey: VoiceRooms.keyOf(c), id: 'grp-1', groupId: VoiceRooms.keyOf(c), groupName: c.name, outgoing: true, video: false, state: GroupCallState.live)
    ..muted = muted
    ..peers.addAll({for (final u in c.isRealGroup ? ['u1', 'u2', 'u3'] : [c.peerId!]) u: GroupPeer(u)..connected = true})
    ..speaking = {c.isRealGroup ? 'u2' : c.peerId!};
  void open(Chat c, {bool isIn = false, bool muted = false}) {
    final list = AppState.instance.chats;
    list.removeWhere((x) => x.id == c.id);
    list.insert(0, c);
    VoiceRooms.instance.set(VoiceRooms.keyOf(c), 'grp-1', c.isRealGroup ? ['u1', 'u2', 'u3'] : [c.peerId!]);
    GroupCallService.instance.roomNow.value = isIn ? room(c, muted: muted) : null;
  }
  void shut(Chat c) {
    VoiceRooms.instance.set(VoiceRooms.keyOf(c), 'grp-1', []);
    GroupCallService.instance.roomNow.value = null;
    AppState.instance.chats.removeWhere((x) => x.id == c.id);
  }
  one('vr_home', () { open(grp()); open(top()); return const HomeShell(); });
  one('vr_home_in', () { open(grp(), isIn: true); return const HomeShell(); }, dark: true);
  one('vr_group', () { final c = grp(); open(c); return ChatScreen(chat: c); });
  one('vr_group_in', () { final c = grp(); open(c, isIn: true); return ChatScreen(chat: c); });
  one('vr_group_dark', () { final c = grp(); open(c, isIn: true, muted: true); return ChatScreen(chat: c); }, dark: true, size: const Size(320, 640));
  one('vr_two', () { final c = top()..topics.clear(); open(c); return ChatScreen(chat: c); });
  one('vr_sheet', () { final c = grp(); shut(c); return ChatScreen(chat: c); }, then: (t) async { await t.tap(find.byTooltip('Voice call')); });
  one('vr_top', () { final c = grp(); open(c, isIn: true); RoomPlace.instance.didPush(MaterialPageRoute(builder: (_) => const SizedBox()), null); RoomPlace.instance.didPush(MaterialPageRoute(builder: (_) => const SizedBox()), null); return const RoomTop(child: NotificationsScreen()); });

  Chat cb() {
    shut(grp());
    final c = top()..topics.clear()..messages.clear();
    c.messages.addAll([
      Message(id: 'q1', text: 'Bhai salary ka kuch hua?', fromMe: false, time: DateTime.now()),
      Message(id: 'call-1', text: 'Voice call', fromMe: true, time: DateTime.now(), kind: MsgKind.call, media: {'v': false, 'missed': true, 'dur': 0, 'ab': {'r': 'Regarding your pending salary payment', 'm': 2, 'p': 1}}),
      Message(id: 'q2', text: "I'll call you back: today, 8:00 PM", fromMe: false, time: DateTime.now(), media: {'cb': {'at': DateTime.now().add(const Duration(hours: 3)).millisecondsSinceEpoch, 'r': 'Regarding your pending salary payment', 'm': 2}}),
      Message(id: 'q3', text: "I'll call you back: tomorrow", fromMe: true, time: DateTime.now(), media: {'cb': {'at': DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch}}),
    ]);
    return c;
  }
  CallSession inc({bool out = false, bool plain = false}) => CallSession(id: 'x', peerId: 'p_s', peerName: 'Suraj Kumar', outgoing: out, video: false, state: out ? CallState.ringing : CallState.incoming)..about = plain ? null : const CallAbout(reason: 'Regarding your pending salary payment', minutes: 2, priority: 1);
  one('ca_sheet', () => ChatScreen(chat: cb()), then: (t) async { await t.tap(find.byTooltip('Voice call')); await t.pump(const Duration(milliseconds: 100)); await t.pump(const Duration(milliseconds: 700)); await t.enterText(find.byType(TextField).last, 'Regarding your pending salary payment'); await t.tap(find.text('2 min')); await t.tap(find.text('Important')); });
  one('ca_in', () => CallScreen(session: inc()));
  one('ca_in_small', () => CallScreen(session: inc()), size: const Size(320, 600));
  one('ca_out', () => CallScreen(session: inc(out: true)));
  one('ca_when', () => ChatScreen(chat: cb()), then: (t) async { unawaited(showModalBottomSheet<DateTime>(context: t.element(find.byType(ChatScreen)), showDragHandle: true, isScrollControlled: true, builder: (_) => const CallBackSheet(name: 'Suraj Kumar'))); await t.pump(const Duration(milliseconds: 100)); await t.pump(const Duration(milliseconds: 700)); await t.tap(find.text('In 1 hour')); });
  one('ca_chat', () => ChatScreen(chat: cb()));
  FoundFile ff(String n, int s) => FoundFile(name: n, size: s, at: DateTime.now().subtract(const Duration(days: 1)), path: '/nowhere');
  Chat docs() {
    final c = cb();
    final d = Directory.systemTemp.createTempSync();
    for (final n in ['BalanceSheet_2026.xlsx', 'BalanceSheet_2026.pdf']) {
      final p = (File('${d.path}/$n')..writeAsStringSync('Item,2025,2026')).path;
      c.messages.insert(0, Message(id: n, text: '', fromMe: true, time: DateTime.now().subtract(const Duration(days: 1)), kind: MsgKind.doc, mediaPath: p, media: {'name': n, 'type': 'doc', 'size': 188000}));
    }
    AppState.instance.chats.insert(0, c);
    VoiceRooms.instance.clear();
    return c;
  }
  one('fs_found', () => ChatScreen(chat: docs()), then: (t) async { await t.enterText(find.byType(TextField).first, 'Kal wali balance sheet bhej raha hoon'); });
  one('fs_attached', () => ChatScreen(chat: docs()), then: (t) async {
    await t.enterText(find.byType(TextField).first, 'Kal wali balance sheet bhej raha hoon');
    for (var i = 0; i < 6; i++) { await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150))); await t.pump(const Duration(milliseconds: 200)); }
    await t.tap(find.text('Attach').first);
  });
  one('fs_settings', () { FileFinder.instance.folders = [(uri: 'a', name: 'Documents'), (uri: 'b', name: 'Work')]; return const SuggestFilesScreen(); });
  one('fs_look', () => Scaffold(body: Builder(builder: (c) => FileSuggestions(files: [ff('BalanceSheet_2026.xlsx', 188000), ff('A very long name of a report for the board meeting.pdf', 96000)], onAttach: (_) {}, onClose: () {}))), dark: true, size: const Size(320, 300));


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

  setUpAll(() async {
    await StickerPacks.instance.load();
    await EmojiMotion.load();
    for (final e in ['😂', '❤️', '🔥', '🎂', '🎉', '✈️', '🌍', '😭', '💔', '🙏', '👍', '🚀', '🌕']) {
      await EmojiMotion.of(e);
    }
  });
  Future<void> bring(WidgetTester t) async {
    await t.runAsync(() => StickerPacks.instance.load());
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }
  Message st(String id, String f, bool me) => Message(id: id, text: '', fromMe: me, time: DateTime.now(), kind: MsgKind.image, status: MsgStatus.read, media: {'type': 'image', 'stk': true, 'bs': f});
  Widget panel() => Scaffold(body: Column(children: [const Spacer(), SizedBox(height: 420, child: StickerPanel(onSend: (_, {pack}) {}, onCreate: () {}))]));
  for (final dark in [false, true]) {
    final d = dark ? '_dark' : '';
    one('stk_panel$d', panel, dark: dark, then: bring);
    one('stk_chat$d', () => ChatScreen(chat: rk([say('1', 'Chai peene chale?', false), st('a', '03_chai_break_1.webp', true), st('b', '06_ca_gang_9.webp', false)])), dark: dark, then: bring);
    one('stk_hold$d', panel, dark: dark, then: (t) async {
      await bring(t);
      await t.longPress(find.byKey(const ValueKey('a:01_baatu_bolta_hai_1.webp')));
      await bring(t);
    });
    one('web_none$d', () => const LinkedDevicesScreen(start: []), dark: dark);
  }
  for (final x in ['Animated', 'Baatu & Lyra']) {
    one('stk_${x[0]}', panel, dark: x == 'Animated', then: (t) async {
      await bring(t);
      await t.tap(find.text(x));
      await bring(t);
    });
  }
  Chat emo(List<String> l) => rk([for (var i = 0; i < l.length; i++) say('e$i', l[i], i.isEven)]);
  for (final dark in [false, true]) {
    one('emo_rest${dark ? '_dark' : ''}', () => ChatScreen(chat: emo(['😂', '👍', '❤️🔥', '🙏😂❤️', 'Haha 😂 theek hai'])), dark: dark, then: (t) async {
      EmojiMessage.forget();
      await bring(t);
      await t.pump(const Duration(seconds: 6));
    });
  }
  for (final (i, ms) in const [(0, 350), (1, 800), (2, 1300), (3, 1900)]) {
    Widget w(String k) => Scaffold(key: ValueKey(k), body: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final e in ['❤️🔥', '🎂🎉', '✈️🌍', '😭💔', '😂😂😂', '🚀🌕']) Padding(padding: const EdgeInsets.all(18), child: EmojiMessage(id: '$k$e', text: e, fresh: true))])));
    one('emo_play$i', () => w('a'), then: (t) async {
      await t.pump(const Duration(seconds: 5));
      EmojiMessage.forget();
      for (final s in t.stateList<EmojiMessageState>(find.byType(EmojiMessage))) {
        s.playNow();
      }
      await t.pump();
      for (var k = 0; k < ms; k += 50) {
        await t.pump(const Duration(milliseconds: 50));
      }
    });
  }
  Chat withStory(String id) => Chat(id: id, name: 'Papa', initials: 'P', colorIndex: 4, about: 'Om namah shivay', peerId: 'u3', phone: '+919800000000')..photo = 'assets/brand/welcome.webp';
  for (final dark in [false, true]) {
    one('prof_ring${dark ? '_dark' : ''}', () => ChatInfoScreen(chat: withStory('u3')), dark: dark);
  }
  one('prof_pick', () => ChatInfoScreen(chat: withStory('u3')), then: (t) async {
    await t.tapAt(const Offset(195, 290));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  });
  one('stk_recent', panel, then: (t) async {
    for (final f in ['a:02_lyra_ka_mood_2.webp', 'a:14_cricket_fever_1.webp', 'a:03_chai_break_8.webp']) {
      await StickerPacks.instance.used(Stk(f, ''));
    }
    await bring(t);
    await t.tap(find.byKey(const ValueKey('tab_Recent')));
    await bring(t);
  });
  one('web_linked', () => LinkedDevicesScreen(start: [{'id': 's', 'kind': 'web', 'device': 'Chrome on Windows', 'last_seen_at': DateTime.now().millisecondsSinceEpoch, 'created_at': DateTime.now().millisecondsSinceEpoch}]), then: (t) async {});
  one('web_sheet', () => LinkedDevicesScreen(start: [{'id': 's', 'kind': 'web', 'device': 'Chrome on Windows', 'last_seen_at': DateTime.now().millisecondsSinceEpoch, 'created_at': DateTime.now().millisecondsSinceEpoch}]), then: (t) async {
    await t.tap(find.text('Chrome on Windows'));
    await t.pump(const Duration(milliseconds: 500));
  });
  one('web_code', () => const WebCodeScreen(), then: (t) async {
    await t.enterText(find.byType(TextField), 'bx4k-7');
    await t.pump();
  });

  final fr = [for (var i = 0; i < 8; i++) File('assets/wallpapers/mausam.jpg').readAsBytesSync()];
  one('vid_strip', () => Scaffold(backgroundColor: Colors.black, body: Center(child: Padding(padding: const EdgeInsets.all(16), child: FilmStrip(frames: fr, all: const Duration(seconds: 300), from: const Duration(seconds: 40), to: const Duration(seconds: 220), now: const Duration(seconds: 90), onChanged: (a, b, {required end}) {})))));
  one('vid_tab', () { AppState.instance.statuses[1].slides.add(StatusSlide.photo('assets/wallpapers/mausam.jpg')..video = {'dur': 5000}); return const StatusTab(); });
  one('vid_sheet', () => const StatusTab(), then: (t) async { await t.tap(find.byTooltip('Photo or video story')); await t.pump(const Duration(milliseconds: 500)); });

  one('bk_ask', () => const ChatBackupScreen(), then: (t) async { unawaited(askBackupClash(t.element(find.byType(ChatBackupScreen)), BackupClash(at: DateTime(2026, 12, 12, 9, 5), size: 214 << 20, here: 36, messages: 4812))); await t.pump(); await t.pump(const Duration(milliseconds: 500)); });
  one('bk_wait', () => Scaffold(body: SafeArea(child: BackupWaits(onChoose: () {}))));
  GroupCallSession gc() { final s = GroupCallSession(id: 'grp-1', groupId: 'g', groupName: 'Nukkad Team', outgoing: true, video: false, state: GroupCallState.live)..speaking = {'neh'}; s.peers['neh'] = GroupPeer('neh')..connected = true; s.peers['aar'] = GroupPeer('aar')..connected = true..muted = true; s.asked['rak'] = DateTime.now(); return s; }
  one('gc_live', () => GroupCallScreen(session: gc()), then: (t) async { await t.tap(find.text('React')); await t.pump(const Duration(milliseconds: 300)); });
  one('sh_pick', () => const ChatPicker(title: 'Send to…'), then: (t) async { await t.tap(find.byType(CheckboxListTile).at(1)); await t.pump(); });
  SharedIn shd(List<SharedFile> f, [String x = '']) => SharedIn(text: x, count: f.length, files: Future.value((files: f, failed: 0)));
  one('sh_photo', () => ShareReviewScreen(shared: shd([const SharedFile('assets/wallpapers/mausam.jpg', 'sunset.jpg', 'image/jpeg'), const SharedFile('assets/wallpapers/mausam.jpg', 'b.jpg', 'image/jpeg')]), chats: AppState.instance.chats.take(2).toList()));
  one('sh_pdf', () => ShareReviewScreen(shared: shd([const SharedFile('assets/wallpapers/mausam.jpg', 'April sheet.pdf', 'application/pdf')]), chats: AppState.instance.chats.take(1).toList()));
  one('sh_text', () => ShareReviewScreen(shared: shd([], 'https://example.com/goa'), chats: AppState.instance.chats.take(1).toList()));
}
