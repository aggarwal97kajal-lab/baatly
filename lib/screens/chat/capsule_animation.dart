import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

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
      transitionDuration: const Duration(milliseconds: 60),
      reverseTransitionDuration: const Duration(milliseconds: 220),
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
  final _images = <int, ui.Image>{};

  double get _length => widget.lock ? 5.3 : 4.1;
  /// When the cap closes, or comes off.
  double get _click => widget.lock ? 2.58 : 1.4;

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
      });
    unawaited(_start());
  }

  /// The photos are decoded first (small), so the first frames don't stutter.
  Future<void> _start() async {
    Future<void> load(int i, String path) async {
      try {
        final codec = await ui.instantiateImageCodec(await File(path).readAsBytes(), targetWidth: 420);
        final img = (await codec.getNextFrame()).image;
        codec.dispose();
        mounted ? _images[i] = img : img.dispose();
      } catch (_) {}
    }

    await Future.wait([
      for (final (i, p) in widget.pieces.indexed)
        if (p.kind == 'image' && p.path != null) load(i, p.path!),
    ]).timeout(const Duration(milliseconds: 700), onTimeout: () => const []);
    if (mounted && !_closed) unawaited(_c.forward());
  }

  @override
  void dispose() {
    _c.dispose();
    for (final i in _images.values) {
      i.dispose();
    }
    super.dispose();
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: Semantics(
          label: widget.lock ? 'Capsule locked. Opens on ${widget.date}' : 'Capsule opened',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: CustomPaint(size: Size.infinite, painter: CapsulePainter(clock: _c, length: _length, lock: widget.lock, title: widget.title, date: widget.date, pieces: widget.pieces, images: _images)),
          ),
        ),
      );
}

double _cl(double x) => x.clamp(0.0, 1.0);
double _sm(double x) {
  x = _cl(x);
  return x * x * (3 - 2 * x);
}

double _out(double x) => 1 - pow(1 - _cl(x), 3).toDouble();
double _mix(double a, double b, double k) => a + (b - a) * k;
/// Goes a little past the end and settles.
double _spring(double x) {
  x = _cl(x);
  return 1 + 2.0 * pow(x - 1, 3) + 1.0 * pow(x - 1, 2);
}

/// A glass cup and a terracotta metal cap. Drawn on a 540 x 960 board.
class CapsulePainter extends CustomPainter {
  final Animation<double> clock;
  final double length;
  final bool lock;
  final String title, date;
  final List<CapsulePiece> pieces;
  final Map<int, ui.Image> images;
  CapsulePainter({required this.clock, required this.length, required this.lock, required this.title, required this.date, required this.pieces, required this.images}) : super(repaint: clock);

  static const _r = 80.0, _h = 158.0, _e = 17.0; // radius, half height, curve of the rim
  static const _glow = Color(0xFFFFB070);
  static const _night = Color(0xFF120E0C);
  static final _rim = Rect.fromCenter(center: Offset.zero, width: _r * 2, height: _e * 2);

  /// Where things lie at the bottom: x, y, size, turn.
  static const _rest = [(-28.0, _h - 52, 58.0, -.22), (29.0, _h - 60, 58.0, .2), (-15.0, _h - 96, 58.0, .14), (22.0, _h - 112, 56.0, -.13)];

  static final _metal = const LinearGradient(colors: [
    Color(0xFF4A1A10), Color(0xFFC9614A), Color(0xFFFFD2C0), Color(0xFFE27A60), Color(0xFFC8553D), //
    Color(0xFFA8402B), Color(0xFF9A3A27), Color(0xFFEE9A82), Color(0xFFA8402B), Color(0xFF451609),
  ], stops: [0, .05, .13, .19, .34, .62, .84, .93, .97, 1]).createShader(const Rect.fromLTRB(-_r, -_h, _r, _h));

  static final _cap = Path()
    ..moveTo(-_r, 0)
    ..lineTo(-_r, -_h + _r)
    ..arcTo(Rect.fromCircle(center: const Offset(0, -_h + _r), radius: _r), pi, pi, false)
    ..lineTo(_r, 0)
    ..arcTo(_rim, 0, pi, false)
    ..close();
  static final _cup = Path()
    ..moveTo(-_r, 0)
    ..lineTo(-_r, _h - _r)
    ..arcTo(Rect.fromCircle(center: const Offset(0, _h - _r), radius: _r), pi, -pi, false)
    ..lineTo(_r, 0)
    ..arcTo(_rim, 0, pi, false)
    ..close();
  static final _hollow = Path()
    ..moveTo(-_r + 5, -400)
    ..lineTo(-_r + 5, _h - _r)
    ..arcTo(Rect.fromCircle(center: const Offset(0, _h - _r), radius: _r - 5), pi, -pi, false)
    ..lineTo(_r - 5, -400)
    ..close();

  static Paint _down(double y0, double y1, List<Color> c, [List<double>? s]) =>
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: c, stops: s).createShader(Rect.fromLTRB(-_r, y0, _r, y1));
  static void _spot(Canvas g, Offset c, double r, List<Color> colors, [List<double>? stops]) =>
      g.drawCircle(c, r, Paint()..shader = ui.Gradient.radial(c, r, colors, stops ?? [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)]));

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * length;
    // The chat shows through while the capsule lands in it, or lifts out of it.
    final there = lock ? 1 - _sm((t - 4.75) / .5) : _sm(t / .4);
    canvas.drawRect(Offset.zero & size, Paint()..color = _night.withOpacity(there));
    final k = min(size.width / 540, size.height / 960);
    canvas.save();
    canvas.translate((size.width - 540 * k) / 2, (size.height - 960 * k) / 2);
    canvas.scale(k);
    lock ? _lock(canvas, t) : _open(canvas, t);
    canvas.restore();
  }

  void _lock(Canvas g, double t) {
    const cx = 270.0, cy = 508.0;
    final a = _out(t / .5), e = _sm((t - 4.75) / .55);
    _capsule(
      g,
      x: cx,
      y: _mix(cy, 640, e),
      s: _mix(1.06, .34, e) * _mix(.92, 1, a),
      o: a * (1 - _cl((e - .7) / .3)),
      gap: _mix(122, 0, _sm((t - 2.05) / .55)),
      ring: _sm((t - 2.72) / .62),
      frost: _sm((t - 3.05) / .6),
      shake: t > 2.58 && t < 2.78 ? sin(t * 90) * 2.4 : 0,
      inside: () {
        for (var i = 0; i < pieces.length; i++) {
          final q = (t - .55 - i * .3) / .62;
          if (q < .62) continue;
          final v = _out((q - .62) / .38);
          final (x, y, z, r) = _rest[i];
          _card(g, i, x * v, _mix(-30, y, v), z, r * v);
        }
      },
    );
    // On their way: in front first, then they slip behind the rim.
    const from = [Offset(-150, -215), Offset(150, -190), Offset(-152, 205), Offset(152, 215)];
    for (var i = 0; i < pieces.length; i++) {
      final q = (t - .55 - i * .3) / .62, inn = _out((t - .1 - i * .07) / .45);
      if (q >= .62 || inn <= 0) continue;
      final v = _sm(q / .62);
      _card(g, i, cx + _mix(from[i].dx, 0, v) * 1.12, cy + (_mix(from[i].dy, -52, v) - sin(v * pi) * 46) * 1.12, _mix(104, 64, v) * _mix(.8, 1, inn), (i.isOdd ? 1 : -1) * (.1 + v * .25), inn);
    }
    final off = 1 - _cl((t - 4.6) / .2);
    _text(g, title, 112, 34, Colors.white, _out((t - .1) / .4) * off);
    final d = _out((t - 3.5) / .4);
    _text(g, 'Opens on', _mix(776, 766, d), 18, const Color(0xFFA39385), d * off, FontWeight.w500);
    _text(g, date, _mix(810, 800, d), 32, Colors.white, d * off);
  }

  void _open(Canvas g, double t) {
    const cx = 270.0, cy = 508.0;
    final n = pieces.length;
    final e = _sm(t / .5), gone = _sm((t - 2.35) / .5);
    double when(int i) => (t - 1.62 - (n - 1 - i) * .13) / .8;
    _capsule(
      g,
      x: cx,
      y: _mix(640, cy, e) + 60 * gone,
      s: _mix(.34, 1.06, e) * _mix(1, .9, gone),
      o: _cl(e * 3) * (1 - gone),
      gap: t < 1.4 ? 0 : 190 * _spring((t - 1.4) / .65),
      frost: 1 - _sm((t - .75) / .55),
      ring: 1,
      light: _cl((t - 1.3) / .3) * (1 - .55 * _sm((t - 2.1) / .7)),
      shake: t > .75 && t < 1.38 ? sin(t * 74) * 3 * _cl((t - .75) / .6) : 0,
      inside: () {
        for (var i = 0; i < n; i++) {
          final q = when(i);
          if (q >= .2) continue;
          final v = _cl(q / .2);
          final (x, y, z, r) = _rest[i];
          _card(g, i, _mix(x, 0, v), _mix(y, -34, v), z, r * (1 - v));
        }
      },
    );
    final to = switch (n) {
      1 => const [Offset(0, -24)],
      2 => const [Offset(-94, -24), Offset(94, -24)],
      3 => const [Offset(-94, -118), Offset(94, -118), Offset(0, 70)],
      _ => const [Offset(-94, -118), Offset(94, -118), Offset(-94, 70), Offset(94, 70)],
    };
    for (var i = 0; i < n; i++) {
      final q = when(i);
      if (q < .2) continue;
      final v = _spring((q - .2) / .8);
      _card(g, i, cx + to[i].dx * v, cy + _mix(-40, to[i].dy, v), _mix(66, n == 1 ? 250 : 172, v), (1 - v) * (i.isOdd ? .6 : -.6));
    }
    final d = _out((t - 2.75) / .4);
    _text(g, title, _mix(184, 172, d), 34, Colors.white, d);
    _text(g, 'Locked on $date', _mix(746, 736, d), 18, const Color(0xFFA39385), d, FontWeight.w500);
  }

  void _text(Canvas g, String s, double y, double size, Color c, double o, [FontWeight w = FontWeight.w600]) {
    if (o <= 0 || s.isEmpty) return;
    final p = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: 'Geist', fontSize: size, height: 1.2, fontWeight: w, letterSpacing: size * (size > 20 ? -.03 : -.01), color: c.withOpacity(_cl(o)))),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: 480);
    p.paint(g, Offset(270 - p.width / 2, y - p.height / 2));
    p.dispose();
  }

  void _card(Canvas g, int i, double x, double y, double s, double turn, [double o = 1]) {
    final p = pieces[i], img = images[i];
    g.save();
    g.translate(x, y);
    g.rotate(turn);
    final box = Rect.fromCenter(center: Offset.zero, width: s, height: s);
    final shape = RRect.fromRectAndRadius(box, Radius.circular(s * .16));
    if (o < 1) g.saveLayer(box.inflate(s * .5), Paint()..color = Colors.black.withOpacity(_cl(o)));
    g.drawRRect(
        shape.shift(Offset(0, s * .12)),
        Paint()
          ..color = const Color(0x80000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s * .13));
    g.drawRRect(shape, Paint()..color = p.kind == 'note' ? const Color(0xFFFFFBF5) : const Color(0xFF7A2E22));
    if (img != null) {
      final side = min(img.width, img.height).toDouble();
      final src = Rect.fromLTWH((img.width - side) / 2, (img.height - side) * .3, side, side);
      g.save();
      g.clipRRect(shape);
      g.drawImageRect(img, src, box, Paint()..filterQuality = FilterQuality.medium);
      g.restore();
    } else {
      final icon = switch (p.kind) { 'video' => Icons.play_arrow_rounded, 'voice' => Icons.mic_rounded, _ => Icons.photo_rounded };
      final note = p.kind == 'note';
      final tp = TextPainter(
        text: note
            ? TextSpan(text: p.text, style: TextStyle(fontFamily: 'Geist', fontSize: s * .115, height: 1.3, fontWeight: FontWeight.w600, color: const Color(0xFF2A211C)))
            : TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontFamily: icon.fontFamily, fontSize: s * .46, height: 1, color: Colors.white)),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: note ? 5 : 1,
        ellipsis: note ? '…' : null,
      )..layout(maxWidth: s * .84);
      tp.paint(g, Offset(-tp.width / 2, -tp.height / 2));
      tp.dispose();
    }
    g.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x38FFFFFF));
    if (o < 1) g.restore();
    g.restore();
  }

  /// [frost]: 0 clear glass, 1 metal. [gap]: how far the cap is lifted. [ring]: how much of the seam is lit.
  void _capsule(Canvas g, {required double x, required double y, required double s, required double o, double gap = 0, double frost = 0, double ring = 0, double light = 0, double shake = 0, required VoidCallback inside}) {
    if (o <= 0) return;
    final white = Colors.white, stroke = Paint()..style = PaintingStyle.stroke;
    Color lit(double a) => _glow.withOpacity(_cl(a));
    g.save();
    g.translate(x + shake, y);
    g.scale(s);
    if (o < 1) g.saveLayer(const Rect.fromLTRB(-300, -440, 300, 300), Paint()..color = Colors.black.withOpacity(_cl(o)));
    // Light on the floor.
    g.save();
    g.translate(0, _h + 34);
    g.scale(1, .28);
    _spot(g, Offset.zero, 150, [lit(.10 + .32 * max(light, ring)), lit(0)]);
    g.restore();
    if (light > 0) _spot(g, const Offset(0, -10), 260, [const Color(0xFFFFD9B8).withOpacity(.75 * light), lit(.42 * light), lit(0)], const [0, .25, 1]);
    // The cup: back of the rim, what is inside, the glass in front.
    g.drawOval(_rim, Paint()..color = const Color(0xE61C1613));
    g.drawPath(
        _cup,
        Paint()
          ..shader = const LinearGradient(colors: [Color(0x33FFFFFF), Color(0x0DFFFFFF), Color(0x08FFFFFF), Color(0x0FFFFFFF), Color(0x38FFFFFF)], stops: [0, .1, .5, .9, 1]).createShader(const Rect.fromLTRB(-_r, 0, _r, _h)));
    g.drawArc(_rim, pi, pi, false, stroke..strokeWidth = 2..color = white.withOpacity(.5));
    if (frost < 1) {
      g.save();
      g.clipPath(_hollow);
      inside();
      g.restore();
    }
    if (light > 0) g.drawPath(_cup, _down(-_e, _h, [const Color(0xFFFFC79A).withOpacity(.55 * light), lit(0)]));
    if (frost > 0) {
      g.saveLayer(const Rect.fromLTRB(-_r, -_e, _r, _h), Paint()..color = Colors.black.withOpacity(frost));
      g.drawPath(_cup, Paint()..shader = _metal);
      g.clipPath(_cup);
      g.drawRect(const Rect.fromLTRB(-_r, _h - 90, _r, _h), _down(_h - 90, _h, const [Color(0x003C1208), Color(0x993C1208)]));
      g.restore();
    }
    g.save();
    g.clipPath(_cup);
    void shine(double x, double top, double w, double h, double a) => g.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, top, w, h), Radius.circular(w / 2)),
        Paint()
          ..color = white.withOpacity(a * (1 - frost * .9))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    shine(-_r + 12, 24, 9, _h - 92, .5);
    shine(_r - 17, 30, 5, _h - 100, .22);
    g.restore();
    g.drawPath(_cup, stroke..strokeWidth = 1.4..color = white.withOpacity(.42 - .25 * frost));
    // The cap.
    g.save();
    g.translate(0, -gap);
    if (gap > 2) g.drawOval(_rim, Paint()..color = const Color(0xFF2A0E07));
    g.drawPath(_cap, Paint()..shader = _metal);
    g.save();
    g.clipPath(_cap);
    g.drawRect(const Rect.fromLTRB(-_r, -_h, _r, -_h + 100), _down(-_h, -_h + 100, const [Color(0x993C1208), Color(0x0DFFFFFF), Color(0x00FFFFFF)], const [0, .45, 1]));
    g.save();
    g.translate(-26, -_h + 27);
    g.rotate(-.45);
    g.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 54, height: 18),
        Paint()
          ..color = white.withOpacity(.4)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
    g.restore();
    if (light > 0 && gap > 0) g.drawRect(const Rect.fromLTRB(-_r, -95, _r, 25), _down(-90, 20, [lit(0), lit(.6 * light)]));
    g.restore();
    g.drawPath(_cap, stroke..strokeWidth = 1..color = white.withOpacity(.18));
    g.restore();
    // The seam: a thin line of light runs around it.
    if (gap < 1.5) {
      g.drawArc(_rim, 0, pi, false, stroke..strokeWidth = 5..color = const Color(0xFF2A0E07));
      if (ring > 0) {
        for (final (w, a, blur) in const [(7.0, .35, 11.0), (3.0, 1.0, 6.0), (1.4, 1.0, 0.0)]) {
          g.drawArc(
              _rim.deflate(.5),
              pi,
              -pi * ring,
              false,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeCap = StrokeCap.round
                ..strokeWidth = w
                ..color = w < 2 ? const Color(0xFFFFF1E3) : lit(a)
                ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.solid, blur) : null);
        }
        if (ring < 1) {
          final a = pi - pi * ring;
          _spot(g, Offset((_r - 1) * cos(a), _e * sin(a)), 34, [const Color(0xFFFFF5EA), lit(.8), lit(0)], const [0, .2, 1]);
        }
      }
    }
    if (o < 1) g.restore();
    g.restore();
  }

  @override
  bool shouldRepaint(covariant CapsulePainter old) => old.clock != clock || old.lock != lock;
}
