import 'package:flutter/material.dart';

import '../../data/accounts.dart';
import '../../data/api.dart';
import '../../data/app_state.dart';
import '../home/home_shell.dart';
import 'passkey_setup_screen.dart';
import 'profile_setup_screen.dart';

/// Where to go once the number is confirmed: the profile (new account), the fingerprint offer, or the chats.
void afterLogin(BuildContext context, AuthResult r) {
  final s = AppState.instance;
  Accounts.signedOutNotice = false;
  s.phone = r.user.phone;
  final fp = Api.instance.hasFingerprint;
  s.setPasskey(fp);
  final nav = Navigator.of(context);
  if (r.user.name.isEmpty || r.user.username == null) {
    nav.pushReplacement(MaterialPageRoute(builder: (_) => ProfileSetupScreen(offerPasskey: !fp, name: r.user.name.isEmpty ? r.suggestedName : r.user.name)));
    return;
  }
  s.finishOnboarding(name: r.user.name, username: r.user.username!, about: r.user.about);
  if (!fp) {
    nav.pushReplacement(MaterialPageRoute(builder: (_) => const PasskeySetupScreen()));
  } else {
    nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const HomeShell()), (_) => false);
  }
}
