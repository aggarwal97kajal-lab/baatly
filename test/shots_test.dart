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

  final sc = ScrollController();
  Future<void> up(WidgetTester t, double by) async {
    final g = await t.startGesture(const Offset(195, 600));
    await g.moveBy(const Offset(0, -20));
    await g.moveBy(Offset(0, -by));
    await g.up();
  }
  one('30wel', () => const WelcomeScreen());
  one('31welsmall', () => const WelcomeScreen(), size: const Size(320, 568));
  one('32welmid', () => const WelcomeScreen(), size: const Size(360, 640));
  one('33weltall', () => const WelcomeScreen(), size: const Size(412, 960));
  one('01stories', () => const HomeShell(), then: (t) => t.tap(find.byIcon(Icons.amp_stories_outlined)));
  one('02storiesend', () { AppState.instance.hiddenStatus = {'u2', 'u3'}; return const StatusTab(); }, then: (t) => t.drag(find.text('Add\nstory'), const Offset(-900, 0)));
  one('03hidden', () => const HiddenUpdatesScreen());
  one('04you', () => const YouTab());
  one('05you80', () => const YouTab(), then: (t) => up(t, 80));
  one('06you140', () => const YouTab(), then: (t) => up(t, 140));
  one('07you330', () => const YouTab(asPage: true), then: (t) => up(t, 330));
  one('08youdark', () => const YouTab(), dark: true, then: (t) => up(t, 130));
  one('10info', () => ChatInfoScreen(chat: c[0]));
  one('11info130', () => ChatInfoScreen(chat: c[0]), then: (t) => up(t, 130));
  one('12info210', () => ChatInfoScreen(chat: c[0]), then: (t) => up(t, 210));
  one('13info380', () => ChatInfoScreen(chat: c[0]), then: (t) => up(t, 380));
  one('14cover', () => Scaffold(body: ListView(controller: sc, padding: EdgeInsets.zero, children: [CoverHero(chat: c[0], cover: 'assets/wallpapers/mausam.jpg', scroll: sc), const SizedBox(height: 1200)])), then: (t) => up(t, 110));
  one('15group', () => GroupInfoScreen(chat: c[1]), then: (t) => up(t, 60));
  one('16wall', () { c[0].themeWallpaper = Wallpaper.custom.index; c[0].themePhoto = 'assets/brand/welcome.webp'; return WallpaperScreen(chat: c[0]); });
  one('17privacy', () => const PrivacyScreen(), then: (t) => up(t, 330));
  one('18shield', () => PrivacyShield(child: ChatScreen(chat: c[2])), then: (t) async => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive));
  one('19back', () => PrivacyShield(child: ChatScreen(chat: c[2])), then: (t) async { t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); await t.pump(); t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed); });
  one('20small', () => const HomeShell(), size: const Size(320, 568), then: (t) => t.tap(find.byIcon(Icons.amp_stories_outlined)));
}
