import 'dart:convert';
import 'dart:io';
import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/calls.dart';
import 'package:baatly/data/models.dart';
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
    s.myPhoto = 'assets/brand/silk_cool.webp';
    s.statuses[1].slides.insert(0, StatusSlide.photo('assets/wallpapers/mausam.jpg', caption: 'Banaras, abhi abhi'));
    s.statuses[3].slides.insert(0, StatusSlide.photo('assets/brand/silk_warm.webp'));
    s.chats[0].photo = 'assets/brand/silk_warm.webp';
    s.chats[0].presence = 'online';
    s.chats[0].messages.insert(3, Message(id: 'ph', text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.image, mediaPath: 'assets/wallpapers/mausam.jpg', media: {'name': 'a.jpg', 'type': 'image'}));
    s.chats[0].messages.last.reaction = '❤️';
  });

  Future<void> shot(WidgetTester t, String name, Widget w, {bool dark = true, int palette = 0, Size size = const Size(390, 844), Future<void> Function()? then}) async {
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
  void one(String n, Widget Function() w, {bool dark = true, int palette = 0, Size size = const Size(390, 844), Future<void> Function(WidgetTester t)? then}) =>
      testWidgets(n, (t) => shot(t, n, w(), dark: dark, palette: palette, size: size, then: then == null ? null : () => then(t)));

  one('01info', () => ChatInfoScreen(chat: c[0]));
  one('02storyphoto', () => StatusViewer(item: AppState.instance.statuses[1]));
  one('03you', () => const HomeShell(), then: (t) => t.tapAt(const Offset(335, 780)));
  one('04smallchat', () => ChatScreen(chat: c[0]), size: const Size(320, 568));
  one('05newchat', () => const NewChatScreen());
  one('06search', () => const SearchScreen());
  one('07chatset', () => const ChatsSettingsScreen());
  one('08storypriv', () => const StatusPrivacyScreen());
  one('09wall', () => const WallpaperScreen());
  one('10notif', () => const NotificationsScreen());
  one('11poll', () {
    c[1].messages.addAll([
      Message(id: 'po', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.poll, media: {'type': 'poll', 'q': 'Kahan chalein?', 'opts': ['Goa', 'Manali', 'Jaipur'], 'multi': false}),
      Message(id: 'ev', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.event, media: {'type': 'event', 'title': 'Sunday lunch', 'at': DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch, 'loc': 'Ghar'}),
      Message(id: 'ck', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.contact, media: {'type': 'contact', 'name': 'Rakesh Sir', 'phone': '+919800000000'}),
      Message(id: 'cl', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.call, media: {'v': true, 'dur': 200}),
      Message(id: 'dc', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.doc, media: {'type': 'doc', 'name': 'Invoice.pdf', 'size': 120000}),
      Message(id: 'lk', text: 'Dekho https://flutter.dev', fromMe: true, time: DateTime.now()),
    ]);
    return ChatScreen(chat: c[1]);
  });
  one('12typing', () => ChatScreen(chat: c[0]), then: (t) async {
    await t.enterText(find.byType(TextField).first, 'Haan bilkul');
  });
  one('13attach', () => ChatScreen(chat: c[0]), then: (t) => t.tap(find.byIcon(Icons.add_rounded).first));
  one('14profile', () => const ProfileSetupScreen());
  one('15community', () => const HomeShell(), then: (t) => t.tapAt(const Offset(262, 780)));
  one('16peek', () => const HomeShell(), then: (t) => t.tapAt(const Offset(50, 650)));
}
