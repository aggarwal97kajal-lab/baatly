import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'pin_login_screen.dart';
import 'package:flutter/services.dart';
import 'package:smart_auth/smart_auth.dart';

import '../../config.dart';
import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../home/home_shell.dart';
import 'passkey_setup_screen.dart';
import 'profile_setup_screen.dart';

/// Verifies the SMS code via the BAATLY server (Message Central does the actual
/// sending and checking). Without a backend configured it runs the offline demo.
class OtpScreen extends StatefulWidget {
  final String phone;
  final String countryCode;
  final String number;
  final OtpRequest? request;
  const OtpScreen({super.key, required this.phone, required this.countryCode, required this.number, this.request});
  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

enum _Stage { enter, checking, wrong, verified }

class _OtpScreenState extends State<OtpScreen> with SingleTickerProviderStateMixin {
  _Stage _stage = _Stage.enter;
  int _fails = 0;
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  int _left = 30;
  Timer? _timer;
  bool _verifying = false;
  String? _error;
  OtpRequest? _req;

  bool get _demo => !kHasBackend || (_req?.demo ?? false);

  @override
  void initState() {
    super.initState();
    _req = widget.request;
    _startTimer();
    _listenSms();
  }

  /// Android shows "Allow BAATLY to read this message?" when the SMS arrives;
  /// on Allow the code is filled in and checked. No SMS permission is needed.
  Future<void> _listenSms() async {
    if (!kHasBackend) return;
    try {
      final res = await SmartAuth.instance.getSmsWithUserConsentApi();
      final code = res.data?.code;
      if (!mounted || _verifying || code == null || code.length != 6) return;
      setState(() => _ctrl.text = code);
      await _verify();
    } catch (_) {
      // Not available on this phone: type the code by hand.
    }
  }

  void _stopSms() => SmartAuth.instance.removeUserConsentApiListener().ignore();

  void _startTimer() {
    _timer?.cancel();
    setState(() => _left = 30);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_left <= 1) t.cancel();
      setState(() => _left = (_left - 1).clamp(0, 30));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (kHasBackend) _stopSms();
    _spin.dispose();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _resend() async {
    if (!kHasBackend) return _startTimer();
    try {
      final r = await Api.instance.sendOtp(widget.countryCode, widget.number);
      _listenSms();
      setState(() {
        _req = r;
        _error = null;
        _ctrl.clear();
      });
      _startTimer();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _verify() async {
    if (_ctrl.text.length != 6 || _verifying) return;
    _focus.unfocus();
    setState(() {
      _verifying = true;
      _error = null;
      _stage = _Stage.checking;
    });
    _spin.repeat();
    final s = AppState.instance;
    try {
      if (!kHasBackend) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        s.phone = widget.phone;
        await _celebrate();
        _go(const ProfileSetupScreen());
        return;
      }
      final AuthResult r;
      try {
        r = await Api.instance.verifyOtp(_req!.requestId, _ctrl.text);
      } on PinRequired catch (p) {
        if (!mounted) return;
        final res = await Navigator.of(context).push<AuthResult>(MaterialPageRoute(builder: (_) => PinLoginScreen(ticket: p.ticket, resetAt: p.resetAt)));
        if (res == null) {
          setState(() {
            _ctrl.clear();
            _stage = _Stage.enter;
          });
          return;
        }
        _afterLogin(res);
        return;
      }
      await _celebrate();
      if (mounted) _afterLogin(r);
    } on ApiException catch (e) {
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _stage = _Stage.wrong;
        _fails++;
      });
      // Show the red digits for a moment, then start over.
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (!mounted) return;
      setState(_ctrl.clear);
    } finally {
      if (mounted) {
        _spin.stop();
        setState(() {
          _verifying = false;
          if (_stage == _Stage.checking) _stage = _Stage.enter;
        });
        // After the field is editable again, so the keyboard comes back.
        if (_stage == _Stage.wrong) WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      }
    }
  }

  Future<void> _celebrate() async {
    if (!mounted) return;
    HapticFeedback.lightImpact();
    setState(() => _stage = _Stage.verified);
    await Future<void>.delayed(const Duration(milliseconds: 1300));
  }

  void _afterLogin(AuthResult r) {
    final s = AppState.instance;
    s.phone = r.user.phone;
    final fp = Api.instance.hasFingerprint;
    s.setPasskey(fp);
    if (r.user.name.isEmpty || r.user.username == null) {
      _go(ProfileSetupScreen(offerPasskey: !fp));
    } else if (!fp) {
      s.finishOnboarding(name: r.user.name, username: r.user.username!, about: r.user.about);
      _go(const PasskeySetupScreen());
    } else {
      s.finishOnboarding(name: r.user.name, username: r.user.username!, about: r.user.about);
      Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const HomeShell()), (_) => false);
    }
  }

  void _go(Widget w) {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => w));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final code = _ctrl.text;
    final wrong = _stage == _Stage.wrong;
    final done = _stage == _Stage.verified;
    final title = switch (_stage) {
      _Stage.enter => 'Check your messages',
      _Stage.checking => 'Checking your code',
      _Stage.wrong => "Let's try again",
      _Stage.verified => "You're verified",
    };
    final sub = wrong ? (_error ?? "That code isn't right.") : (done ? 'Your number is confirmed.' : 'Enter the code sent to\n${widget.phone}');
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(backgroundColor: bc.bg),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.symmetric(horizontal: 24), children: [
          Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 650),
              curve: Curves.easeOutBack,
              builder: (_, v, child) => Transform.translate(offset: Offset(0, -60 * (1 - v)), child: Transform.scale(scale: 0.4 + 0.6 * v, child: child)),
              child: Container(
                width: 86,
                height: 62,
                decoration: BoxDecoration(gradient: bc.brand, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.mail_rounded, color: Colors.white, size: 40),
              ),
            ),
          ),
          const SizedBox(height: 22),
          AnimatedSwitcher(
            duration: Mitti.medium,
            child: Text(title, key: ValueKey(title), textAlign: TextAlign.center, style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600, color: bc.text)),
          ),
          const SizedBox(height: 8),
          Text(sub, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, color: wrong ? Mitti.error : bc.muted)),
          const SizedBox(height: 28),
          if (!done)
            TweenAnimationBuilder<double>(
              // A new key on every wrong code restarts the shake.
              key: ValueKey(_fails),
              tween: Tween(begin: _fails == 0 ? 1 : 0, end: 1),
              duration: const Duration(milliseconds: 450),
              builder: (_, v, child) => Transform.translate(offset: Offset(math.sin(v * math.pi * 6) * 10 * (1 - v), 0), child: child),
              child: GestureDetector(
                onTap: _focus.requestFocus,
                child: Stack(children: [
                  Opacity(
                    opacity: 0,
                    child: TextField(
                      controller: _ctrl,
                      focusNode: _focus,
                      autofocus: true,
                      readOnly: _verifying,
                      keyboardType: TextInputType.number,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                      onChanged: (v) {
                        setState(() {
                          _error = null;
                          _stage = _Stage.enter;
                        });
                        if (v.length == 6) _verify();
                      },
                    ),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    for (var i = 0; i < 6; i++)
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: Duration(milliseconds: 350 + i * 90),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: child)),
                        child: AnimatedContainer(
                          duration: Mitti.fast,
                          width: 46,
                          height: 56,
                          alignment: Alignment.center,
                          clipBehavior: Clip.hardEdge,
                          decoration: BoxDecoration(
                            color: bc.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: wrong ? Mitti.error : (i == code.length ? context.primary : bc.line), width: wrong || i == code.length ? 2 : 1.5),
                          ),
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            transitionBuilder: (child, a) => SlideTransition(position: Tween(begin: const Offset(0, -1), end: Offset.zero).animate(a), child: FadeTransition(opacity: a, child: child)),
                            child: Text(i < code.length ? code[i] : '', key: ValueKey(i < code.length ? code[i] : ''), style: TextStyle(fontSize: 23, fontWeight: FontWeight.w600, color: bc.text)),
                          ),
                        ),
                      ),
                  ]),
                ]),
              ),
            ),
          const SizedBox(height: 30),
          if (_stage == _Stage.checking)
            Center(child: RotationTransition(turns: _spin, child: CustomPaint(size: const Size(80, 80), painter: _Petals(context.primary))))
          else if (done)
            Center(
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 600),
                curve: Curves.elasticOut,
                builder: (_, v, child) => Transform.scale(scale: v, child: child),
                child: Stack(alignment: Alignment.center, children: [
                  CustomPaint(size: const Size(96, 96), painter: _Petals(context.primary, merged: true)),
                  const Icon(Icons.check_rounded, color: Colors.white, size: 46),
                ]),
              ),
            )
          else
            Center(
              child: _left > 0
                  ? Text('Resend code in ${_left}s', style: TextStyle(fontSize: 13, color: bc.muted))
                  : TextButton(onPressed: _resend, child: const Text('Resend code')),
            ),
          if (_demo && !done)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(kHasBackend ? 'Test mode: SMS is not connected yet. Enter 123456.' : 'Demo build: enter any 6 digits.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: bc.muted)),
            ),
        ]),
      ),
    );
  }
}

/// Six petals: spread out while checking, merged into a flower when verified.
class _Petals extends CustomPainter {
  final Color color;
  final bool merged;
  _Petals(this.color, {this.merged = false});

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    for (var i = 0; i < 6; i++) {
      final petal = merged ? Rect.fromCircle(center: Offset(0, -r * 0.45), radius: r * 0.5) : Rect.fromCenter(center: Offset(0, -r * 0.66), width: r * 0.38, height: r * 0.6);
      canvas.drawOval(petal, Paint()..color = merged ? color : color.withOpacity(0.45 + i * 0.11));
      canvas.rotate(math.pi / 3);
    }
  }

  @override
  bool shouldRepaint(covariant _Petals old) => old.color != color || old.merged != merged;
}
