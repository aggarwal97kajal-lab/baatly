import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Deleted things fall apart into dust, from left to right, and what is around them closes the gap.
///
/// Wrap what can be deleted in [Dustable]. When it is deleted, [burst] takes a picture of it and
/// lets that fall apart on top of the app; put [DustSettle] where it was.
class Dust {
  Dust._();

  static final _here = <String, List<_DustableState>>{};
  static final _left = <String, Size>{};
  static int _running = 0;

  /// When the gap has closed and the thing itself may go.
  static const gone = Duration(milliseconds: 1000);

  /// False: not on screen, or the phone is set to no animations. Then just remove it.
  static bool burst(String id) {
    final s = _here[id]?.lastOrNull;
    if (s == null || !s.mounted) return false;
    try {
      final c = s.context;
      final media = MediaQuery.of(c);
      if (media.disableAnimations || ModalRoute.of(c)?.isCurrent == false) return false;
      final box = c.findRenderObject();
      final over = Overlay.maybeOf(c, rootOverlay: true);
      if (box is! RenderRepaintBoundary || !box.attached || !box.hasSize || box.size.isEmpty || over == null) return false;
      final at = box.localToGlobal(Offset.zero);
      if (at.dy > media.size.height || at.dy + box.size.height < 0) return false;
      final image = box.toImageSync(pixelRatio: media.devicePixelRatio);
      _left[id] = box.size;
      Timer(const Duration(seconds: 2), () => _left.remove(id));
      _running++;
      late final OverlayEntry e;
      e = OverlayEntry(
        builder: (_) => _DustLayer(
          image: image,
          at: at,
          size: box.size,
          grains: 20000 ~/ _running,
          onDone: () {
            _running--;
            e.remove();
            image.dispose();
          },
        ),
      );
      over.insert(e);
      return true;
    } catch (_) {
      return false; // never in the way of deleting
    }
  }
}

/// Something that can be deleted.
class Dustable extends StatefulWidget {
  final String id;
  final Widget child;
  const Dustable({super.key, required this.id, required this.child});
  @override
  State<Dustable> createState() => _DustableState();
}

class _DustableState extends State<Dustable> {
  @override
  void initState() {
    super.initState();
    (Dust._here[widget.id] ??= []).add(this);
  }

  @override
  void didUpdateWidget(Dustable old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) return;
    _forget(old.id);
    (Dust._here[widget.id] ??= []).add(this);
  }

  void _forget(String id) {
    final l = Dust._here[id]?..remove(this);
    if (l != null && l.isEmpty) Dust._here.remove(id);
  }

  @override
  void dispose() {
    _forget(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: widget.child);
}

/// Where it was: stays as tall as it was while the dust flies, then closes, or shows what is there instead.
class DustSettle extends StatefulWidget {
  final String id;
  final Widget? child;
  const DustSettle({super.key, required this.id, this.child});
  @override
  State<DustSettle> createState() => _DustSettleState();
}

class _DustSettleState extends State<DustSettle> {
  Size? _was;
  Timer? _t;
  late final bool _fresh;

  @override
  void initState() {
    super.initState();
    _was = Dust._left[widget.id];
    _fresh = _was != null;
    if (_fresh) _t = Timer(const Duration(milliseconds: 480), () => mounted ? setState(() => _was = null) : null);
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.child ?? const SizedBox(width: 1);
    if (!_fresh) return now;
    return AnimatedSize(
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: _was != null
          ? SizedBox(width: _was!.width, height: _was!.height)
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 420),
              builder: (_, v, c) => Opacity(opacity: v, child: c),
              child: now,
            ),
    );
  }
}

class _DustLayer extends StatefulWidget {
  final ui.Image image;
  final Offset at;
  final Size size;
  final int grains;
  final VoidCallback onDone;
  const _DustLayer({required this.image, required this.at, required this.size, required this.grains, required this.onDone});
  @override
  State<_DustLayer> createState() => _DustLayerState();
}

class _DustLayerState extends State<_DustLayer> with SingleTickerProviderStateMixin {
  static const _long = 1900; // ms
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: _long))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDone());
    })
    ..forward();
  late final _Grains _g = _Grains(widget.image, widget.size, widget.grains);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _DustPainter(_g, widget.at, _c)))),
      );
}

/// The picture cut into small squares, each with its own way to go.
class _Grains {
  final ui.Image image;
  late final int n;
  late final double _px; // one screen point in picture pixels
  late final Float32List rects, spots, at;
  late final Int32List tint;

  _Grains(this.image, Size size, int most) {
    final step = max(1.6, sqrt(size.width * size.height / max(400, most)));
    final across = (size.width / step).ceil(), down = (size.height / step).ceil();
    n = across * down;
    _px = image.width / size.width;
    rects = Float32List(n * 4);
    at = Float32List(n * 4);
    tint = Int32List(n);
    spots = Float32List(n * 7); // x, y, starts, vx, vy, lives, grows
    final r = Random();
    var i = 0;
    for (var y = 0; y < down; y++) {
      for (var x = 0; x < across; x++, i++) {
        final l = x * step, t = y * step;
        rects[i * 4] = l * _px;
        rects[i * 4 + 1] = t * _px;
        rects[i * 4 + 2] = min((l + step) * _px, image.width.toDouble());
        rects[i * 4 + 3] = min((t + step) * _px, image.height.toDouble());
        final a = r.nextDouble() * 2 * pi, v = 14 + r.nextDouble() * 62;
        spots
          ..[i * 7] = l
          ..[i * 7 + 1] = t
          ..[i * 7 + 2] = x / across * 0.6 + r.nextDouble() * 0.12
          ..[i * 7 + 3] = cos(a) * v + 16
          ..[i * 7 + 4] = sin(a) * v - 30
          ..[i * 7 + 5] = 0.55 + r.nextDouble() * 0.6
          ..[i * 7 + 6] = 0.8 + r.nextDouble() * 0.6;
      }
    }
  }

  void move(double t) {
    final one = 1 / _px;
    for (var i = 0; i < n; i++) {
      final s = i * 7, q = t - spots[s + 2];
      if (q <= 0) {
        at[i * 4] = one;
        at[i * 4 + 2] = spots[s];
        at[i * 4 + 3] = spots[s + 1];
        tint[i] = 0xFFFFFFFF;
        continue;
      }
      final l = q / spots[s + 5];
      if (l >= 1) {
        at[i * 4] = 0;
        tint[i] = 0x00FFFFFF;
        continue;
      }
      at[i * 4] = one * spots[s + 6] * (1 - l * 0.45);
      at[i * 4 + 2] = spots[s] + spots[s + 3] * q;
      at[i * 4 + 3] = spots[s + 1] + spots[s + 4] * q + sin(q * 6 + spots[s]) * 2 * q;
      tint[i] = (((1 - l * l) * 255).round() << 24) | 0xFFFFFF;
    }
  }
}

class _DustPainter extends CustomPainter {
  final _Grains g;
  final Offset at;
  final Animation<double> c;
  _DustPainter(this.g, this.at, this.c) : super(repaint: c);

  @override
  void paint(Canvas canvas, Size size) {
    if (c.isCompleted) return;
    g.move(c.value * _DustLayerState._long / 1000);
    canvas.translate(at.dx, at.dy);
    canvas.drawRawAtlas(g.image, g.at, g.rects, g.tint, BlendMode.modulate, null, Paint()..filterQuality = FilterQuality.none);
  }

  @override
  bool shouldRepaint(_DustPainter old) => old.g != g;
}
