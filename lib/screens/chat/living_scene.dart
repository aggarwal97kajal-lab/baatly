import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/living.dart';
import '../../theme/app_theme.dart';

/// The scene over the chat. It goes by itself; a touch goes through to the chat and ends it.
class LivingScene extends StatefulWidget {
  final Living scene;
  final VoidCallback onDone;
  const LivingScene({super.key, required this.scene, required this.onDone});

  static const _needs = <Living, List<String>>{
    Living.miss: ['ba', 'ly', 'heart'],
    Living.night: ['pb', 'pl', 'moon'],
    Living.congrats: ['ba', 'ly'],
    Living.sorry: ['bs', 'flowers', 'heart'],
    Living.love: ['ba', 'ly', 'heart'],
    Living.birthday: ['ba', 'ly', 'cake', 'cut', 'slice', 'knife'],
    Living.chai: ['ba', 'ly', 'tray', 'cup'],
  };

  @override
  State<LivingScene> createState() => _LivingSceneState();
}

class _LivingSceneState extends State<LivingScene> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: widget.scene.ms));
  Map<String, ui.Image>? _img;

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onDone();
    });
    _load();
  }

  Future<void> _load() async {
    final out = <String, ui.Image>{};
    try {
      for (final n in LivingScene._needs[widget.scene]!) {
        final b = await rootBundle.load('assets/living/$n.webp');
        out[n] = (await (await ui.instantiateImageCodec(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes))).getNextFrame()).image;
      }
    } catch (_) {
      if (mounted) widget.onDone();
      return;
    }
    if (!mounted) {
      for (final i in out.values) {
        i.dispose();
      }
      return;
    }
    setState(() => _img = out);
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    for (final i in _img?.values ?? const <ui.Image>[]) {
      i.dispose();
    }
    super.dispose();
  }

  void _end() {
    // Fades out from here instead of vanishing.
    if (_c.isAnimating && _c.value < 0.88) _c.forward(from: 0.9);
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _end(),
          child: _img == null ? const SizedBox.expand() : RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: LivingPainter(widget.scene, _img!, _c, context.bc.bg))),
        ),
      );
}

/// Drawn on a stage 390 wide whose ground is y = 0; x = 195 is the middle.
class LivingPainter extends CustomPainter {
  final Living scene;
  final Map<String, ui.Image> img;
  final Animation<double> at;
  final Color paper;
  LivingPainter(this.scene, this.img, this.at, this.paper) : super(repaint: at);

  static double _cl(double x) => x.clamp(0.0, 1.0);
  static double _out(double x) => 1 - pow(1 - _cl(x), 3).toDouble();
  static const _colors = [Color(0xFFE4573D), Color(0xFFF2B33D), Color(0xFF3E8E68), Color(0xFF3B7EA6), Color(0xFF8A5BB5), Color(0xFFEC7FA0)];

  late Canvas _c;
  late double _t;

  void _pic(String n, Rect to, {double o = 1, double r = 0, Offset? about}) {
    final i = img[n];
    if (i == null || o <= 0) return;
    final p = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(0, 0, 0, _cl(o));
    if (r == 0) {
      _c.drawImageRect(i, Offset.zero & Size(i.width.toDouble(), i.height.toDouble()), to, p);
      return;
    }
    final a = about ?? to.center;
    _c.save();
    _c.translate(a.dx, a.dy);
    _c.rotate(r * pi / 180);
    _c.drawImageRect(i, Offset.zero & Size(i.width.toDouble(), i.height.toDouble()), to.shift(-a), p);
    _c.restore();
  }

  /// Someone standing at [x], [y]; [w] is the width of the body.
  void _who(String n, double x, double y, double w, {double hop = 0, double r = 0, double sx = 1}) {
    final i = img[n];
    if (i == null) return;
    final s = w / 0.49 / 960;
    final sheet = i.width > 900;
    final cx = sheet ? (n == 'pb' ? 259.0 : 684.0) : (n.startsWith('l') ? 254.0 : 259.0);
    _c.save();
    _c.translate(x, y + hop);
    _c.scale(sx, 1);
    _c.rotate(r * pi / 180);
    _c.drawImageRect(i, Offset.zero & Size(i.width.toDouble(), i.height.toDouble()), Rect.fromLTWH(-cx * s, -592 * s, i.width * s, i.height * s), Paint()..filterQuality = FilterQuality.medium);
    _c.restore();
  }

  void _shadow(double x, double y, double w, [double o = 0.16]) =>
      _c.drawOval(Rect.fromCenter(center: Offset(x, y), width: w, height: 13), Paint()
        ..color = Color.fromRGBO(20, 14, 10, o)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));

  void _heart(double x, double y, double s, [double o = 1, double r = 0]) => _pic('heart', Rect.fromCenter(center: Offset(x, y), width: s * 1.29, height: s * 1.29), o: o, r: r);

  double _hop(double a, [double s = 1]) => -sin(_t * 9 + a).abs() * 7 * s;
  double _sway(double a, [double s = 1]) => sin(_t * 9 + a) * 5 * s;

  void _confetti(double t, double top, double span, [int n = 70]) {
    for (var i = 0; i < n; i++) {
      final q = t - (i * 31 % 100) / 100 * 1.1;
      if (q < 0) continue;
      final y = top - 20 + (170 + i * 53 % 130) * q + 26 * q * q;
      if (y > top + span) continue;
      _c.save();
      _c.translate(-5 + (i * 61 % 100) * 4.0 + sin(q * 3 + i) * 16, y);
      _c.rotate((q * 200 + i * 40) * pi / 180);
      _c.scale(1, cos(q * 7 + i));
      _c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 7.0 + i % 4, height: 11.0 + i % 5), const Radius.circular(2)), Paint()..color = _colors[i % 6]);
      _c.restore();
    }
  }

  void _burst(double t, double x, double y, Color c, [double size = 95]) {
    if (t < -0.5 || t > 1.7) return;
    if (t < 0) {
      _c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y - t / 0.5 * 430, 4, 16), const Radius.circular(2)), Paint()..color = c);
      return;
    }
    final k = _out(t / 1.1), o = 1 - _cl((t - 0.8) / 0.8);
    for (var r = 1; r <= 2; r++) {
      for (var i = 0; i < 16; i++) {
        final a = i / 16 * 2 * pi + r * 0.2, d = size * k * (r == 1 ? 1 : 0.6);
        final p = Offset(x + cos(a) * d, y + sin(a) * d + 34 * t * t);
        _c.drawCircle(p, r == 1 ? 7 : 5, Paint()..color = c.withOpacity(0.22 * o));
        _c.drawCircle(p, r == 1 ? 3.5 : 2.5, Paint()..color = (r == 1 ? c : const Color(0xFFFFE6A3)).withOpacity(o));
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    _c = canvas;
    final z = scene.ms / 1000;
    _t = at.value * z;
    final t = _t;
    final show = min(_cl(t / 0.35), _cl((z - t) / 0.45));
    if (show <= 0) return;
    // The last bubble stays free below the ground.
    final s = min(size.width / 390, size.height / 470);
    final ground = size.height - 88 * min(1.0, s);
    canvas.saveLayer(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, show));
    final (back, thick) = switch (scene) {
      Living.night => (const Color(0xFF121A36), 0.94),
      Living.congrats => (const Color(0xFF1C1430), 0.92),
      _ => (paper, 0.8),
    };
    final stop = _cl((size.height - 74) / size.height);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [back.withOpacity(thick), back.withOpacity(thick), back.withOpacity(0)], [0, max(0.0, stop - 0.02), min(1.0, stop + 0.03)]),
    );
    canvas.translate((size.width - 390 * s) / 2, ground);
    canvas.scale(s);
    final top = -ground / s;
    switch (scene) {
      case Living.miss:
        final p = _out((t - 0.3) / 2), met = t > 2.1, w = met ? 0.0 : 1.0;
        final a = -90 + p * 212, b = 480 - p * 212;
        _shadow(a, 0, 120);
        _shadow(b, 0, 120);
        _who('ba', a, 0, 150, hop: _hop(0, w), r: _sway(0, w));
        _who('ly', b, 0, 146, hop: _hop(1.4, w), r: _sway(1.4, w));
        if (met) {
          for (var i = 0; i < 7; i++) {
            final q = (t - 2.1 - i * 0.28) / 1.9;
            if (q > 0 && q < 1) _heart(195 + sin(i * 2.3 + q * 4) * 44, -170 - q * 190, 20.0 + i % 3 * 11, sin(q * pi), sin(i + q * 5) * 14);
          }
        }
      case Living.night:
        for (var i = 0; i < 46; i++) {
          _c.drawCircle(Offset(i * 83 % 390 + 0.0, top + 14 + i * 57 % 360), 0.8 + i % 3 * 0.45, Paint()..color = Colors.white.withOpacity(0.35 + 0.5 * sin(t * 1.7 + i).abs()));
        }
        final up = max(top + 30, -420.0);
        _pic('moon', Rect.fromLTWH(188, up + 150 * (1 - _out((t - 0.2) / 1.3)), 192, 192));
        _shadow(195, 4, 290, 0.5);
        final br = sin(t * 1.6) * 1.1, br2 = sin(t * 1.6 + 0.5) * 1.1;
        _who('pb', 35 + 86.4, 0, 157, hop: br, r: br * 0.5);
        _who('pl', 35 + 228, 0, 157, hop: br2, r: -br2 * 0.5);
        for (var i = 0; i < 3; i++) {
          final q = (t * 0.42 + i / 3) % 1;
          final tp = TextPainter(
            text: TextSpan(text: 'z', style: TextStyle(fontFamily: 'Geist', fontWeight: FontWeight.w600, fontSize: 17 + q * 26, color: Colors.white.withOpacity(sin(q * pi)))),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(_c, Offset(212 + q * 34, -196 - q * 92));
          tp.dispose();
        }
      case Living.congrats:
        final h = max(top + 90, -480.0);
        _burst(t - 0.7, 110, h + 60, const Color(0xFFF2B33D));
        _burst(t - 1.15, 280, h + 20, const Color(0xFFEC7FA0));
        _burst(t - 1.75, 190, h + 110, const Color(0xFF7FC2B4));
        _burst(t - 2.35, 90, h, const Color(0xFFFF8A63));
        _burst(t - 2.8, 300, h + 100, const Color(0xFFB79BE8));
        _who('ba', 120, 0, 132, hop: _hop(0, 2.6), r: _sway(0, 0.8));
        _who('ly', 272, 0, 128, hop: _hop(1.3, 2.6), r: _sway(1.3, 0.8));
        _confetti(t - 0.5, top, -top + 60);
      case Living.sorry:
        final x = -90 + _out((t - 0.3) / 1.7) * 220, w = t < 1.9 ? 1.0 : 0.0;
        final bow = t > 2.1 && t < 3 ? sin((t - 2.1) / 0.9 * pi) * 11 : 0.0, g = _out((t - 2.7) / 0.5);
        _shadow(x, 0, 140);
        _who('bs', x, 0, 168, hop: _hop(0, w), r: _sway(0, w) + bow);
        final f = Rect.fromLTWH(x + 30 + g * 16 - 10, -160 - g * 8 + _hop(0, w), 112, 146);
        _pic('flowers', f, r: 14 + bow * 1.2 + g * 8, about: Offset(f.left + 56, f.top + 122));
        for (var i = 0; i < 3; i++) {
          final q = (t - 3 - i * 0.3) / 1.5;
          if (q > 0 && q < 1) _heart(252.0 + i * 22, -210 - q * 110, 18.0 + i * 5, sin(q * pi));
        }
      case Living.love:
        final p = _out((t - 0.2) / 0.9), g = _out((t - 1) / 0.35), sq = t > 1 ? 1 + 0.035 * sin((t - 1) * 6) * exp(-(t - 1) * 0.8) : 1.0;
        if (t > 1) {
          for (var i = 0; i < 12; i++) {
            final q = ((t - 1) * 0.45 + i / 12) % 1;
            _heart(195 + sin(i * 137.0) * 150, -60 - q * 340, 16.0 + i % 4 * 9, sin(q * pi) * g, sin(q * 6 + i) * 16);
          }
        }
        _shadow(195, 0, 270);
        _who('ly', 300 - p * 38, 0, 152, hop: _hop(1, 1 - g), r: -4 * g, sx: sq);
        _who('ba', 85 + p * 40, 0, 158, hop: _hop(0, 1 - g), r: 4 * g, sx: sq);
        if (t > 1.15) _heart(195, -228, 62 * _out((t - 1.15) / 0.3) * (1 + 0.07 * sin(t * 8)));
      case Living.birthday:
        final cut = (t - 2.5) / 0.6, c = _out(cut), glad = t > 2.6 ? 1.8 : 0.4;
        final down = t < 1.7 ? 0.0 : t < 2.5 ? _out((t - 1.7) / 0.8) : 1 - _out((t - 2.9) / 0.5);
        _who('ba', 86, -24, 122, hop: _hop(0, glad), r: _sway(0, 0.5));
        _who('ly', 306, -24, 118, hop: _hop(1.4, glad), r: _sway(1.4, 0.5));
        _shadow(195, 22, 200, 0.2);
        final box = const Rect.fromLTWH(88, -172, 210, 200);
        _pic(cut > 0 ? 'cut' : 'cake', box);
        if (cut <= 0) {
          for (final x in const [72.2, 95.0, 117.8]) {
            final f = 1 + 0.12 * sin(t * 17 + x);
            _c.drawOval(Rect.fromCenter(center: Offset(98 + x, -146.8), width: 9.5, height: 17 * f), Paint()..color = const Color(0xFFFFC24A));
            _c.drawOval(Rect.fromCenter(center: Offset(98 + x, -144), width: 5, height: 9), Paint()..color = const Color(0xFFFFF3C4));
          }
        } else {
          _pic('slice', box.shift(Offset(55 * c, 15 * c)));
        }
        if (t > 1.6 && t < 3.5) _pic('knife', Rect.fromLTWH(198, -272 + down * 96, 54, 170), o: min(min(1, (t - 1.6) * 5), (3.5 - t) * 5), r: 8);
        if (t > 2.7) _confetti(t - 2.7, top, -top + 60, 60);
      case Living.chai:
        final w = t < 2.1 ? 1.0 : 0.0, x = -110 + _out((t - 0.3) / 1.9) * 214, y = _hop(0, w * 0.7);
        _shadow(x, 0, 140);
        _who('ba', x, 0, 166, hop: y, r: _sway(0, w * 0.5));
        _pic('tray', Rect.fromLTWH(x + 22, -46 + y, 154, 34));
        for (final (dx, ph) in const [(42.0, 0.0), (104.0, 0.4)]) {
          // The glass itself starts 50 down its picture.
          _pic('cup', Rect.fromLTWH(x + dx - 9.1, -90 - 37.8 - 45.7 + 37.8 + y, 60.3, 109.6));
          for (var i = 0; i < 3; i++) {
            final p = (t * 0.7 + i * 0.33 + ph) % 1;
            final sx = x + dx + 12.6 + i * 8.4, sy = -94 - p * 18 + y;
            _c.drawPath(
              Path()
                ..moveTo(sx, sy)
                ..quadraticBezierTo(sx + 4.2, sy - 5, sx, sy - 10)
                ..quadraticBezierTo(sx - 4.2, sy - 15, sx, sy - 20),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.8
                ..strokeCap = StrokeCap.round
                ..color = const Color(0xFFA8968A).withOpacity(sin(p * pi) * 0.75),
            );
          }
        }
        if (t > 2.6) _who('ly', 510 - _out((t - 2.6) / 0.8) * 184, 0, 108, hop: _hop(1, t < 3.4 ? 1 : 0.3));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LivingPainter old) => old.img != img || old.paper != paper;
}
