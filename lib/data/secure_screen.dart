import 'package:flutter/widgets.dart';
import 'package:no_screenshot/no_screenshot.dart';

import 'app_state.dart';

/// Blocks screenshots / screen recording (Android FLAG_SECURE) while a
/// protected screen is open: view-once media, locked chats, or everywhere
/// when "All chats" is on. Blocked screens also show black in recent apps.
class SecureScreen {
  SecureScreen._();
  static int _holds = 0;
  static bool? _applied;
  /// Privacy Shield "Hide completely" on phones where only this can do it.
  static bool forRecents = false;

  static Future<void> _apply() async {
    final want = _holds > 0 || AppState.instance.shotBlockAll || forRecents;
    if (_applied == want) return;
    _applied = want;
    try {
      if (want) {
        await NoScreenshot.instance.screenshotOff();
      } else {
        await NoScreenshot.instance.screenshotOn();
      }
    } catch (_) {}
  }

  /// Call on app start and after the setting changes.
  static Future<void> refresh() => _apply();

  static Future<void> hold() {
    _holds++;
    return _apply();
  }

  static Future<void> release() {
    if (_holds > 0) _holds--;
    return _apply();
  }
}

/// No screenshots while this is on screen.
class NoShots extends StatefulWidget {
  final bool Function() on;
  final Widget child;
  const NoShots({super.key, required this.on, required this.child});
  @override
  State<NoShots> createState() => _NoShotsState();
}

class _NoShotsState extends State<NoShots> {
  bool _held = false;

  void _set(bool on) {
    if (on == _held) return;
    _held = on;
    on ? SecureScreen.hold() : SecureScreen.release();
  }

  void _look() => _set(widget.on());

  @override
  void initState() {
    super.initState();
    AppState.instance.addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(NoShots old) {
    super.didUpdateWidget(old);
    _look();
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_look);
    _set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
