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
import 'dart:ui' as ui;
import 'package:baatly/screens/chat/capsule_animation.dart';
import 'package:baatly/screens/settings/bubbles_screen.dart';
import 'package:baatly/screens/settings/you_tab.dart';
import 'package:baatly/screens/onboarding/splash_screen.dart';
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
    s.myPhoto = 'assets/brand/silk_tall.webp';
    s.statuses[1].slides.insert(0, StatusSlide.photo('assets/wallpapers/mausam.jpg', caption: 'Banaras, abhi abhi'));
    s.statuses[3].slides.insert(0, StatusSlide.photo('assets/brand/silk_warm.webp'));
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

  one('01chats', () => const HomeShell());
  one('02stories', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.amp_stories_outlined)));
  one('03calls', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.call_outlined).last));
  one('04community', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.groups_outlined).last));
  one('05you', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.person_outline_rounded).last));
  one('06chat', () => ChatScreen(chat: c[0]));
  one('07chatsdark', () => const HomeShell(), dark: true);
  one('08youdark', () => const YouTab(), dark: true);
  one('09chatdark', () => ChatScreen(chat: c[0]), dark: true);
  one('10info', () => ChatInfoScreen(chat: c[0]));
  one('11cover', () => Scaffold(body: ListView(padding: EdgeInsets.zero, children: [CoverHero(chat: c[0], cover: 'assets/wallpapers/mausam.jpg')])));
  one('12bubbles', () => const BubblesScreen());
  one('13welcome', () => const WelcomeScreen());
  one('14splash', () => const SplashScreen());
  one('15small', () => const HomeShell(), size: const Size(320, 568));
  one('16yousmall', () => const YouTab(asPage: true), size: const Size(320, 568));
  one('17appearance', () => const AppearanceScreen());
  one('18wall', () => const WallpaperScreen());
  one('19call', () => CallScreen(session: CallSession(id: 'x', peerId: 'abcd', peerName: 'Shivani', outgoing: true, video: false, state: CallState.connected)));
  one('20hold', () => ChatScreen(chat: c[0]), then: (t) => t.longPress(find.textContaining('a').last));
  one('21noir', () => const HomeShell(), dark: true, palette: palettes.length - 1);
  one('22archived', () => const PrivacyScreen());
  const ps = [CapsulePiece('image', path: 'assets/wallpapers/mausam.jpg'), CapsulePiece('image', path: 'assets/brand/silk_warm.webp'), CapsulePiece('voice'), CapsulePiece('note', text: 'Agle saal phir yahin milenge')];
  for (final (n, lock, k, count) in [('30a', true, 1.0, 4), ('30b', true, 2.95, 4), ('30c', true, 4.2, 4), ('30d', true, 5.05, 4), ('30e', false, 1.0, 4), ('30f', false, 1.75, 4), ('30g', false, 3.9, 4), ('30h', false, 3.9, 1), ('30i', false, 3.9, 3)]) {
    testWidgets(n, (t) async {
      final im = <int, ui.Image>{};
      await t.runAsync(() async {
        for (var i = 0; i < 2; i++) {
          im[i] = (await (await ui.instantiateImageCodec(File(ps[i].path!).readAsBytesSync(), targetWidth: 420)).getNextFrame()).image;
        }
      });
      await shot(t, n, CustomPaint(size: Size.infinite, painter: CapsulePainter(clock: AlwaysStoppedAnimation(k / 5.3), length: 5.3, lock: lock, title: 'Goa trip 2026', date: '1 January 2027', pieces: ps.take(count).toList(), images: im)));
    });
  }
}
