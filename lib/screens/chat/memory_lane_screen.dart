import 'chat_tools.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/mini_bubble.dart';
import 'rewind_screen.dart' show longDate;

/// A year with one person, worked out on this phone from the messages still on it.
class YearRecap {
  final Chat chat;
  final int year;
  final Message? first;
  final int messages;
  final List<Message> photos;
  final int longestCall;
  final int starred;
  final int activeDays;
  final DateTime? busiest;
  final int busiestCount;
  final Message? birthday;

  YearRecap._(this.chat, this.year, this.first, this.messages, this.photos, this.longestCall, this.starred, this.activeDays, this.busiest, this.busiestCount, this.birthday);

  factory YearRecap(Chat chat, int year) {
    final all = keepsakes(chat);
    final of = [for (final m in all) if (m.time.year == year) m];
    final talk = [for (final m in of) if (m.kind != MsgKind.call) m];
    final days = <DateTime, int>{};
    for (final m in talk) {
      final d = DateUtils.dateOnly(m.time);
      days[d] = (days[d] ?? 0) + 1;
    }
    final top = days.isEmpty ? null : days.entries.reduce((a, b) => b.value > a.value ? b : a);
    final photos = [
      for (final m in of)
        if (m.kind == MsgKind.image && m.media?['once'] != true && m.media?['stk'] != true && m.media?['gif'] != true && m.mediaPath != null && File(m.mediaPath!).existsSync()) m,
    ];
    final wish = RegExp(r'(happy|hbd).{0,12}(birthday|b.?day)|\bhbd\b|janamdin', caseSensitive: false);
    return YearRecap._(
      chat,
      year,
      all.where((m) => m.kind != MsgKind.call).firstOrNull,
      talk.length,
      photos,
      [for (final m in of) if (m.kind == MsgKind.call) (m.media?['dur'] as num?)?.toInt() ?? 0].fold(0, (a, b) => b > a ? b : a),
      of.where((m) => m.starred).length,
      days.length,
      top?.key,
      top?.value ?? 0,
      of.where((m) => m.kind == MsgKind.text && wish.hasMatch(m.text)).firstOrNull,
    );
  }

  /// Enough to be worth showing on its own.
  bool get rich => messages >= 20;
}

/// Year end (20 Dec – 10 Jan): a card on Chats for the person you talked to most.
class MemoryLaneCard extends StatefulWidget {
  const MemoryLaneCard({super.key});
  @override
  State<MemoryLaneCard> createState() => _MemoryLaneCardState();
}

class _MemoryLaneCardState extends State<MemoryLaneCard> {
  YearRecap? _recap;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  static int? _season(DateTime d) => d.month == 12 && d.day >= 20 ? d.year : (d.month == 1 && d.day <= 10 ? d.year - 1 : null);

  Future<void> _load() async {
    final year = _season(DateTime.now());
    if (year == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getInt('memory_lane_closed') == year) return;
    } catch (_) {
      return;
    }
    // Saved chats load just after the app opens.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    int count(Chat c) => c.messages.where((m) => m.time.year == year).length;
    final chats = AppState.instance.chats.where((c) => c.isReal && !c.isGroup && !c.isNotes && !c.isBroadcast && !c.locked && !c.archived).toList();
    if (chats.isEmpty) return;
    final r = YearRecap(chats.reduce((a, b) => count(b) > count(a) ? b : a), year);
    if (r.rich) setState(() => _recap = r);
  }

  Future<void> _close() async {
    final y = _recap?.year;
    setState(() => _recap = null);
    if (y != null) await (await SharedPreferences.getInstance()).setInt('memory_lane_closed', y);
  }

  @override
  Widget build(BuildContext context) {
    final r = _recap;
    if (r == null || r.chat.locked) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Material(
        color: context.primary.withOpacity(0.13),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(Icons.auto_awesome_rounded, color: context.primary),
          title: Text('Your ${r.year} with ${r.chat.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Memory Lane is ready'),
          trailing: IconButton(tooltip: 'Hide', onPressed: _close, icon: const Icon(Icons.close_rounded)),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MemoryLaneScreen(chat: r.chat, year: r.year))),
        ),
      ),
    );
  }
}

/// Story-style pages: tap right for next, left for back, hold to pause.
class MemoryLaneScreen extends StatefulWidget {
  final Chat chat;
  final int year;
  const MemoryLaneScreen({super.key, required this.chat, required this.year});
  @override
  State<MemoryLaneScreen> createState() => _MemoryLaneScreenState();
}

class _MemoryLaneScreenState extends State<MemoryLaneScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final YearRecap r = YearRecap(widget.chat, widget.year);
  final _shot = GlobalKey();
  int _i = 0;
  bool _sharing = false;

  late final List<(Color, Widget Function(BuildContext))> _pages = [
    (const Color(0xFF8C3F2E), _cover),
    if (r.first != null) (const Color(0xFF5B4A86), _beginning),
    if (r.photos.isNotEmpty) (const Color(0xFF24505C), _photos),
    (const Color(0xFF3A5A40), _moments),
  ];

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(seconds: 6))
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed && _i < _pages.length - 1) _go(1);
      })
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _go(int by) {
    final n = _i + by;
    if (n < 0 || n >= _pages.length) return;
    setState(() => _i = n);
    _c.forward(from: 0);
  }

  Future<void> _share() async {
    if (_sharing || sharingIsOff(context, widget.chat)) return;
    setState(() => _sharing = true);
    try {
      final box = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await box.toImage(pixelRatio: 3);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      final f = File('${(await getTemporaryDirectory()).path}/memory_lane_${r.year}.png');
      await f.writeAsBytes(png!.buffer.asUint8List(), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't share the recap")));
    }
    if (mounted) setState(() => _sharing = false);
  }

  @override
  Widget build(BuildContext context) {
    final (color, page) = _pages[_i];
    // Always dark, whatever the app theme: white text on deep colours.
    return Theme(
      data: ThemeData.dark().copyWith(textTheme: Theme.of(context).textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white)),
      child: Scaffold(
        backgroundColor: const Color(0xFF120E0C),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _go(d.globalPosition.dx < MediaQuery.of(context).size.width * 0.3 ? -1 : 1),
          onLongPressStart: (_) => _c.stop(),
          onLongPressEnd: (_) => _c.forward(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 350),
            width: double.infinity,
            height: double.infinity,
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color, const Color(0xFF120E0C)])),
            child: SafeArea(
              child: DefaultTextStyle.merge(
                style: const TextStyle(fontFamily: 'Geist', color: Colors.white),
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                    child: Row(children: [
                      for (var k = 0; k < _pages.length; k++)
                        Expanded(
                          child: Container(
                            height: 3,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(2)),
                            alignment: Alignment.centerLeft,
                            child: AnimatedBuilder(
                              animation: _c,
                              builder: (_, __) => FractionallySizedBox(widthFactor: k < _i ? 1 : (k == _i ? _c.value : 0), child: Container(color: Colors.white)),
                            ),
                          ),
                        ),
                    ]),
                  ),
                  Row(children: [
                    const SizedBox(width: 18),
                    const Icon(Icons.auto_awesome_rounded, size: 20, color: Colors.white),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Memory Lane', style: TextStyle(fontWeight: FontWeight.w700))),
                    IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded, color: Colors.white)),
                  ]),
                  Expanded(
                    child: AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: KeyedSubtree(key: ValueKey(_i), child: page(context))),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(String t, [String? sub]) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          if (sub != null) Text(sub, style: const TextStyle(color: Colors.white70)),
        ]),
      );

  Widget _cover(BuildContext context) {
    final s = AppState.instance;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Avatar(initials: s.name.isEmpty ? 'Y' : s.name[0].toUpperCase(), colorIndex: 2, size: 96, photo: s.myPhoto),
            const SizedBox(width: 10),
            Avatar(initials: widget.chat.initials, colorIndex: widget.chat.colorIndex, size: 96, photo: widget.chat.photo),
          ]),
          const SizedBox(height: 26),
          Text('You & ${widget.chat.name}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, height: 1.2, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Your ${r.year} together', style: const TextStyle(color: Colors.white70, fontSize: 16)),
        ]),
      ),
    );
  }

  Widget _beginning(BuildContext context) => ListView(physics: const NeverScrollableScrollPhysics(), children: [
        _title('Where it began', 'First message here · ${longDate(r.first!.time)}'),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Builder(builder: (_) => _firstBubble(r.first!))),
      ]);

  Widget _firstBubble(Message m) {
    final (icon, text) = messagePreview(m);
    return Align(
      alignment: m.fromMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 290),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 20, color: Colors.white70), const SizedBox(width: 8)],
          Flexible(child: Text(text, maxLines: 8, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18))),
        ]),
      ),
    );
  }

  /// Four photos spread over the year.
  Widget _photos(BuildContext context) {
    final n = r.photos.length;
    final pick = n <= 4 ? r.photos : [for (var i = 0; i < 4; i++) r.photos[(i * (n - 1) / 3).round()]];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _title('Photos you shared', n == 1 ? '1 photo this year' : '$n photos this year'),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(children: [
            for (var row = 0; row < pick.length; row += 2)
              Expanded(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final m in pick.skip(row).take(2))
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.file(File(m.mediaPath!), cacheWidth: 700, fit: BoxFit.cover)),
                      ),
                    ),
                ]),
              ),
          ]),
        ),
      ),
    ]);
  }

  Widget _moments(BuildContext context) {
    String call(int s) => s >= 3600 ? '${s ~/ 3600}h ${s % 3600 ~/ 60}m' : (s >= 60 ? '${s ~/ 60} min' : '$s sec');
    final items = <(IconData, String)>[
      (Icons.forum_rounded, r.messages == 1 ? '1 message' : '${r.messages} messages'),
      (Icons.calendar_month_rounded, r.activeDays == 1 ? 'Talked on 1 day' : 'Talked on ${r.activeDays} days'),
      if (r.busiest != null && r.busiestCount > 1) (Icons.local_fire_department_rounded, 'Busiest day: ${r.busiest!.day}/${r.busiest!.month}, ${r.busiestCount} messages'),
      if (r.longestCall > 0) (Icons.call_rounded, 'Longest call: ${call(r.longestCall)}'),
      if (r.starred > 0) (Icons.star_rounded, r.starred == 1 ? '1 starred message' : '${r.starred} starred messages'),
      if (r.birthday != null) (Icons.cake_rounded, 'Birthday wishes on ${r.birthday!.time.day}/${r.birthday!.time.month}'),
    ];
    return SingleChildScrollView(
      child: Column(children: [
        RepaintBoundary(
          key: _shot,
          child: Container(
            // Solid behind the shared picture; blends into the page here.
            color: const Color(0xFF26382A),
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('You & ${widget.chat.name}', style: const TextStyle(fontFamily: 'Geist', color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)),
              Text('${r.year} on BAATLY', style: const TextStyle(fontFamily: 'Geist', color: Colors.white70)),
              const SizedBox(height: 14),
              for (final (icon, text) in items)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    Icon(icon, color: Colors.white),
                    const SizedBox(width: 14),
                    Expanded(child: Text(text, style: const TextStyle(fontFamily: 'Geist', color: Colors.white, fontWeight: FontWeight.w600))),
                  ]),
                ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE0705A), foregroundColor: Colors.white, minimumSize: const Size.fromHeight(52)),
            onPressed: _sharing ? null : _share,
            child: const Text('Share recap'),
          ),
        ),
      ]),
    );
  }
}
