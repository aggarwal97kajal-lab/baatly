import 'dart:async';
import 'dart:math';

import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../data/notifier.dart';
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
  /// Null: for all chats that have no style of their own.
  final Chat? chat;
  const NotifStyleScreen({super.key, required this.chat});
  @override
  State<NotifStyleScreen> createState() => _NotifStyleScreenState();
}

class _NotifStyleScreenState extends State<NotifStyleScreen> with SingleTickerProviderStateMixin {
  static NotifStyle get _all => AppState.instance.notifAll ?? const NotifStyle();
  late NotifStyle _s = widget.chat?.notif ?? _all;

  /// Someone to show it with.
  late final Chat _sample = widget.chat ??
      AppState.instance.chats.where((c) => c.isReal && !c.isGroup && !c.isNotes && !c.locked).firstOrNull ??
      Chat(id: 'sample', name: 'Shivani', initials: 'S', colorIndex: 3, about: '');
  late final _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  void _set(NotifStyle s) {
    setState(() => _s = s);
    final c = widget.chat;
    if (c == null) {
      AppState.instance.toggle(() => AppState.instance.notifAll = s.plain ? null : s);
      return;
    }
    // Plain on purpose, while the others have a style: that is one of its own too.
    c.notif = s.plain && AppState.instance.notifAll == null ? null : s;
    AppState.instance.changed();
  }

  bool get _own => widget.chat == null ? !_s.plain : widget.chat!.notif != null;
  void _reset() {
    if (widget.chat == null) return _set(const NotifStyle());
    widget.chat!.notif = null;
    setState(() => _s = _all);
    AppState.instance.changed();
  }

  /// A real notification: the phone decides if it is heard, and this says why not.
  Future<void> _try() async {
    final s = _s;
    final why = await Notifier.instance.tryStyle(_sample, s);
    if (!mounted) return;
    final text = switch (why) {
      'off' => 'Your phone has these notifications turned off',
      'silent' => 'Your phone is on silent or vibrate, so there is no sound',
      'dnd' => 'Do Not Disturb is on, so there is no sound',
      'volume' => 'Your phone\'s notification volume is at zero',
      'muted' => 'Your phone has turned off the sound of this style',
      _ => 'Sent. Is it quiet? Check it in your phone\'s settings',
    };
    final settings = why != 'silent' && why != 'dnd';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: settings ? SnackBarAction(label: 'Settings', onPressed: () => Notifier.instance.openStyleSettings(s)) : null));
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
    final c = widget.chat;
    final first = c == null ? '' : c.isGroup ? 'this group' : c.name.split(' ').first;
    final forAll = AppState.instance.notifAll != null;
    final note = c == null
        ? 'For every chat and group. A chat with its own style keeps it.'
        : _own
            ? 'Only for $first.${forAll ? ' Reset makes it like all chats again.' : ' Others keep their own style.'}'
            : forAll
                ? 'Now like all chats. What you change here is only for $first.'
                : 'Only for $first. Others keep their own style.';
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: Text(c == null ? 'Style for all chats' : 'Notification style'), actions: [if (_own) TextButton(onPressed: _reset, child: const Text('Reset'))]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
          child: AnimatedBuilder(
            animation: _shake,
            builder: (_, child) => Transform.translate(offset: Offset(_shake.isAnimating ? sin(_shake.value * 60) * 4 * (1 - _shake.value) : 0, 0), child: child),
            child: NotifPreview(chat: _sample, style: _s),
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
            const SizedBox(height: 18),
            OutlinedButton.icon(onPressed: _try, icon: const Icon(Icons.notifications_active_outlined, size: 20), label: const Text('Send a test notification')),
            const SizedBox(height: 14),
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
              child: Text('$note On silent, your phone plays no sound and doesn\'t vibrate.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
            ),
          ]),
        ),
      ]),
    );
  }
}
