import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

/// The emoji of a call: a tap sends one, and it rises on everyone's screen.
const callEmoji = ['👍', '❤️', '😂', '😮', '👏', '🎉'];

class ReactionBar extends StatelessWidget {
  final ValueChanged<String> onPick;
  const ReactionBar({super.key, required this.onPick});
  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFFFBF6EF),
        borderRadius: BorderRadius.circular(32),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final e in callEmoji)
                InkResponse(
                  onTap: () => onPick(e),
                  radius: 26,
                  child: Semantics(button: true, label: 'Send $e', excludeSemantics: true, child: SizedBox(width: 50, height: 50, child: Center(child: Text(e, style: const TextStyle(fontSize: 28))))),
                ),
            ]),
          ),
        ),
      );
}

/// Emoji from [of] rise here, over whatever is below.
class FlyingEmoji extends StatefulWidget {
  final Stream<(String, String)> stream;
  /// Only from this person. Null: from everyone.
  final String? of;
  final double size;
  const FlyingEmoji({super.key, required this.stream, this.of, this.size = 38});
  @override
  State<FlyingEmoji> createState() => _FlyingEmojiState();
}

class _FlyingEmojiState extends State<FlyingEmoji> with TickerProviderStateMixin {
  final _rnd = Random();
  final _up = <(AnimationController, String, double)>[];
  StreamSubscription<(String, String)>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen((x) {
      if (widget.of != null && x.$1 != widget.of) return;
      if (_up.length > 12) return;
      final c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
      final one = (c, x.$2, 0.25 + _rnd.nextDouble() * 0.5);
      c.addStatusListener((s) {
        if (s != AnimationStatus.completed) return;
        if (mounted) setState(() => _up.remove(one));
        c.dispose();
      });
      setState(() => _up.add(one));
      c.forward();
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    for (final (c, _, _) in _up) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: LayoutBuilder(
          builder: (_, box) => Stack(clipBehavior: Clip.hardEdge, children: [
            for (final (c, e, x) in _up)
              AnimatedBuilder(
                key: ObjectKey(c),
                animation: c,
                builder: (_, child) {
                  final t = c.value;
                  return Positioned(
                    left: x * (box.maxWidth - widget.size) + sin(t * 9) * 8,
                    bottom: 8 + t * box.maxHeight * 0.7,
                    child: Opacity(opacity: t > 0.7 ? (1 - t) / 0.3 : 1, child: Transform.scale(scale: t < 0.12 ? t / 0.12 : 1, child: child)),
                  );
                },
                child: Text(e, style: TextStyle(fontSize: widget.size)),
              ),
          ]),
        ),
      );
}
