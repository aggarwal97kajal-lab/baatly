import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// What flies in or out of the capsule: a photo, or an icon / a few words.
class CapsulePiece {
  final String kind; // image, video, voice or note
  final String? path;
  final String text;
  const CapsulePiece(this.kind, {this.path, this.text = ''});

  /// Up to four pieces: the files first, the message always gets a place.
  static List<CapsulePiece> from(List<dynamic> items, String note) {
    final files = [for (final x in items) if (x is Map && x['gone'] != true) CapsulePiece('${x['t']}', path: x['p'] as String?)];
    return [...files.take(note.isEmpty ? 4 : 3), if (note.isNotEmpty) CapsulePiece('note', text: note)];
  }
}

/// The capsule closing and locking, or opening, over the whole screen. Tap to skip.
class CapsuleAnimation extends StatefulWidget {
  final bool lock;
  final String title;
  final String date;
  final List<CapsulePiece> pieces;
  const CapsuleAnimation({super.key, required this.lock, required this.title, required this.date, required this.pieces});

  static Future<void> play(BuildContext context, {required bool lock, required String title, required String date, required List<CapsulePiece> pieces}) async {
    // "Remove animations" is on in the phone's settings.
    if (MediaQuery.of(context).disableAnimations) return;
    await Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 120),
      reverseTransitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => CapsuleAnimation(lock: lock, title: title, date: date, pieces: pieces),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  @override
  State<CapsuleAnimation> createState() => _CapsuleAnimationState();
}

class _CapsuleAnimationState extends State<CapsuleAnimation> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _closed = false;
  bool _buzzed = false;

  double get _length => widget.lock ? 4.9 : 3.9;
  /// When the lock snaps shut, or pops off.
  double get _click => widget.lock ? 3.05 : 1.05;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: Duration(milliseconds: (_length * 1000).round()))
      ..addListener(() {
        if (!_buzzed && _c.value * _length >= _click) {
          _buzzed = true;
          unawaited(HapticFeedback.vibrate());
        }
      })
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _close();
      })
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  static double _cl(double x) => x.clamp(0.0, 1.0);
  static double _smooth(double x) => x * x * (3 - 2 * x);
  /// Goes a little past the end and settles.
  static double _spring(double x) => 1 + 2.7 * pow(x - 1, 3) + 1.7 * pow(x - 1, 2);
  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF000000),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _close,
          child: LayoutBuilder(
            builder: (context, box) => AnimatedBuilder(animation: _c, builder: (_, __) => _frame(box.biggest, _c.value * _length)),
          ),
        ),
      );

  Widget _frame(Size size, double t) {
    final k = min(size.width / 390, size.height / 844);
    final cx = size.width / 2, cy = size.height / 2;
    final n = widget.pieces.length;

    double gap, glow, lockScale, shake = 0, scale = 1, lift = 0, body = 1, titleOp = 1, dateOp;
    bool shut;
    final pieces = <Widget>[];
    if (widget.lock) {
      gap = _lerp(75, 0, _smooth(_cl((t - 2.05) / 0.35)));
      glow = t < 2.4 ? 0.35 + 0.4 * _cl(t / 2) : 0.95 * (1 - _cl((t - 2.4) / 0.7));
      lockScale = _spring(_cl((t - 2.7) / 0.3));
      if (t < 2.7) lockScale = 0;
      shut = t >= _click;
      if (t > 3.05 && t < 3.3) shake = sin(t * 70) * 3;
      final e = _smooth(_cl((t - 4.2) / 0.45));
      scale = 1 - 0.72 * e;
      lift = -170 * e;
      titleOp = 1 - _cl((t - 4.1) / 0.2);
      dateOp = _cl((t - 3.25) / 0.3) * (1 - _cl((t - 4.1) / 0.2));
      const from = [Offset(-125, -190), Offset(125, -180), Offset(-120, 200), Offset(123, 190)];
      for (var i = 0; i < n; i++) {
        final q = _smooth(_cl((t - 0.5 - i * 0.22) / 0.75));
        final inn = _cl((t - i * 0.08) / 0.4);
        if (q > 0.97 || inn == 0) continue;
        final at = Offset(from[i].dx * (1 - q), from[i].dy * (1 - q) - sin(q * pi) * 70);
        pieces.add(_piece(i, cx, cy, k, at, _spring(inn) * (1 - 0.82 * q), (i.isOdd ? 1 : -1) * (8 + q * 160) * pi / 180, 1));
      }
    } else {
      shut = t < _click;
      if (t > 0.35 && t < 1.05) shake = sin(t * 62) * 5 * _cl((t - 0.35) / 0.5);
      lockScale = t < 1.3 ? 1 : 1 - _cl((t - 1.3) / 0.2);
      gap = 230 * _cl(_spring(_cl((t - 1.45) / 0.5)));
      if (t < 1.45) gap = 0;
      glow = 0.25 + 0.75 * _cl((t - 1.4) / 0.3) * (1 - 0.75 * _cl((t - 2.2) / 0.8));
      scale = max(0, _spring(_cl(t / 0.35)));
      body = 1 - _cl((t - 2.0) / 0.5);
      dateOp = _cl((t - 2.6) / 0.4);
      final to = switch (n) {
        1 => const [Offset.zero],
        2 => const [Offset(-83, 0), Offset(83, 0)],
        3 => const [Offset(-83, -90), Offset(83, -90), Offset(0, 90)],
        _ => const [Offset(-83, -90), Offset(83, -90), Offset(-83, 90), Offset(83, 90)],
      };
      for (var i = 0; i < n; i++) {
        final q = _cl((t - 1.6 - i * 0.12) / 0.55);
        if (q == 0) continue;
        final b = _spring(q);
        pieces.add(_piece(i, cx, cy, k, to[i] * b, max(0, 1.62 * b), (1 - b) * (i.isOdd ? 1 : -1) * pi / 2, _cl(q * 4)));
      }
    }

    final capsule = Positioned(
      left: cx - 210 * k,
      top: cy - 210 * k,
      width: 420 * k,
      height: 420 * k,
      child: Transform.translate(
        offset: Offset(shake * k, lift * k),
        child: Transform.scale(
          scale: scale,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            Opacity(
              opacity: _cl(glow),
              child: const DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Color(0xCCFFD9A0), Color(0x55E0705A), Color(0x00E0705A)], stops: [0, 0.4, 0.7])),
                child: SizedBox.expand(),
              ),
            ),
            Opacity(
              opacity: body,
              child: CustomPaint(size: Size(420 * k, 420 * k), painter: _CapsulePainter(gap: gap * k, k: k, bandUp: !widget.lock)),
            ),
            if (lockScale > 0)
              Transform.scale(
                scale: lockScale,
                child: Container(
                  width: 54 * k,
                  height: 54 * k,
                  decoration: BoxDecoration(color: const Color(0xFF2A211E), shape: BoxShape.circle, border: Border.all(color: const Color(0xFFFFD98A), width: 3 * k)),
                  child: Icon(shut ? Icons.lock_rounded : Icons.lock_open_rounded, color: const Color(0xFFFFD98A), size: 28 * k),
                ),
              ),
          ]),
        ),
      ),
    );

    Widget words(double top, double opacity, List<Widget> children) => Positioned(
          left: 24,
          right: 24,
          top: top,
          child: Opacity(opacity: _cl(opacity), child: Column(children: children)),
        );
    return Stack(children: [
      Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(radius: 0.9, colors: const [Color(0xFF3A241D), Color(0xFF000000)])))),
      words(cy - (widget.lock ? 285 : 320) * k, titleOp, [
        Text(widget.title, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
      ]),
      if (widget.lock) ...pieces,
      capsule,
      if (!widget.lock) ...pieces,
      words(cy + (widget.lock ? 225 : 270) * k, dateOp, [
        Text(widget.lock ? 'Locked until' : 'Locked on ${widget.date}', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFCDBCAE), fontSize: 15)),
        if (widget.lock) Text(widget.date, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFE98870), fontSize: 20, fontWeight: FontWeight.w700)),
      ]),
    ]);
  }

  Widget _piece(int i, double cx, double cy, double k, Offset at, double scale, double turn, double opacity) {
    final p = widget.pieces[i];
    final side = 92 * k;
    final photo = p.kind == 'image' && p.path != null;
    return Positioned(
      left: cx + at.dx * k - side / 2,
      top: cy + at.dy * k - side / 2,
      width: side,
      height: side,
      child: Opacity(
        opacity: opacity,
        child: Transform.rotate(
          angle: turn,
          child: Transform.scale(
            scale: scale,
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: p.kind == 'note' ? const Color(0xFFFBEEE0) : const Color(0xFF7B4F3A),
                borderRadius: BorderRadius.circular(16 * k),
                border: Border.all(color: Colors.white, width: 3 * k),
              ),
              alignment: Alignment.center,
              child: photo
                  ? Image.file(File(p.path!), width: side, height: side, cacheWidth: 450, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => Icon(Icons.photo_rounded, color: Colors.white, size: 36 * k))
                  : p.kind == 'note'
                      ? Padding(
                          padding: EdgeInsets.all(6 * k),
                          child: Text(p.text, maxLines: 4, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(color: const Color(0xFF3A2A22), fontSize: 11 * k, height: 1.25, fontWeight: FontWeight.w600)),
                        )
                      : Icon(p.kind == 'video' ? Icons.play_circle_fill_rounded : (p.kind == 'voice' ? Icons.mic_rounded : Icons.photo_rounded), color: Colors.white, size: 40 * k),
            ),
          ),
        ),
      ),
    );
  }
}

class _CapsulePainter extends CustomPainter {
  final double gap;
  final double k;
  /// The gold band goes with the top half (opening) or waits on the bottom one (locking).
  final bool bandUp;
  _CapsulePainter({required this.gap, required this.k, required this.bandUp});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = 75 * k, h = 150 * k;
    void half(Rect rect, bool top, List<Color> colors) {
      final round = Radius.circular(r);
      final shape = top ? RRect.fromRectAndCorners(rect, topLeft: round, topRight: round) : RRect.fromRectAndCorners(rect, bottomLeft: round, bottomRight: round);
      canvas.drawRRect(shape, Paint()..shader = LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: colors, stops: const [0, 0.6, 1]).createShader(rect));
      // Shine down the left side.
      canvas.save();
      canvas.clipRRect(shape);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(rect.left + 16 * k, rect.top + (top ? 34 * k : -20 * k), 13 * k, h - 14 * k), Radius.circular(7 * k)),
        Paint()
          ..color = Colors.white.withOpacity(0.28)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * k),
      );
      canvas.restore();
    }

    half(Rect.fromLTWH(c.dx - r, c.dy - h - gap, r * 2, h), true, const [Color(0xFFF0907A), Color(0xFFC9543C), Color(0xFF93392A)]);
    half(Rect.fromLTWH(c.dx - r, c.dy + gap, r * 2, h), false, const [Color(0xFFFBEEE0), Color(0xFFE2CDB8), Color(0xFFA8917C)]);
    final band = Rect.fromLTWH(c.dx - 81 * k, c.dy - 15 * k + (bandUp ? -gap : gap), 162 * k, 30 * k);
    canvas.drawRRect(
      RRect.fromRectAndRadius(band, Radius.circular(8 * k)),
      Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFFFE2A6), Color(0xFFC99136)]).createShader(band),
    );
  }

  @override
  bool shouldRepaint(covariant _CapsulePainter old) => old.gap != gap || old.k != k;
}
