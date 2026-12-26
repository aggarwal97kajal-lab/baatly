import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_state.dart';
import '../data/calls.dart';
import '../data/group_calls.dart';
import '../data/secure_screen.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';

/// Leaving BAATLY blurs it at once, so chats can't be read in recent apps.
class PrivacyShield extends StatefulWidget {
  final Widget child;
  const PrivacyShield({super.key, required this.child});

  static const off = 0, blur = 1, hide = 2;
  static const _ch = MethodChannel('baatly/privacy');

  /// Android often takes its picture for recent apps before any blur is drawn (seen in
  /// 3 of 4 tries after Home), so Android 13+ is told to take none, in both modes.
  /// Before Android 13 that is only possible by blocking screenshots as well: "Hide completely".
  static Future<void> apply() async {
    final mode = AppState.instance.shield;
    var done = false;
    try {
      done = await _ch.invokeMethod<bool>('hideInRecents', mode != off) ?? false;
    } catch (_) {}
    SecureScreen.forRecents = mode == hide && !done;
    await SecureScreen.refresh();
  }

  @override
  State<PrivacyShield> createState() => _PrivacyShieldState();
}

class _PrivacyShieldState extends State<PrivacyShield> with WidgetsBindingObserver {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PrivacyShield.apply();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Ready before it is needed: there is time for one frame only.
    precacheImage(const AssetImage('assets/brand/mark_white.png'), context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final calling = CallService.instance.current != null || GroupCallService.instance.current != null;
    final on = state != AppLifecycleState.resumed && AppState.instance.shield != PrivacyShield.off && !calling;
    // No animation on the way out: Android takes its picture right away.
    if (on == _on) return;
    setState(() => _on = on);
    // Android stops asking for frames a moment after this. Draw this one now, not when asked.
    if (on) WidgetsBinding.instance.scheduleWarmUpFrame();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          ignoring: !_on,
          child: AnimatedOpacity(
            opacity: _on ? 1 : 0,
            duration: _on ? Duration.zero : const Duration(milliseconds: 220),
            child: !_on
                ? ColoredBox(color: bc.bg)
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      color: bc.bg.withOpacity(0.45),
                      alignment: Alignment.center,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Container(
                          width: 104,
                          height: 104,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: Mitti.terracotta, borderRadius: BorderRadius.circular(30)),
                          child: const BaatlyMark(size: 72, white: true),
                        ),
                        const SizedBox(height: 18),
                        Text('BAATLY', style: TextStyle(fontFamily: 'Geist', fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: -0.6, color: bc.text, decoration: TextDecoration.none)),
                      ]),
                    ),
                  ),
          ),
        ),
      ),
    ]);
  }
}
