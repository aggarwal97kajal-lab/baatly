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

  one('01welcome', () => const WelcomeScreen());
  one('02home', () => const HomeShell());
  one('03stories', () => const HomeShell(), then: (t) => t.tap(find.bySemanticsLabel('Stories').first, warnIfMissed: false));
  one('04calls', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.call_outlined).last, warnIfMissed: false));
  one('05you', () => const HomeShell(), then: (t) => t.tapAt(const Offset(335, 780)));
  one('06chat', () => ChatScreen(chat: c[0]));
  one('07menu', () => ChatScreen(chat: c[0]), then: (t) => t.longPress(find.textContaining('Window wali').first));
  one('08info', () => ChatInfoScreen(chat: c[2]));
  one('09infophoto', () => ChatInfoScreen(chat: c[0]));
  one('10story', () => StatusViewer(item: AppState.instance.statuses[1]));
  one('11storytext', () => StatusViewer(item: AppState.instance.statuses[0]));
  one('12voice', () => CallScreen(session: CallSession(id: 'x', peerId: 'abcdef', peerName: 'Mummy', outgoing: true, video: false, state: CallState.connected)));
  one('13video', () => CallScreen(session: CallSession(id: 'x', peerId: 'abcd', peerName: 'Shivani', outgoing: true, video: true, state: CallState.connected)));
  one('14incoming', () => CallScreen(session: CallSession(id: 'x', peerId: 'abc', peerName: 'Rakesh Sir', outgoing: false, video: false, state: CallState.incoming)));
  one('15appearance', () => const AppearanceScreen());
  one('16privacy', () => const PrivacyScreen());
  one('17phone', () => const PhoneScreen());
  one('18lighthome', () => const HomeShell(), dark: false);
  one('19lightchat', () => ChatScreen(chat: c[0]), dark: false);
  one('20lightmenu', () => ChatScreen(chat: c[0]), dark: false, then: (t) => t.longPress(find.textContaining('Window wali').first));
  one('21bluechat', () => ChatScreen(chat: c[1]), palette: 2);
  one('22smallhome', () => const HomeShell(), size: const Size(320, 568));
  one('23smallchat', () => ChatScreen(chat: c[0]), size: const Size(320, 568));
  one('24smallvoice', () => CallScreen(session: CallSession(id: 'x', peerId: 'abcdef', peerName: 'Mummy', outgoing: true, video: false, state: CallState.connected)), size: const Size(320, 568));
  one('25lightinfo', () => ChatInfoScreen(chat: c[2]), dark: false);
}
