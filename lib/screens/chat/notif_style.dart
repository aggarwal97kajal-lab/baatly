import 'dart:async';
import 'dart:math';

import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Baatu, Lyra or both, hopping a little.
class Hopping extends StatefulWidget {
  /// 'b', 'l' or 'd' (both).
  final String who;
  final double height;
  const Hopping({super.key, required this.who, this.height = 66});
  @override
  State<Hopping> createState() => _HoppingState();
}

class _HoppingState extends State<Hopping> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1250));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.of(context).disableAnimations ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.height;
    Widget one(String name, double phase, double turn) => AnimatedBuilder(
          animation: _c,
          builder: (_, child) {
            final a = (_c.value + phase) * 2 * pi;
            return Transform.translate(offset: Offset(0, -h * 0.05 * sin(a / 2).abs()), child: Transform.rotate(angle: sin(a) * turn, alignment: Alignment.bottomCenter, child: child));
          },
          child: Image.asset('assets/brand/$name.webp', width: h, height: h),
        );
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.who == 'd' ? h * 1.66 : h,
        height: h,
        child: Stack(children: [
          if (widget.who != 'l') Positioned(left: 0, top: 0, child: one('baatu', 0, 0.055)),
          if (widget.who != 'b') Positioned(right: 0, top: 0, child: one('lyra', 0.22, -0.055)),
        ]),
      ),
    );
  }
}

/// How this chat's notification will look.
class NotifPreview extends StatelessWidget {
  final Chat chat;
  final NotifStyle style;
  const NotifPreview({super.key, required this.chat, required this.style});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final ink = Color(style.ink);
    final fg = style.panel ? Colors.white : bc.text;
    final hide = style.hideName;
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 13),
      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(26)),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.only(left: 3, bottom: 9),
          child: Row(children: [
            CircleAvatar(radius: 10, backgroundColor: style.panel ? ink : context.primary, child: const Icon(Icons.chat_bubble_rounded, size: 11, color: Colors.white)),
            const SizedBox(width: 8),
            Text('BAATLY  now', style: TextStyle(fontSize: 13, color: bc.muted)),
          ]),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          height: 80,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(color: style.panel ? ink : ink.withOpacity(0), borderRadius: BorderRadius.circular(18)),
          child: Row(children: [
            if (hide)
              CircleAvatar(radius: 22, backgroundColor: style.panel ? Colors.white24 : bc.raised, child: Icon(Icons.person_rounded, color: style.panel ? Colors.white : bc.muted))
            else
              Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 44),
            const SizedBox(width: 11),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(hide ? 'New message' : chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
                const SizedBox(height: 1),
                Text(hide ? 'Open BAATLY to see it' : 'Reached safely!', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, color: fg.withOpacity(0.9))),
              ]),
            ),
            if (style.who.isNotEmpty) Hopping(who: style.who),
          ]),
        ),
      ]),
    );
  }
}

class NotifStyleScreen extends StatefulWidget {
  final Chat chat;
  const NotifStyleScreen({super.key, required this.chat});
  @override
  State<NotifStyleScreen> createState() => _NotifStyleScreenState();
}

class _NotifStyleScreenState extends State<NotifStyleScreen> with SingleTickerProviderStateMixin {
  late NotifStyle _s = widget.chat.notif ?? const NotifStyle();
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  void _set(NotifStyle s) {
    setState(() => _s = s);
    widget.chat.notif = s.plain ? null : s;
    AppState.instance.changed();
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    Widget label(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 9), child: Text(t, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.muted)));
    Widget chips(List<String> names, int now, ValueChanged<int> pick) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, t) in names.indexed)
            Semantics(
              selected: i == now,
              button: true,
              child: Material(
                color: i == now ? context.primary : bc.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => pick(i),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: i == now ? context.onPrimary : bc.text))),
                ),
              ),
            ),
        ]);
    const who = ['', 'b', 'l', 'd'];
    final first = widget.chat.isGroup ? 'this group' : widget.chat.name.split(' ').first;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Notification style'), actions: [if (!_s.plain) TextButton(onPressed: () => _set(const NotifStyle()), child: const Text('Reset'))]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          child: AnimatedBuilder(
            animation: _shake,
            builder: (_, child) => Transform.translate(offset: Offset(_shake.isAnimating ? sin(_shake.value * 60) * 4 * (1 - _shake.value) : 0, 0), child: child),
            child: NotifPreview(chat: widget.chat, style: _s),
          ),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 24), children: [
            label('Colour'),
            Wrap(spacing: 11, runSpacing: 10, children: [
              for (var i = -1; i < NotifStyle.colors.length; i++)
                Semantics(
                  button: true,
                  selected: i == _s.color,
                  label: i < 0 ? 'No colour' : 'Colour ${i + 1}',
                  child: GestureDetector(
                    onTap: () => _set(_s.copyWith(color: i)),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: i < 0 ? bc.surface : Color(NotifStyle.colors[i]), border: i < 0 ? Border.all(color: bc.line, width: 1.5) : null),
                      child: i == _s.color ? Icon(Icons.check_rounded, size: 21, color: i < 0 ? bc.text : Colors.white) : (i < 0 ? Icon(Icons.block_rounded, size: 20, color: bc.muted) : null),
                    ),
                  ),
                ),
            ]),
            label('Animation'),
            chips(const ['None', 'Baatu', 'Lyra', 'Both'], who.indexOf(_s.who), (i) => _set(_s.copyWith(who: who[i]))),
            label('Vibration'),
            chips([for (final v in NotifStyle.vibrations) v.$1], _s.vibration, (i) {
              _set(_s.copyWith(vibration: i));
              _shake.forward(from: 0);
              unawaited(BaatlyBubble.tryOut(vibration: NotifStyle.vibrations[i].$2 ?? const [0, 250]));
            }),
            label('Sound'),
            chips([for (final v in NotifStyle.sounds) v.$1], _s.sound, (i) {
              _set(_s.copyWith(sound: i));
              unawaited(BaatlyBubble.tryOut(sound: NotifStyle.sounds[i].$2));
            }),
            const SizedBox(height: 20),
            Material(
              color: bc.surface,
              borderRadius: BorderRadius.circular(22),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                title: const Text('Hide sender name'),
                subtitle: Text('Shows "New message" only, and no chat bubble', style: TextStyle(color: bc.muted)),
                value: _s.hideName,
                onChanged: (v) => _set(_s.copyWith(hideName: v)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
              child: Text('Only for $first. Others keep their own style. On silent, your phone plays no sound.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
            ),
          ]),
        ),
      ]),
    );
  }
}
