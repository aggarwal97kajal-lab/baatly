import 'dart:async';
import 'dart:math';

import 'package:truecaller_sdk/truecaller_sdk.dart';

class TruecallerException implements Exception {
  final String code;
  TruecallerException(this.code);
}

/// Login with the Truecaller app on this phone. Only its own users (one tap): never the missed-call check, which
/// needs permissions Google Play doesn't allow for this.
class Truecaller {
  /// Truecaller is here, signed in, and can confirm the number.
  static Future<bool> usable() async {
    try {
      // The plugin never answers these set-up calls, so waiting for them would wait forever.
      _go(TcSdk.initializeSDK(
        sdkOption: TcSdkOptions.OPTION_VERIFY_ONLY_TC_USERS,
        footerType: TcSdkOptions.FOOTER_TYPE_ANOTHER_MOBILE_NO,
        ctaText: TcSdkOptions.CTA_TEXT_CONTINUE,
        buttonColor: 0xFFB4532F,
        buttonTextColor: 0xFFFFFFFF,
      ));
      return await TcSdk.isOAuthFlowUsable.timeout(const Duration(seconds: 2)) == true;
    } catch (_) {
      return false;
    }
  }

  /// Opens Truecaller's sheet. Null: the person closed it or wants another number.
  static Future<({String code, String verifier})?> ask({required bool dark}) async {
    final rnd = Random.secure();
    final state = [for (var i = 0; i < 32; i++) rnd.nextInt(16).toRadixString(16)].join();
    final done = Completer<({String code, String verifier})?>();
    void fail(String code) {
      if (!done.isCompleted) done.completeError(TruecallerException(code));
    }

    String verifier = '';
    final sub = TcSdk.streamCallbackData.listen((r) {
      if (done.isCompleted) return;
      if (r.result == TcSdkCallbackResult.success) {
        final d = r.tcOAuthData!;
        // Not the answer to our question: don't use it.
        if (d.state != state) return fail('STATE');
        done.complete((code: d.authorizationCode, verifier: verifier));
      } else {
        final c = r.error?.code ?? 0;
        // 2, 13: went back; 14: "use another number".
        c == 2 || c == 13 || c == 14 ? done.complete(null) : fail('TC$c');
      }
    }, onError: (_) => fail('TC-ANSWER'));
    try {
      final v = await TcSdk.generateRandomCodeVerifier.timeout(const Duration(seconds: 5)) as String?;
      final challenge = v == null ? null : await TcSdk.generateCodeChallenge(v).timeout(const Duration(seconds: 5)) as String?;
      if (v == null || challenge == null) throw TruecallerException('TC-DEVICE');
      verifier = v;
      _go(TcSdk.setTheme(dark ? 1 : 0));
      _go(TcSdk.setOAuthState(state));
      _go(TcSdk.setOAuthScopes(const ['openid', 'phone', 'profile']));
      _go(TcSdk.setCodeChallenge(challenge));
      _go(TcSdk.getAuthorizationCode, (_) => fail('TC-OPEN'));
      return await done.future.timeout(const Duration(minutes: 3), onTimeout: () => null);
    } on TruecallerException {
      rethrow;
    } catch (_) {
      throw TruecallerException('TC-DEVICE');
    } finally {
      sub.cancel().ignore();
    }
  }

  static void _go(Future<dynamic> f, [void Function(Object)? failed]) => f.then((_) {}, onError: (Object e) => failed?.call(e));
}
