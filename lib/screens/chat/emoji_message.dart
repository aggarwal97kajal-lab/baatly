import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../data/app_state.dart';
import '../../data/emoji_motion.dart';

/// One to three emoji on their own: big, and each moves once. Tap to see it again.
/// Some pairs, and the same one twice or three times, play together.
class EmojiMessage extends StatefulWidget {
  final String id, text;

  /// Just sent or received: a pair plays by itself. Older ones wait for a tap.
  final bool fresh;

  /// Messages are being selected: taps are for that.
  final bool still;
  const EmojiMessage({super.key, required this.id, required this.text, this.fresh = false, this.still = false});

  static double sizeFor(int n) => switch (n) { 1 => 112, 2 => 84, _ => 68 };

  /// What has moved since BAATLY was opened, so scrolling doesn't set everything off again.
  static final _seen = <String>{};
  @visibleForTesting
  static void forget() => _seen.clear();

  @override
  State<EmojiMessage> createState() => EmojiMessageState();
}

class EmojiMessageState extends State<EmojiMessage> with TickerProviderStateMixin {
  late List<String> _e = EmojiMotion.split(widget.text);
  late List<AnimationController> _each;
  late final AnimationController _both = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));
  late List<LottieComposition?> _comps;
  EmojiCombo? _combo;
  bool _calm = false, _started = false;
  int _turn = 0;

  @visibleForTesting
  bool get playing => _both.isAnimating || _each.any((c) => c.isAnimating);
  @visibleForTesting
  bool get playingTogether => _both.isAnimating;
  @visibleForTesting
  void playNow() => _tap(0);

  @override
  void initState() {
    super.initState();
    _set();
  }

  void _set() {
    _combo = EmojiCombo.of(_e);
    _comps = List.filled(_e.length, null);
    _each = [for (final _ in _e) AnimationController(vsync: this, duration: const Duration(milliseconds: 900))];
    _load(++_turn);
  }

  @override
  void didUpdateWidget(EmojiMessage old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    for (final c in _each) {
      c.dispose();
    }
    _both.reset();
    _e = EmojiMotion.split(widget.text);
    _started = false;
    _set();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _calm = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    for (final c in _each) {
      c.dispose();
    }
    _both.dispose();
    super.dispose();
  }

  bool get _on => AppState.instance.movingEmoji && !_calm;

  Future<void> _load(int turn) async {
    if (!AppState.instance.movingEmoji) return;
    final got = await Future.wait([for (final e in _e) EmojiMotion.of(e)]);
    if (!mounted || turn != _turn) return;
    setState(() {
      _comps = got;
      for (var i = 0; i < got.length; i++) {
        if (got[i] == null) continue;
        _each[i].duration = got[i]!.duration;
        _rest(i);
      }
    });
    if (_started || !_on || !EmojiMessage._seen.add(widget.id)) return;
    _started = true;
    if (_combo != null && widget.fresh) {
      _together();
    } else {
      for (var i = 0; i < _each.length; i++) {
        _play(i);
      }
    }
  }

  void _rest(int i) => _each[i].value = _comps[i] == null ? 0 : EmojiMotion.restOf(_e[i]);

  void _play(int i) => _each[i].forward(from: 0).whenCompleteOrCancel(() {
        // Back to how it looks at rest.
        if (mounted && i < _each.length && !_each[i].isAnimating) _rest(i);
      });

  void _together() {
    for (var i = 0; i < _each.length; i++) {
      _play(i);
    }
    _both.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted && !_both.isAnimating) _both.value = 0;
    });
  }

  void _tap(int i) {
    if (!_on) return;
    // Turned on after this message was drawn.
    if (_comps.every((c) => c == null)) _load(_turn);
    _combo != null ? _together() : _play(i);
  }

  Widget _one(int i, double size) {
    final comp = _on ? _comps[i] : null;
    final Widget pic = comp != null
        ? Lottie(composition: comp, controller: _each[i], width: size, height: size, fit: BoxFit.contain)
        // No drawing of its own: the picture gives a little jump.
        : AnimatedBuilder(
            animation: _each[i],
            builder: (_, child) => Transform.scale(scale: 1 + 0.2 * math.sin(_each[i].value * math.pi * 3) * (1 - _each[i].value), child: child),
            child: SizedBox.square(dimension: size, child: FittedBox(child: Text(_e[i], textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 56, height: 1.15)))),
          );
    return Semantics(label: _e[i], excludeSemantics: true, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.still || !_on ? null : () => _tap(i), child: pic));
  }

  @override
  Widget build(BuildContext context) {
    final n = _e.length, size = EmojiMessage.sizeFor(n), gap = n > 1 ? 4.0 : 0.0;
    final w = n * size + (n - 1) * gap;
    final all = SizedBox(
      width: w,
      height: size,
      child: _combo == null
          ? Row(children: [for (var i = 0; i < n; i++) ...[if (i > 0) SizedBox(width: gap), _one(i, size)]])
          : AnimatedBuilder(
              animation: _both,
              builder: (_, __) => CustomPaint(
                foregroundPainter: _both.value == 0 ? null : _Bits(_combo!, _both.value, widget.id.hashCode),
                child: Stack(clipBehavior: Clip.none, children: [
                  for (final i in _order(n))
                    Positioned(
                      left: i * (size + gap),
                      top: 0,
                      child: _move(i, n, size, gap, _one(i, size)),
                    ),
                ]),
              ),
            ),
    );
    return RepaintBoundary(child: Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: all));
  }

  /// The one that moves is drawn on top.
  Iterable<int> _order(int n) => EmojiCombo.firstMoves(_e) ? List.generate(n, (i) => n - 1 - i) : List.generate(n, (i) => i);

  Widget _move(int i, int n, double size, double gap, Widget child) {
    final t = _both.value;
    if (t == 0) return child;
    final step = size + gap, mid = (n - 1) / 2;
    final home = Curves.easeInOutCubic.transform(((t - 0.8) / 0.2).clamp(0.0, 1.0));
    var dx = 0.0, dy = 0.0, scale = 1.0, turn = 0.0;
    switch (_combo!.style) {
      case ComboStyle.burst || ComboStyle.rise || ComboStyle.rain:
        // A step back, then together, and they stay close until it is over.
        final back = Curves.easeOut.transform((t / 0.1).clamp(0.0, 1.0)), hit = Curves.easeInBack.transform(((t - 0.1) / 0.14).clamp(0.0, 1.0));
        dx = (i - mid) * (step * 0.14 * back - step * 0.42 * hit) * (1 - home);
        final after = ((t - 0.24) / 0.3).clamp(0.0, 1.0);
        final bump = t > 0.24 ? math.sin(after * math.pi * 3) * (1 - after) : 0.0;
        scale = 1 + 0.26 * bump;
        turn = (i - mid) * 0.35 * bump;
        if (_combo!.style == ComboStyle.rise) dy = -6 * math.sin(t * math.pi * 5) * (1 - home) * (t > 0.24 ? 1 : 0);
      case ComboStyle.orbit:
        final moves = EmojiCombo.firstMoves(_e) ? i == 0 : i == n - 1;
        final in0 = Curves.easeInOut.transform((t / 0.14).clamp(0.0, 1.0)) * (1 - home);
        final centre = (mid - i) * step * in0;
        if (!moves) {
          dx = centre;
          scale = 1 + 0.1 * in0;
        } else {
          final a = (t - 0.14) / 0.66 * math.pi * 4 + (i < mid ? math.pi : 0);
          dx = centre + math.cos(a) * step * 0.82 * in0;
          dy = math.sin(a) * size * 0.34 * in0;
          // Smaller when it is behind.
          scale = 1 + (-0.42 + 0.2 * math.sin(a)) * in0;
        }
      case ComboStyle.fly:
        final moves = EmojiCombo.firstMoves(_e) ? i == 0 : i == n - 1;
        final dir = i < mid ? 1.0 : -1.0;
        final go = Curves.easeInOutCubic.transform((t / 0.4).clamp(0.0, 1.0)), arrived = ((t - 0.4) / 0.25).clamp(0.0, 1.0);
        if (moves) {
          dx = dir * step * 0.7 * go * (1 - home);
          dy = -math.sin(go * math.pi) * size * 0.5;
          scale = 1 - 0.35 * go * (1 - home);
          turn = dir * 0.35 * math.sin(go * math.pi);
        } else if (t > 0.4) {
          scale = 1 + 0.25 * math.sin(arrived * math.pi * 2) * (1 - arrived);
        }
    }
    return Transform(alignment: Alignment.center, transform: Matrix4.identity()..translate(dx, dy)..rotateZ(turn)..scale(scale), child: child);
  }
}

/// What flies around a pair.
class _Bits extends CustomPainter {
  final EmojiCombo combo;
  final double t;
  final int seed;
  _Bits(this.combo, this.t, this.seed);

  static final _drawn = <String, TextPainter>{};
  static TextPainter _glyph(String e) {
    if (_drawn.length > 60) _drawn.clear();
    return _drawn[e] ??= TextPainter(text: TextSpan(text: e, style: const TextStyle(fontSize: 26)), textDirection: TextDirection.ltr)..layout();
  }

  @override
  void paint(Canvas canvas, Size s) {
    final r = math.Random(seed), c = s.center(Offset.zero);
    final n = switch (combo.style) { ComboStyle.burst => 16, ComboStyle.rise => 13, ComboStyle.rain => 16, ComboStyle.orbit => 7, ComboStyle.fly => 10 };
    final from = combo.style == ComboStyle.fly ? 0.4 : 0.22;
    for (var i = 0; i < n; i++) {
      final a = r.nextDouble(), b = r.nextDouble(), d = r.nextDouble(), bit = combo.bits[i % combo.bits.length];
      final late = combo.style == ComboStyle.burst || combo.style == ComboStyle.fly ? a * 0.04 : a * 0.32;
      final p = ((t - from - late) / (0.96 - from - 0.32)).clamp(0.0, 1.0);
      if (p <= 0 || p >= 1) continue;
      final Offset o;
      switch (combo.style) {
        case ComboStyle.burst || ComboStyle.fly:
          final way = i / n * math.pi * 2 + b, far = s.width * (0.38 + 0.34 * d) * Curves.easeOutCubic.transform(p);
          o = c + Offset(math.cos(way) * far, math.sin(way) * far * 0.8 + 46 * p * p);
        case ComboStyle.rise:
          o = Offset(s.width * (0.08 + 0.84 * b) + math.sin(p * 6 + i) * 9, s.height * 0.75 - p * (s.height * 1.25 + 30 * d));
        case ComboStyle.rain:
          o = Offset(s.width * (-0.04 + 1.08 * b) + math.sin(p * 4 + i) * 6, -s.height * 0.42 + p * s.height * 1.65);
        case ComboStyle.orbit:
          final way = i / n * math.pi * 2 + p * 2;
          o = c + Offset(math.cos(way) * s.width * 0.56, math.sin(way) * s.height * 0.62);
      }
      // Grows and shrinks away: a colour emoji can't be faded cheaply.
      final k = (0.5 + 0.55 * d) * math.min(1.0, math.min(p * 6, (1 - p) * 3.2));
      final g = _glyph(bit);
      canvas
        ..save()
        ..translate(o.dx, o.dy)
        ..rotate((b - 0.5) * 1.6 * (combo.style == ComboStyle.rain ? 1 : p * 2))
        ..scale(k);
      g.paint(canvas, Offset(-g.width / 2, -g.height / 2));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Bits old) => old.t != t || old.combo != combo;
}
