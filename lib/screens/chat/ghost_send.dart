import 'dart:math';

import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

enum GhostSend { normally, silently, whenOnline, schedule, noPreview, disappearing }

/// Hold the send button: how should this one go?
Future<GhostSend?> showGhostMenu(BuildContext context, {required bool online, required bool schedule}) {
  final theme = Theme.of(context);
  final rows = <(GhostSend, IconData, String)>[
    (GhostSend.normally, Icons.send_rounded, 'Send normally'),
    (GhostSend.silently, Icons.notifications_off_outlined, 'Send silently'),
    if (online) (GhostSend.whenOnline, Icons.person_pin_circle_outlined, 'Send when online'),
    if (schedule) (GhostSend.schedule, Icons.schedule_rounded, 'Schedule message'),
    (GhostSend.noPreview, Icons.visibility_off_outlined, 'Send without notification preview'),
    (GhostSend.disappearing, Icons.timer_outlined, 'Send as disappearing message'),
  ];
  return showGeneralDialog<GhostSend>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x61201712),
    transitionDuration: Mitti.fast,
    transitionBuilder: (_, a, __, child) => FadeTransition(
      opacity: a,
      child: ScaleTransition(alignment: const Alignment(0.86, 0.84), scale: Tween(begin: 0.9, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
    ),
    pageBuilder: (page, _, __) => Theme(
      data: theme,
      child: Builder(builder: (context) {
        final mq = MediaQuery.of(context);
        return Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, mq.padding.top + 8, 14, max(mq.viewInsets.bottom, mq.padding.bottom) + 70),
            child: Material(
              color: context.bc.menu,
              elevation: 12,
              shadowColor: Colors.black45,
              borderRadius: BorderRadius.circular(26),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 330),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: IntrinsicWidth(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final (v, icon, text) in rows)
                        InkWell(
                          onTap: () => Navigator.pop(page, v),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 15, 22, 15),
                            child: Row(children: [
                              Icon(icon, size: 22, color: context.bc.text),
                              const SizedBox(width: 15),
                              Flexible(child: Text(text, style: TextStyle(fontSize: 16, letterSpacing: -0.2, color: context.bc.text))),
                            ]),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    ),
  );
}

/// How long a single message stays. Null: cancelled.
Future<int?> pickVanishTime(BuildContext context) => showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.fromLTRB(22, 0, 22, 4), child: Text('This message disappears after', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          for (final (s, t) in const [(300, '5 minutes'), (3600, '1 hour'), (86400, '1 day'), (604800, '7 days')])
            ListTile(leading: const Icon(Icons.timer_outlined), title: Text(t), onTap: () => Navigator.pop(sh, s)),
          const SizedBox(height: 8),
        ]),
      ),
    );

String slowLabel(int s) => s <= 0 ? 'Off' : s < 60 ? '$s seconds' : s < 3600 ? (s == 60 ? '1 minute' : '${s ~/ 60} minutes') : '1 hour';

/// Admin: how long members wait between two messages.
class SlowModeScreen extends StatefulWidget {
  final int now;
  final Future<void> Function(int) onPick;
  const SlowModeScreen({super.key, required this.now, required this.onPick});
  @override
  State<SlowModeScreen> createState() => _SlowModeScreenState();
}

class _SlowModeScreenState extends State<SlowModeScreen> {
  late int _v = widget.now;
  static const choices = [0, 10, 30, 60, 300, 3600];

  Future<void> _pick(int v) async {
    final before = _v;
    setState(() => _v = v);
    try {
      await widget.onPick(v);
    } catch (_) {
      if (!mounted) return;
      setState(() => _v = before);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't change it. Check your internet.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Slow mode')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 16),
          child: Text("Each member waits this long before sending again. Admins don't wait.", style: TextStyle(fontSize: 15, height: 1.45, color: bc.muted)),
        ),
        Material(
          color: bc.surface,
          borderRadius: BorderRadius.circular(26),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, s) in choices.indexed) ...[
              if (i > 0) Divider(height: 1, color: bc.line),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                title: Text(slowLabel(s), style: const TextStyle(fontSize: 16.5)),
                trailing: Icon(s == _v ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: s == _v ? context.primary : bc.muted),
                onTap: () => _pick(s),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// In place of the typing box while a member has to wait.
class SlowStrip extends StatefulWidget {
  final DateTime until;
  final int of;
  final VoidCallback onOver;
  const SlowStrip({super.key, required this.until, required this.of, required this.onOver});
  @override
  State<SlowStrip> createState() => _SlowStripState();
}

class _SlowStripState extends State<SlowStrip> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: Duration(seconds: max(1, widget.of)))
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) widget.onOver();
      })
      ..forward(from: (1 - _left / (widget.of * 1000)).clamp(0.0, 1.0));
  }

  int get _left => widget.until.difference(DateTime.now()).inMilliseconds;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        child: Row(children: [
          Expanded(
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(24)),
              child: Text('Slow mode is on', style: TextStyle(fontSize: 16, color: bc.muted)),
            ),
          ),
          const SizedBox(width: 10),
          AnimatedBuilder(
            animation: _c,
            builder: (_, __) {
              final s = max(0, (_left / 1000).ceil());
              return SizedBox(
                width: 48,
                height: 48,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox(width: 44, height: 44, child: CircularProgressIndicator(value: _c.value, strokeWidth: 3, color: context.primary, backgroundColor: bc.line)),
                  Text(s >= 100 ? '${(s / 60).ceil()}m' : '$s', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.text, fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
              );
            },
          ),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ multi-reply
/// One answer in a multi-reply: who asked, what, and the answer.
typedef Answer = ({String who, String asked, String answer});

/// The text of a multi-reply for whatever can't show it as a list (search, copy, an older BAATLY).
String multiReplyText(List<Answer> l) => [for (final x in l) '${x.who.isEmpty ? '' : '${x.who}: '}“${x.asked}”\n${x.answer}'].join('\n\n');

/// A box for each picked message. Null: cancelled.
Future<List<Answer>?> askAnswers(BuildContext context, List<({String who, String asked})> to) => showModalBottomSheet<List<Answer>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AnswerSheet(to: to),
    );

class _AnswerSheet extends StatefulWidget {
  final List<({String who, String asked})> to;
  const _AnswerSheet({required this.to});
  @override
  State<_AnswerSheet> createState() => _AnswerSheetState();
}

class _AnswerSheetState extends State<_AnswerSheet> {
  late final _c = [for (final _ in widget.to) TextEditingController()..addListener(() => setState(() {}))];

  @override
  void dispose() {
    for (final c in _c) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final n = _c.where((c) => c.text.trim().isNotEmpty).length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text('Reply to ${widget.to.length} messages', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: bc.text)),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: widget.to.length,
              itemBuilder: (_, i) {
                final (:who, :asked) = widget.to[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 13),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 5),
                      child: Text(who.isEmpty ? asked : '$who: $asked', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.3, color: bc.muted)),
                    ),
                    TextField(
                      controller: _c[i],
                      autofocus: i == 0,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 1000,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: i + 1 < widget.to.length ? TextInputAction.next : TextInputAction.done,
                      decoration: InputDecoration(
                        hintText: 'Your answer',
                        counterText: '',
                        filled: true,
                        fillColor: bc.surface,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: bc.line)),
                        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: context.primary, width: 1.5)),
                      ),
                    ),
                  ]),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), shape: const StadiumBorder()),
              onPressed: n == 0
                  ? null
                  : () => Navigator.pop(context, [
                        for (final (i, x) in widget.to.indexed)
                          if (_c[i].text.trim().isNotEmpty) (who: x.who, asked: x.asked, answer: _c[i].text.trim()),
                      ]),
              child: Text(n < widget.to.length && n > 0 ? 'Send $n of ${widget.to.length}' : 'Send as one message', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// "Reply to 5" while messages are picked.
class MultiReplyBar extends StatelessWidget {
  final int count;
  final VoidCallback? onTap;
  const MultiReplyBar({super.key, required this.count, required this.onTap});
  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), shape: const StadiumBorder()),
            onPressed: onTap,
            icon: const Icon(Icons.reply_all_rounded, size: 21),
            label: Text(onTap == null ? 'Up to 10 messages at a time' : 'Reply to $count', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      );
}

/// The answers in the chat: each under what it answers.
class MultiReplyContent extends StatelessWidget {
  final Message m;
  final Color fg;
  const MultiReplyContent({super.key, required this.m, required this.fg});
  @override
  Widget build(BuildContext context) {
    final list = [for (final x in m.media!['mr'] as List) if (x is Map) x];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (final (i, x) in list.indexed)
        Container(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: i + 1 == list.length ? 0 : 8),
          decoration: i == 0 ? null : BoxDecoration(border: Border(top: BorderSide(color: fg.withOpacity(0.18)))),
          width: 270,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${(x['n'] ?? '') == '' ? '' : '${x['n']}: '}${x['t'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, height: 1.3, color: fg.withOpacity(0.72))),
            const SizedBox(height: 2),
            Text('${x['a'] ?? ''}', style: TextStyle(fontSize: 16, height: 1.32, letterSpacing: -0.2, fontWeight: FontWeight.w600, color: fg)),
          ]),
        ),
    ]);
  }
}
