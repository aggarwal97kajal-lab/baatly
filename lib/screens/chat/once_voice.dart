import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../../data/app_state.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import 'media_widgets.dart';

/// The "1" of something that can be opened one time.
class OnceBadge extends StatelessWidget {
  final Color color;
  final bool filled;
  const OnceBadge({super.key, required this.color, this.filled = false});
  @override
  Widget build(BuildContext context) => Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: filled ? color : null, border: Border.all(color: color, width: 1.8)),
        child: Text('1', style: TextStyle(fontSize: 13.5, height: 1.1, fontWeight: FontWeight.w800, color: filled ? Theme.of(context).colorScheme.onPrimary : color)),
      );
}

/// A voice note that plays one time. From the moment it starts it counts as played: closing the
/// chat or BAATLY half way doesn't give it back.
class OnceVoiceContent extends StatefulWidget {
  final Chat chat;
  final Message m;
  final Color fg, accent;
  const OnceVoiceContent({super.key, required this.chat, required this.m, required this.fg, required this.accent});
  @override
  State<OnceVoiceContent> createState() => _OnceVoiceContentState();
}

class _OnceVoiceContentState extends State<OnceVoiceContent> {
  AudioPlayer? _p;
  final _subs = <StreamSubscription<dynamic>>[];
  Duration _pos = Duration.zero;
  bool _on = false;

  Message get m => widget.m;
  static final _playing = <String>{};

  @override
  void initState() {
    super.initState();
    // Started before, and BAATLY was closed on the way.
    if (!m.fromMe && !m.opened && m.media?['started'] == true && !_playing.contains(m.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(Messenger.instance.markOpened(widget.chat, m)));
    }
  }

  Future<void> _toggle() async {
    if (m.busy) return;
    final p = _p;
    if (p != null) {
      _on ? await p.pause() : unawaited(p.play());
      return;
    }
    final path = m.mediaPath != null && File(m.mediaPath!).existsSync() ? m.mediaPath : await Messenger.instance.downloadMedia(m);
    if (!mounted) return;
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't download this voice message")));
      return;
    }
    final player = _p = AudioPlayer();
    try {
      await player.setFilePath(path);
    } catch (_) {
      _p = null;
      await player.dispose();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't play this voice message")));
      return;
    }
    _playing.add(m.id);
    (m.media ??= {})['started'] = true;
    Messenger.instance.saveSoon();
    _subs.add(player.positionStream.listen((d) => mounted ? setState(() => _pos = d) : null));
    _subs.add(player.playerStateStream.listen((s) {
      if (!mounted) return;
      if (s.processingState == ProcessingState.completed) {
        _over();
      } else {
        setState(() => _on = s.playing);
      }
    }));
    unawaited(player.play());
  }

  void _over() {
    if (!_playing.remove(m.id)) return;
    for (final s in _subs) {
      s.cancel();
    }
    _p?.dispose();
    _p = null;
    unawaited(Messenger.instance.markOpened(widget.chat, m));
  }

  @override
  void dispose() {
    if (_playing.contains(m.id)) {
      // Scrolled away or left the chat. After this frame: it changes what is on screen.
      WidgetsBinding.instance.addPostFrameCallback((_) => _over());
      _p?.pause();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    if (m.opened || m.fromMe) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          m.busy || m.media?['paused'] == true ? TransferIcon(m: m, size: 28, color: fg) : OnceBadge(color: fg.withOpacity(m.opened ? 0.6 : 1)),
          const SizedBox(width: 10),
          Flexible(
            child: Text(m.opened ? 'Voice message, played' : 'Voice message, ${MediaFiles.fmtDur(m.voiceSeconds)}',
                style: TextStyle(fontSize: 15.5, color: fg.withOpacity(m.opened ? 0.7 : 1))),
          ),
        ]),
      );
    }
    final total = max(1, m.voiceSeconds * 1000);
    final v = (_pos.inMilliseconds / total).clamp(0.0, 1.0);
    return SizedBox(
      width: 236,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          GestureDetector(
            onTap: _toggle,
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: widget.accent, shape: BoxShape.circle),
              child: m.busy
                  ? Padding(padding: const EdgeInsets.all(8), child: TransferIcon(m: m, size: 24, color: context.onPrimary))
                  : Icon(_on ? Icons.pause_rounded : Icons.play_arrow_rounded, color: context.onPrimary),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(child: SizedBox(height: 30, child: CustomPaint(painter: _Bars(widget.accent, v, m.id.hashCode)))),
          const SizedBox(width: 11),
          OnceBadge(color: widget.accent),
        ]),
        const SizedBox(height: 5),
        Text('${MediaFiles.fmtDur(_p != null ? _pos.inSeconds : m.voiceSeconds)} · plays once', style: TextStyle(fontSize: 12, color: fg.withOpacity(0.7))),
      ]),
    );
  }
}

class _Bars extends CustomPainter {
  final Color color;
  final double done;
  final int seed;
  _Bars(this.color, this.done, this.seed);
  @override
  void paint(Canvas c, Size s) {
    final r = Random(seed);
    final n = s.width ~/ 5.5;
    final p = Paint()..strokeWidth = 3..strokeCap = StrokeCap.round;
    for (var i = 0; i < n; i++) {
      final h = 5 + r.nextDouble() * (s.height - 8);
      p.color = color.withOpacity(i / n < done ? 1 : 0.35);
      c.drawLine(Offset(i * 5.5 + 2, (s.height - h) / 2), Offset(i * 5.5 + 2, (s.height + h) / 2), p);
    }
  }

  @override
  bool shouldRepaint(_Bars o) => o.done != done || o.color != color;
}

/// The group message a private reply answers.
class GroupQuote extends StatelessWidget {
  final Map<String, dynamic> q;
  final Color fg, accent;
  const GroupQuote({super.key, required this.q, required this.fg, required this.accent});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 12, 8),
        decoration: BoxDecoration(
          color: accent.withOpacity(0.12),
          borderRadius: BorderRadius.circular(11),
          border: Border(left: BorderSide(color: accent, width: 3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text.rich(
            TextSpan(text: '${q['n'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700), children: [
              TextSpan(text: ' in ${q['g'] ?? 'a group'}', style: TextStyle(fontWeight: FontWeight.w400, color: fg.withOpacity(0.7))),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: accent),
          ),
          const SizedBox(height: 1),
          Text('${q['t'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.3, color: fg.withOpacity(0.85))),
        ]),
      );
}
