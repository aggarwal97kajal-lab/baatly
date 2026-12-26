import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Waits until typing pauses, so a search runs once per word instead of once per letter.
class Debouncer {
  final Duration delay;
  Timer? _t;
  Debouncer([this.delay = const Duration(milliseconds: 250)]);
  void call(void Function() run) {
    _t?.cancel();
    _t = Timer(delay, run);
  }

  void cancel() => _t?.cancel();
}

/// Width of something inside a chat: a share of the screen, but on tablets and
/// sideways phones not wider than it would be on a large phone.
double chatWidth(BuildContext context, double share) {
  final w = MediaQuery.sizeOf(context).width;
  return (w > 520 ? 520 : w) * share;
}

/// Nothing here: says why, and what to do about it.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? hint;
  final String? action;
  final VoidCallback? onAction;
  const EmptyState({super.key, required this.icon, required this.title, this.hint, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 44, color: context.primary),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: bc.text)),
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(hint!, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
            ],
            if (action != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 22)),
                onPressed: onAction,
                child: Text(action!),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Grey shapes where a list is about to appear, in the same places, so nothing jumps.
class SkeletonList extends StatefulWidget {
  final int count;
  /// Inside another scrolling list.
  final bool nested;
  const SkeletonList({super.key, this.count = 9, this.nested = false});
  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _c.value = 1 : _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.bc.raised;
    Widget bar(double share, double h) => FractionallySizedBox(
          widthFactor: share,
          child: Container(height: h, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(h / 2))),
        );
    return Semantics(
      label: 'Loading',
      child: FadeTransition(
        opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
        child: ListView.builder(
          shrinkWrap: widget.nested,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: widget.count,
          itemExtent: 72,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              CircleAvatar(radius: 23, backgroundColor: color),
              const SizedBox(width: 16),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  bar(const [0.5, 0.36, 0.6, 0.44][i % 4], 13),
                  const SizedBox(height: 9),
                  bar(const [0.8, 0.62, 0.9, 0.7][i % 4], 10),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
