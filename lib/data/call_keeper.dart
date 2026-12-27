import 'package:flutter/services.dart';

/// The "Ongoing call" notification: keeps the microphone on and BAATLY alive while the call is not on screen.
class CallKeeper {
  static const _ch = MethodChannel('baatly/call_service');

  static Future<void> start(String who, {required bool video}) async {
    try {
      await _ch.invokeMethod<bool>('start', {'title': who, 'text': video ? 'Ongoing video call' : 'Ongoing voice call', 'video': video});
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod<bool>('stop');
    } catch (_) {}
  }
}
