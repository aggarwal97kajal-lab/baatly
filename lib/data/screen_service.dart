import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Captures this phone's screen: Android's question, the "You are sharing your
/// screen" notification, then the picture. The order matters to Android 14+.
class ScreenService {
  ScreenService._();
  static const _ch = MethodChannel('baatly/screen_service');

  /// Null when the person said no to Android's question. [onStopped] runs when it is
  /// ended from the notification or by Android itself.
  static Future<MediaStream?> capture({required void Function() onStopped}) async {
    if (!await Helper.requestCapturePermission(fullScreenOnly: true)) return null;
    try {
      _ch.setMethodCallHandler((c) async {
        if (c.method == 'stopped') onStopped();
      });
      // Comes back only once the notification is really up.
      await _ch.invokeMethod<bool>('start').timeout(const Duration(seconds: 10));
      return await navigator.mediaDevices.getDisplayMedia({'video': true, 'audio': false});
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod<bool>('stop');
    } catch (_) {}
  }
}
