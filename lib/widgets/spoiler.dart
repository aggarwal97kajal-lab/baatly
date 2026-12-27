import 'dart:math';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../data/app_state.dart';
import '../data/messenger.dart';
import '../data/models.dart';

/// A photo or video sent as a spoiler: blurred until it is tapped.
class SpoilerCover extends StatefulWidget {
  final Message m;
  final Widget child;
  final double radius;
  const SpoilerCover({super.key, required this.m, required this.child, this.radius = 14});
  @override
  State<SpoilerCover> createState() => _SpoilerCoverState();
}

class _SpoilerCoverState extends State<SpoilerCover> with TickerProviderStateMixin {
  late final _sparkle = AnimationController(vsync: this, duration: const Duration(seconds: 6));
  late final _open = AnimationController(vsync: this, duration: const Duration(milliseconds: 480), value: widget.m.hidden ? 0 : 1);

  @override
  void initState() {
    super.initState();
    if (widget.m.hidden) _sparkle.repeat();
  }

  @override
  void dispose() {
    _sparkle.dispose();
    _open.dispose();
    super.dispose();
  }

  Future<void> _show() async {
    if (!widget.m.hidden) return;
    widget.m.media!['shown'] = true;
    Messenger.instance.saveSoon();
    if (widget.m.kind == MsgKind.image) Messenger.instance.downloadMedia(widget.m).ignore();
    await _open.animateTo(1, curve: Curves.easeOutCubic);
    _sparkle.stop();
    AppState.instance.changed();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.m.fromMe) {
      return Stack(children: [
        widget.child,
        const Positioned(top: 8, right: 8, child: _Tag(icon: Icons.blur_on_rounded, text: 'Spoiler', small: true)),
      ]);
    }
    return AnimatedBuilder(
      animation: _open,
      builder: (_, child) {
        final v = 1 - _open.value;
        if (v == 0) return child!;
        return GestureDetector(
          onTap: _show,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(widget.radius),
            child: Stack(children: [
              IgnorePointer(child: ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 30 * v, sigmaY: 30 * v, tileMode: TileMode.clamp), child: child)),
              Positioned.fill(
                child: Opacity(
                  opacity: v,
                  child: ColoredBox(
                    color: const Color(0x33000000),
                    child: CustomPaint(
                      painter: _Sparkle(_sparkle),
                      child: const Center(child: FittedBox(fit: BoxFit.scaleDown, child: _Tag(icon: Icons.visibility_rounded, text: 'Tap to view'))),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _Tag extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool small;
  const _Tag({required this.icon, required this.text, this.small = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: small ? const EdgeInsets.fromLTRB(7, 3, 9, 3) : const EdgeInsets.fromLTRB(14, 9, 16, 9),
        decoration: BoxDecoration(color: const Color(0x8C000000), borderRadius: BorderRadius.circular(22)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: small ? 14 : 19, color: Colors.white),
          SizedBox(width: small ? 4 : 8),
          Text(text, style: TextStyle(color: Colors.white, fontSize: small ? 11.5 : 15, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Sparkle extends CustomPainter {
  final Animation<double> t;
  _Sparkle(this.t) : super(repaint: t);
  static final _r = Random(4);
  static final _dots = [for (var i = 0; i < 110; i++) (_r.nextDouble(), _r.nextDouble(), _r.nextDouble() * 6.28, 1 + _r.nextInt(4), 0.7 + _r.nextDouble())];

  @override
  void paint(Canvas c, Size s) {
    final p = Paint();
    for (final (x, y, a, n, r) in _dots) {
      p.color = Color.fromRGBO(255, 255, 255, 0.45 + 0.45 * sin(a + t.value * 6.2832 * n * 2));
      c.drawCircle(Offset(x * s.width, y * s.height), r, p);
    }
  }

  @override
  bool shouldRepaint(_Sparkle old) => false;
}

/// "Spoiler" under a photo or video that is about to be sent.
class SpoilerSwitch extends StatelessWidget {
  final bool on;
  final ValueChanged<bool> onChanged;
  const SpoilerSwitch({super.key, required this.on, required this.onChanged});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Material(
          color: on ? Colors.white : const Color(0x29FFFFFF),
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () => onChanged(!on),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 17, 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.blur_on_rounded, size: 20, color: on ? Theme.of(context).colorScheme.primary : Colors.white),
                const SizedBox(width: 8),
                Text(on ? 'Spoiler on' : 'Spoiler', style: TextStyle(color: on ? Colors.black87 : Colors.white, fontWeight: FontWeight.w600, fontSize: 15)),
              ]),
            ),
          ),
        ),
      );
}

/// The preview itself, blurred while "Spoiler" is on, so the sender sees what they send.
class SpoilerPreview extends StatelessWidget {
  final bool on;
  final Widget child;
  const SpoilerPreview({super.key, required this.on, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: on ? 1 : 0),
        duration: const Duration(milliseconds: 300),
        builder: (_, v, c) => v == 0 ? c! : ClipRect(child: ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 24 * v, sigmaY: 24 * v, tileMode: TileMode.clamp), child: c)),
        child: child,
      );
}
