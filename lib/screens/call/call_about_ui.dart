import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/call_about.dart';
import '../../data/calls.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../nav.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../chat/message_tools.dart' show dayTime;

Widget _label(BuildContext c, String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 20, 4, 9), child: Text(t, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.bc.muted)));

Widget _chip(BuildContext c, String t, bool on, VoidCallback tap) => Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? c.primary : c.bc.surface,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: tap,
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: on ? c.onPrimary : c.bc.text))),
        ),
      ),
    );

/// Before a call: say what it is about, or just call.
Future<void> callSheet(BuildContext context, Chat chat, {required bool video}) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _CallSheet(chat: chat, video: video),
    );

class _CallSheet extends StatefulWidget {
  final Chat chat;
  final bool video;
  const _CallSheet({required this.chat, required this.video});
  @override
  State<_CallSheet> createState() => _CallSheetState();
}

class _CallSheetState extends State<_CallSheet> {
  final _reason = TextEditingController();
  int _minutes = 0, _priority = 0;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _call(CallAbout? about) {
    Navigator.pop(context);
    unawaited(CallService.instance.start(widget.chat, video: widget.video, about: about));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc, chat = widget.chat;
    final about = CallAbout(reason: _reason.text.trim(), minutes: _minutes, priority: _priority);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 46),
              const SizedBox(width: 12),
              Expanded(child: Text('${widget.video ? 'Video call' : 'Call'} ${chat.name}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: bc.text))),
            ]),
            const SizedBox(height: 16),
            TextField(
              controller: _reason,
              maxLength: CallAbout.most,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'What is it about?',
                counterText: '',
                filled: true,
                fillColor: bc.surface,
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
              ),
            ),
            _label(context, 'Expected duration'),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final m in const [2, 5, 15, 30]) _chip(context, '$m min', _minutes == m, () => setState(() => _minutes = _minutes == m ? 0 : m))]),
            _label(context, 'Priority'),
            Wrap(spacing: 8, runSpacing: 8, children: [for (var i = 0; i < 3; i++) _chip(context, CallAbout.priorities[i], _priority == i, () => setState(() => _priority = i))]),
            const SizedBox(height: 22),
            FilledButton.icon(onPressed: about.isEmpty ? null : () => _call(about), icon: Icon(widget.video ? Icons.videocam_rounded : Icons.call_rounded), label: const Text('Call')),
            const SizedBox(height: 4),
            SizedBox(width: double.infinity, child: TextButton(onPressed: () => _call(null), child: const Text('Call without a reason'))),
          ]),
        ),
      ),
    );
  }
}

/// On the call screen: what the call is about.
class AboutCard extends StatelessWidget {
  final CallAbout about;
  final bool incoming;
  const AboutCard({super.key, required this.about, required this.incoming});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(22, 22, 22, 4),
        padding: const EdgeInsets.fromLTRB(20, 17, 20, 17),
        width: double.infinity,
        constraints: const BoxConstraints(maxWidth: 420),
        decoration: BoxDecoration(color: incoming ? Colors.white : const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(26)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (about.reason.isNotEmpty) Text(about.reason, style: TextStyle(fontSize: incoming ? 19 : 16, height: 1.32, fontWeight: FontWeight.w600, color: incoming ? const Color(0xFF2A211C) : Colors.white)),
          if (about.reason.isNotEmpty && (about.minutes > 0 || about.priority > 0)) const SizedBox(height: 12),
          if (about.minutes > 0 || about.priority > 0)
            Row(children: [
              if (about.minutes > 0) ...[
                Icon(Icons.schedule_rounded, size: 19, color: incoming ? const Color(0xFF6E5F55) : Colors.white70),
                const SizedBox(width: 7),
                Expanded(child: Text(about.howLong, style: TextStyle(fontSize: 15, color: incoming ? const Color(0xFF6E5F55) : Colors.white70))),
              ],
              if (about.priority > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                  decoration: BoxDecoration(color: about.priority == 2 ? const Color(0xFFB3261E) : const Color(0xFFF8E3D2), borderRadius: BorderRadius.circular(14)),
                  child: Text(CallAbout.priorities[about.priority], style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: about.priority == 2 ? Colors.white : const Color(0xFF8F3B0C))),
                ),
            ]),
        ]),
      );
}

Future<Chat?> _chatOf(CallSession s) => Messenger.instance.chatForUser(s.peerId);
void _say(String t) {
  final c = navigatorKey.currentContext;
  if (c != null) ScaffoldMessenger.maybeOf(c)?.showSnackBar(SnackBar(content: Text(t)));
}

/// Red button: not now, and they know I'll call.
Future<void> callLater(CallSession s) async {
  await CallService.instance.decline(then: 'later');
  final chat = await _chatOf(s);
  if (chat == null) return;
  Messenger.instance.send(chat, "I can't talk right now. I'll call you later.");
  _say('${s.peerName} knows you will call later');
}

const _answers = ["I can't talk now, please write to me", "I'm in a meeting", "I'm on my way", 'Is it urgent?'];

Future<void> replyToCall(CallSession s) async {
  await CallService.instance.decline(then: 'reply');
  final c = navigatorKey.currentContext;
  if (c == null || !c.mounted) return;
  final text = await showModalBottomSheet<String>(context: c, showDragHandle: true, isScrollControlled: true, builder: (_) => _ReplySheet(name: s.peerName));
  if (text == null || text.trim().isEmpty) return;
  final chat = await _chatOf(s);
  if (chat == null) return _say("Couldn't send it. Check your internet.");
  Messenger.instance.send(chat, text.trim());
  _say('Sent to ${s.peerName}');
}

class _ReplySheet extends StatefulWidget {
  final String name;
  const _ReplySheet({required this.name});
  @override
  State<_ReplySheet> createState() => _ReplySheetState();
}

class _ReplySheetState extends State<_ReplySheet> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 14), child: Text('Reply to ${widget.name}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: context.bc.text))),
              Material(
                color: context.bc.surface,
                borderRadius: BorderRadius.circular(26),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [for (final a in _answers) ListTile(title: Text(a), onTap: () => Navigator.pop(context, a))]),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    textCapitalization: TextCapitalization.sentences,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(hintText: 'Your own message', filled: true, fillColor: context.bc.surface, contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14), border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none), enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
                  ),
                ),
                const SizedBox(width: 8),
                RoundIconButton(size: 48, tooltip: 'Send', icon: Icons.arrow_upward_rounded, onTap: _text.text.trim().isEmpty ? null : () => Navigator.pop(context, _text.text)),
              ]),
            ]),
          ),
        ),
      );
}

Future<void> scheduleCall(CallSession s) async {
  await CallService.instance.decline(then: 'sched');
  final c = navigatorKey.currentContext;
  if (c == null || !c.mounted) return;
  final at = await showModalBottomSheet<DateTime>(context: c, showDragHandle: true, isScrollControlled: true, builder: (_) => CallBackSheet(name: s.peerName));
  if (at == null) return;
  final chat = await _chatOf(s);
  if (chat == null) return _say("Couldn't tell them. Check your internet.");
  final when = dayTime(at);
  _say('${s.peerName} knows: $when');
  try {
    await Messenger.instance.promiseCall(chat, at, video: s.video, about: s.about, said: "I'll call you back: ${when.replaceFirst('Today', 'today').replaceFirst('Tomorrow', 'tomorrow')}");
  } catch (_) {
    _say("${s.peerName} knows, but this phone couldn't set your reminder. Check your internet.");
  }
}

/// "When will you call back?"
class CallBackSheet extends StatefulWidget {
  final String name;
  const CallBackSheet({super.key, required this.name});

  /// Quick times that still make sense now.
  static List<(String, DateTime)> times(DateTime now) {
    final eight = DateTime(now.year, now.month, now.day, 20), ten = DateTime(now.year, now.month, now.day + 1, 10);
    return [
      ('In 15 minutes', now.add(const Duration(minutes: 15))),
      ('In 1 hour', now.add(const Duration(hours: 1))),
      if (eight.difference(now).inMinutes > 75) ('Tonight', eight) else ('Tomorrow morning', ten),
    ];
  }

  @override
  State<CallBackSheet> createState() => _CallBackSheetState();
}

class _CallBackSheetState extends State<CallBackSheet> {
  late final _times = CallBackSheet.times(DateTime.now());
  DateTime? _at;

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 60)), initialDate: now);
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))));
    if (t == null || !mounted) return;
    final at = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (!at.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pick a time in the future')));
      return;
    }
    setState(() => _at = at);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final own = _at != null && !_times.any((t) => t.$2 == _at);
    Widget row(String t, String sub, bool on, VoidCallback tap) => ListTile(
          title: Text(t, style: const TextStyle(fontWeight: FontWeight.w500)),
          subtitle: Text(sub, style: TextStyle(color: bc.muted)),
          tileColor: on ? context.primary.withOpacity(0.08) : null,
          trailing: on ? Icon(Icons.check_circle_rounded, color: context.primary) : null,
          onTap: tap,
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 14), child: Text('When will you call back?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: bc.text))),
          Material(
            color: bc.surface,
            borderRadius: BorderRadius.circular(26),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final (t, at) in _times) row(t, dayTime(at), _at == at, () => setState(() => _at = at)),
              row('Pick a time', own ? dayTime(_at!) : 'Any day', own, _pick),
            ]),
          ),
          const SizedBox(height: 18),
          FilledButton(onPressed: _at == null ? null : () => Navigator.pop(context, _at), child: Text('Tell ${widget.name.split(' ').first}')),
        ]),
      ),
    );
  }
}

/// In the chat, for both: who calls back, and when.
class CallBackCard extends StatelessWidget {
  final Chat chat;
  final Message m;
  final Color fg;
  const CallBackCard({super.key, required this.chat, required this.m, required this.fg});

  @override
  Widget build(BuildContext context) {
    final cb = m.media!['cb'] as Map;
    final at = DateTime.fromMillisecondsSinceEpoch((cb['at'] as num?)?.toInt() ?? m.time.millisecondsSinceEpoch);
    final about = CallAbout.fromJson(cb);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 21, backgroundColor: fg.withOpacity(0.13), child: Icon(at.isBefore(DateTime.now()) ? Icons.event_rounded : Icons.event_available_rounded, size: 22, color: fg)),
        const SizedBox(width: 12),
        Flexible(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(m.fromMe ? 'You will call ${chat.name.split(' ').first} back' : '${chat.name.split(' ').first} will call you back', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: fg)),
            const SizedBox(height: 1),
            Text(dayTime(at), style: TextStyle(fontSize: 14.5, color: fg.withOpacity(0.85))),
            if (about != null && about.reason.isNotEmpty) Text(about.reason, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.3, color: fg.withOpacity(0.75))),
          ]),
        ),
      ]),
    );
  }
}
