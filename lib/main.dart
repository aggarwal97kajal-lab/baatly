import 'dart:async';

import 'screens/chat/screen_share_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/accounts.dart';
import 'data/api.dart';
import 'data/app_state.dart';
import 'data/notifier.dart';
import 'data/secure_screen.dart';
import 'widgets/app_lock.dart';
import 'nav.dart';
import 'screens/call/call_screen.dart';
import 'screens/call/voice_ui.dart';
import 'config.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'screens/home/home_shell.dart';
import 'screens/onboarding/splash_screen.dart';
import 'widgets/privacy_shield.dart';
import 'theme/app_theme.dart';
import 'theme/palettes.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent));
  await AppState.instance.load();
  await Api.instance.load();
  await Accounts.instance.recover();
  Api.instance.onSignedOut = () => unawaited(Accounts.instance.signedOut());
  SecureScreen.refresh();
  if (kPushEnabled) {
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
    try {
      await Notifier.instance.init();
      await Notifier.instance.resumed();
    } catch (_) {}
  }
  runApp(BaatlyApp(skipOnboarding: AppState.instance.onboarded && (!kHasBackend || Api.instance.loggedIn)));
}

class BaatlyApp extends StatelessWidget {
  /// Decided once at launch, so finishing onboarding doesn't swap the root route.
  final bool skipOnboarding;
  const BaatlyApp({super.key, this.skipOnboarding = false});

  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [RoomPlace.instance],
        title: 'BAATLY',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(paletteAt(state.palette)),
        darkTheme: AppTheme.dark(paletteAt(state.palette)),
        themeMode: state.themeMode,
        builder: (context, child) {
          // Respect the user's "reduce motion" preference everywhere.
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(disableAnimations: mq.disableAnimations || state.reduceMotion),
            child: PrivacyShield(child: CallBarHost(child: AppLockGate(child: RoomTop(child: ScreenShareHost(child: child!))))),
          );
        },
        // Animated splash + onboarding only on first launch; afterwards straight to chats.
        home: skipOnboarding ? const HomeShell() : const SplashScreen(),
      ),
    );
  }
}
