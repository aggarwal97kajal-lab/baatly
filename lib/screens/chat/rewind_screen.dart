import '../../widgets/states.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/mini_bubble.dart';

const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
String longDate(DateTime d) => '${d.day} ${monthNames[d.month - 1]} ${d.year}';

/// Chat Rewind, step 1: pick a day. Coloured days have messages.
class RewindScreen extends StatefulWidget {
  final Chat chat;
  const RewindScreen({super.key, required this.chat});

  @override
  State<RewindScreen> createState() => _RewindScreenState();
}

class _RewindScreenState extends State<RewindScreen> {
  late final Map<DateTime, int> _days = () {
    final out = <DateTime, int>{};
    for (final m in keepsakes(widget.chat)) {
      final d = DateUtils.dateOnly(m.time);
      out[d] = (out[d] ?? 0) + 1;
    }
    return out;
  }();
  late DateTime? _picked = _days.isEmpty ? null : _days.keys.reduce((a, b) => a.isAfter(b) ? a : b);
  late DateTime _month = DateTime((_picked ?? DateTime.now()).year, (_picked ?? DateTime.now()).month);

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final picked = _picked;
    if (_days.isEmpty || picked == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chat Rewind')),
        body: const EmptyState(icon: Icons.fast_rewind_rounded, title: 'No messages to replay yet'),
      );
    }
    final first = _days.keys.reduce((a, b) => a.isBefore(b) ? a : b);
    final last = _days.keys.reduce((a, b) => a.isAfter(b) ? a : b);
    final blanks = _month.weekday % 7; // weeks start on Sunday
    final length = DateUtils.getDaysInMonth(_month.year, _month.month);
    final back = _month.isAfter(DateTime(first.year, first.month));
    final next = _month.isBefore(DateTime(last.year, last.month));
    void move(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));
    return Scaffold(
      appBar: AppBar(title: const Text('Chat Rewind')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Pick a day with ${widget.chat.name} and watch it again.', style: TextStyle(color: bc.muted)),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(22)),
            child: Column(children: [
              Row(children: [
                IconButton(tooltip: 'Earlier month', onPressed: back ? () => move(-1) : null, icon: const Icon(Icons.chevron_left_rounded)),
                Expanded(child: Text('${monthNames[_month.month - 1]} ${_month.year}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(tooltip: 'Later month', onPressed: next ? () => move(1) : null, icon: const Icon(Icons.chevron_right_rounded)),
              ]),
              GridView.count(
                crossAxisCount: 7,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final d in const ['S', 'M', 'T', 'W', 'T', 'F', 'S']) Center(child: Text(d, style: TextStyle(fontSize: 12, color: bc.muted))),
                  for (var i = 0; i < blanks; i++) const SizedBox.shrink(),
                  for (var i = 1; i <= length; i++) _day(context, DateTime(_month.year, _month.month, i)),
                ],
              ),
              const SizedBox(height: 8),
              Text('Coloured days have messages', style: TextStyle(fontSize: 12, color: bc.muted)),
            ]),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => RewindPlayer(chat: widget.chat, day: picked))),
            child: Text('Replay ${picked.day} ${monthNames[picked.month - 1]}'),
          ),
          const SizedBox(height: 8),
          Text(_days[picked] == 1 ? '1 message' : '${_days[picked]} messages', textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: bc.muted)),
        ]),
      ),
    );
  }

  Widget _day(BuildContext context, DateTime d) {
    final has = _days.containsKey(d);
    final on = d == _picked;
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: has ? () => setState(() => _picked = d) : null,
      child: Container(
        margin: const EdgeInsets.all(3),
        alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: on ? context.primary : null),
        child: Text(
          '${d.day}',
          style: TextStyle(
            fontSize: 14,
            fontWeight: has ? FontWeight.w700 : FontWeight.w400,
            color: on ? Colors.white : (has ? context.primary : context.bc.muted.withOpacity(0.55)),
          ),
        ),
      ),
    );
  }
}

/// Chat Rewind, step 2: the day plays back, each message after its typing dots.
class RewindPlayer extends StatefulWidget {
  final Chat chat;
  final DateTime day;
  const RewindPlayer({super.key, required this.chat, required this.day});

  @override
  State<RewindPlayer> createState() => _RewindPlayerState();
}

class _RewindPlayerState extends State<RewindPlayer> {
  late final List<Message> _all = [for (final m in keepsakes(widget.chat)) if (DateUtils.isSameDay(m.time, widget.day)) m];
  int _shown = 0;
  bool _typing = false;
  bool _paused = false;
  int _speed = 1;
  Timer? _timer;

  bool get _done => _shown >= _all.length;

  @override
  void initState() {
    super.initState();
    _next();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _wait(int ms, VoidCallback then) {
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: ms ~/ _speed), () {
      if (mounted) then();
    });
  }

  /// A short breath, the dots (longer for longer texts), then the message.
  void _next() {
    if (_paused || _done) return;
    final m = _all[_shown];
    _wait(_shown == 0 ? 500 : 450, () {
      setState(() => _typing = true);
      _wait((500 + m.text.length * 25).clamp(500, 2200), () {
        setState(() {
          _typing = false;
          _shown++;
        });
        _next();
      });
    });
  }

  void _playPause() {
    if (_done) {
      setState(() {
        _shown = 0;
        _paused = false;
      });
      _next();
      return;
    }
    setState(() {
      _paused = !_paused;
      _typing = false;
    });
    _paused ? _timer?.cancel() : _next();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    // Newest at the bottom, like the chat itself.
    final list = _all.take(_shown).toList().reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(longDate(widget.day), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text(_done ? 'That was the whole day' : 'Replaying with ${widget.chat.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.primary)),
        ]),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(14),
              itemCount: list.length + (_typing ? 1 : 0),
              itemBuilder: (_, i) {
                if (_typing && i == 0) {
                  final mine = _all[_shown].fromMe;
                  return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: _Dots(mine: mine));
                }
                final m = list[i - (_typing ? 1 : 0)];
                return TweenAnimationBuilder<double>(
                  key: ValueKey(m.id),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOut,
                  builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: child)),
                  child: MiniBubble(chat: widget.chat, m: m),
                );
              },
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(14, 6, 14, 12),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              IconButton(
                tooltip: _done ? 'Play again' : (_paused ? 'Play' : 'Pause'),
                onPressed: _playPause,
                icon: Icon(_done ? Icons.replay_rounded : (_paused ? Icons.play_arrow_rounded : Icons.pause_rounded)),
              ),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(value: _all.isEmpty ? 1 : _shown / _all.length, minHeight: 5, color: context.primary, backgroundColor: bc.line),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _speed = _speed == 4 ? 1 : _speed * 2),
                child: Text('${_speed}x', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Dots extends StatefulWidget {
  final bool mine;
  const _Dots({required this.mine});
  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: widget.mine ? context.primary : bc.surface, borderRadius: BorderRadius.circular(16)),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: (widget.mine ? Colors.white : bc.muted).withOpacity(((_c.value * 3).floor() % 3) == i ? 1 : 0.4),
              ),
            ),
        ]),
      ),
    );
  }
}
