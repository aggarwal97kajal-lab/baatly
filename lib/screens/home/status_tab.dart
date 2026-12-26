import 'status_editor.dart';
import 'dart:async';
import 'dart:math' as math;

import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../theme/palettes.dart';
import '../../widgets/common.dart';
import 'status_privacy_screen.dart';
import 'status_audio.dart';
import '../../data/status_service.dart';
import '../../data/messenger.dart';
import '../../data/channels.dart';
import '../../config.dart';
import 'channels_ui.dart';

class StatusTab extends StatelessWidget {
  const StatusTab({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    final bc = context.bc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        bool hidden(StatusItem x) => x.ownerId != null && s.hiddenStatus.contains(x.ownerId);
        final fresh = s.statuses.where((x) => !x.seen && !hidden(x)).toList();
        final seen = s.statuses.where((x) => x.seen && !hidden(x)).toList();
        final hiddenList = s.statuses.where(hidden).toList();
        final cards = <Widget>[const _MyCard(), for (final st in [...fresh, ...seen]) StoryCard(item: st)];
        // Two columns with different heights, like photos laid on a table.
        Widget column(int c, double w) => Column(children: [
              for (var i = c; i < cards.length; i += 2)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: SizedBox(height: w * ((i ~/ 2 + c).isEven ? 1.5 : 1.18), width: w, child: cards[i])),
            ]);
        return Scaffold(
          backgroundColor: bc.bg,
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: () async {
                await StatusService.instance.refresh();
                await ChannelService.instance.refresh();
              },
              child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
              TabHeader('Stories', actions: [
                RoundIconButton(
                  icon: Icons.lock_outline_rounded,
                  tooltip: 'Story privacy',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StatusPrivacyScreen())),
                ),
                RoundIconButton(
                  icon: Icons.text_fields_rounded,
                  tooltip: 'Text story',
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TextStatusScreen())),
                ),
                RoundIconButton(icon: Icons.photo_camera_rounded, tooltip: 'Photo story', strong: true, onTap: () => pickPhotoStatus(context)),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: LayoutBuilder(builder: (context, box) {
                  final n = box.maxWidth > 620 ? 4 : 2;
                  final w = (box.maxWidth - 10 * (n - 1)) / n;
                  if (n == 4) {
                    return Wrap(spacing: 10, runSpacing: 10, children: [for (final c in cards) SizedBox(width: w, height: w * 1.4, child: c)]);
                  }
                  return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [column(0, w), const SizedBox(width: 10), column(1, w)]);
                }),
              ),
              if (hiddenList.isNotEmpty)
                ListTile(
                  leading: Icon(Icons.visibility_off_outlined, color: bc.muted),
                  title: Text('Hidden stories', style: TextStyle(fontWeight: FontWeight.w600, color: bc.text)),
                  trailing: Text('${hiddenList.length}', style: TextStyle(color: bc.muted)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HiddenUpdatesScreen())),
                ),
              if (kHasBackend) const ChannelsSection(),
              const SizedBox(height: 120),
            ]),
            ),
          ),
        );
      },
    );
  }
}

/// Stories above the chat list. Nothing to show: nothing takes up space.
class StoryStrip extends StatelessWidget {
  const StoryStrip({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppState.instance,
        builder: (context, _) {
          final s = AppState.instance;
          final list = s.statuses.where((x) => x.ownerId == null || !s.hiddenStatus.contains(x.ownerId)).toList()
            ..sort((a, b) => a.seen == b.seen ? 0 : (a.seen ? 1 : -1));
          if (list.isEmpty && s.myStatuses.isEmpty) return const SizedBox(height: 6);
          return SizedBox(
            height: 186,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 18, 11, 10),
              children: [
                for (final c in [const _MyCard(small: true), for (final st in list) StoryCard(item: st, small: true)])
                  Padding(padding: const EdgeInsets.only(right: 9), child: SizedBox(width: 104, child: c)),
              ],
            ),
          );
        },
      );
}

String? ownerPhoto(StatusItem it) => it.ownerId == null ? null : Messenger.instance.photoOf(it.ownerId!);

/// Like WhatsApp: hide someone's statuses (they move to "Hidden").
Future<void> askHideStatus(BuildContext context, StatusItem item) async {
  final owner = item.ownerId;
  if (owner == null) return;
  final s = AppState.instance;
  final isHidden = s.hiddenStatus.contains(owner);
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(isHidden ? "Unhide ${item.name}'s stories?" : "Hide ${item.name}'s stories?"),
      content: Text(isHidden
          ? "New stories from ${item.name} will appear in Stories again."
          : "New stories from ${item.name} won't appear in Stories anymore."),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(d, true), child: Text(isHidden ? 'Unhide' : 'Hide')),
      ],
    ),
  );
  if (ok == true) s.setStatusHidden(owner, !isHidden);
}

class HiddenUpdatesScreen extends StatelessWidget {
  const HiddenUpdatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Hidden stories')),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final list = s.statuses.where((x) => x.ownerId != null && s.hiddenStatus.contains(x.ownerId)).toList();
          if (list.isEmpty) return const Center(child: Text('No hidden stories'));
          return ListView(children: [
            for (final st in list)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                leading: _Ring(seen: [for (final x in st.slides) x.seen], segments: st.slides.length, active: true, child: Avatar(initials: st.initials, colorIndex: st.colorIndex, size: 46, photo: ownerPhoto(st))),
                title: Text(st.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(st.when),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: st))),
                onLongPress: () => askHideStatus(context, st), // offers Unhide
              ),
          ]);
        },
      ),
    );
  }
}

/// What a story looks like as a card: its photo, or its words on its colour.
class _StoryArt extends StatelessWidget {
  final StatusSlide slide;
  final double textSize;
  const _StoryArt({required this.slide, required this.textSize});
  @override
  Widget build(BuildContext context) {
    final bg = Color(slide.bg);
    final words = Container(
      decoration: BoxDecoration(gradient: storyGradient(bg)),
      alignment: Alignment.center,
      padding: EdgeInsets.fromLTRB(textSize * 0.8, textSize * 1.6, textSize * 0.8, textSize * 1.6),
      child: Text(slide.text ?? '',
          textAlign: TextAlign.center,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: textSize, height: 1.2, letterSpacing: -0.3, fontWeight: FontWeight.w600, color: Colors.white)),
    );
    if (!slide.isPhoto) return words;
    return Image(image: ResizeImage(FileImage(File(slide.imagePath!)), width: 500), fit: BoxFit.cover, errorBuilder: (_, __, ___) => words);
  }
}

/// A story's colour with light at the top and depth at the bottom.
Gradient storyGradient(Color c) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color.lerp(c, Colors.white, 0.10)!, Color.lerp(c, Colors.black, 0.18)!, Color.lerp(c, Colors.black, 0.62)!],
      stops: const [0, 0.45, 1],
    );

Widget _cardFrame({required bool small, required Widget art, required List<Widget> over, VoidCallback? onTap, VoidCallback? onLongPress}) => GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(small ? 22 : 26),
        child: Stack(fit: StackFit.expand, children: [
          art,
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x40000000), Color(0x00000000), Color(0x00000000), Color(0xC0000000)], stops: [0, 0.3, 0.5, 1]),
            ),
          ),
          ...over,
        ]),
      ),
    );

const _cardName = TextStyle(fontSize: 14, height: 1.2, letterSpacing: -0.25, color: Colors.white, fontWeight: FontWeight.w600);

/// First card: add a story, or see my own (+ adds more, long-press manages).
class _MyCard extends StatelessWidget {
  final bool small;
  const _MyCard({this.small = false});
  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    final bc = context.bc;
    final name = s.name.isEmpty ? 'You' : s.name;
    final mine = s.myStatuses;
    final label = mine.any((x) => x.uploading)
        ? 'Sending…'
        : mine.any((x) => x.failed)
            ? 'Not sent, hold'
            : 'Your story';
    final face = Avatar(initials: name[0].toUpperCase(), colorIndex: 2, size: small ? 32 : 34, photo: s.myPhoto);
    if (mine.isEmpty) {
      return GestureDetector(
        onTap: () => pickPhotoStatus(context),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(small ? 22 : 26),
            color: context.isDark ? null : bc.raised,
            gradient: context.isDark ? const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2A2A2D), Color(0xFF141416)]) : null,
            border: Border.all(color: context.isDark ? const Color(0x1FFFFFFF) : bc.line, width: 0.8),
          ),
          child: Stack(children: [
            Align(alignment: Alignment.topLeft, child: face),
            Align(child: Icon(Icons.add_rounded, size: small ? 32 : 44, color: bc.text)),
            Align(alignment: Alignment.bottomLeft, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _cardName.copyWith(color: bc.text))),
          ]),
        ),
      );
    }
    return _cardFrame(
      small: small,
      art: _StoryArt(slide: mine.last, textSize: small ? 12.5 : 18),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: StatusItem(name, name[0], 2, 'My story', mine), mine: true))),
      onLongPress: () => showMyUpdates(context),
      over: [
        Positioned(left: 9, top: 9, child: _Ring(segments: mine.length, active: true, color: Colors.white, child: face)),
        Positioned(
          right: 8,
          top: 8,
          child: Semantics(
            button: true,
            label: 'Add to your story',
            child: GestureDetector(
              onTap: () => pickPhotoStatus(context),
              child: const CircleAvatar(radius: 14, backgroundColor: Colors.white, child: Icon(Icons.add_rounded, size: 20, color: Colors.black)),
            ),
          ),
        ),
        Positioned(left: 12, right: 10, bottom: 11, child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _cardName)),
      ],
    );
  }
}

class StoryCard extends StatelessWidget {
  final StatusItem item;
  final bool small;
  const StoryCard({super.key, required this.item, this.small = false});
  @override
  Widget build(BuildContext context) {
    final face = _Ring(
      seen: [for (final x in item.slides) x.seen || item.seen],
      segments: item.slides.length,
      active: true,
      color: context.bc.accent,
      child: Avatar(initials: item.initials, colorIndex: item.colorIndex, size: small ? 28 : 32, photo: ownerPhoto(item)),
    );
    return _cardFrame(
      small: small,
      art: _StoryArt(slide: item.slides.firstWhere((x) => !x.seen, orElse: () => item.slides.first), textSize: small ? 12.5 : 18),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: item))),
      onLongPress: () => askHideStatus(context, item),
      over: small
          ? [
              Positioned(left: 8, top: 8, child: face),
              Positioned(left: 12, right: 10, bottom: 11, child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _cardName)),
            ]
          : [
              Positioned(
                left: 11,
                right: 10,
                bottom: 11,
                child: Row(children: [
                  face,
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _cardName),
                      Text(item.when, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xD9FFFFFF))),
                    ]),
                  ),
                ]),
              ),
            ],
    );
  }
}

/// This person's current status, if they have one (hidden people excluded).
StatusItem? statusOf(String? userId) {
  final s = AppState.instance;
  if (userId == null || s.hiddenStatus.contains(userId)) return null;
  for (final i in s.statuses) {
    if (i.ownerId == userId && i.slides.isNotEmpty) return i;
  }
  return null;
}

/// Ring with one piece per update: coloured = not seen, grey = seen.
Widget statusRing(StatusItem item, Widget child) =>
    _Ring(seen: [for (final x in item.slides) x.seen], segments: item.slides.length, active: true, child: child);

class _Ring extends StatelessWidget {
  final int segments;
  final bool active;
  final Widget child;
  final Color? color;
  /// Per slide: already seen (drawn grey).
  final List<bool>? seen;
  const _Ring({this.seen, required this.segments, required this.active, required this.child, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? (active ? context.bc.accent : const Color(0xFF6E6E76));
    return CustomPaint(
      painter: _RingPainter(segments, c, seen),
      child: Padding(padding: const EdgeInsets.all(4), child: child),
    );
  }
}

class _RingPainter extends CustomPainter {
  final int n;
  final Color color;
  final List<bool>? seen;
  _RingPainter(this.n, this.color, this.seen);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromLTWH(1.25, 1.25, size.width - 2.5, size.height - 2.5);
    final gap = n > 1 ? 0.18 : 0.0;
    final sweep = 2 * math.pi / n;
    for (var i = 0; i < n; i++) {
      p.color = seen != null && i < seen!.length && seen![i] ? const Color(0x80A0A0A8) : color;
      canvas.drawArc(rect, -math.pi / 2 + i * sweep + gap / 2, sweep - gap, false, p);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => true;
}

/// Full-screen status viewer with progress bars, tap to skip, hold to pause.
class StatusViewer extends StatefulWidget {
  final StatusItem item;
  /// Own status: shows delete instead of reply.
  final bool mine;
  const StatusViewer({super.key, required this.item, this.mine = false});
  @override
  State<StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<StatusViewer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  int _i = 0;
  final _reply = TextEditingController();

  final _audio = StatusAudioPlayer();

  @override
  void initState() {
    super.initState();
    _c.addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
    if (!widget.mine) {
      final first = widget.item.slides.indexWhere((x) => !x.seen);
      if (first > 0) _i = first;
    }
    _restart();
    _markSeen();
  }

  /// Starts the current slide; slides with a song last as long as the clip.
  Future<void> _restart() async {
    if (_i >= widget.item.slides.length) return;
    final slide = widget.item.slides[_i];
    final a = slide.audio;
    _c.duration = Duration(milliseconds: a == null ? 5000 : ((a['dur'] as int?) ?? 15000).clamp(5000, 30000));
    _c.forward(from: 0);
    if (a == null) {
      await _audio.stop();
      return;
    }
    final path = await StatusService.instance.audioFile(slide);
    if (path != null && mounted && widget.item.slides[_i] == slide) {
      await _audio.play(path, (a['start'] as int?) ?? 0, (a['dur'] as int?) ?? 15000);
    }
  }

  void _pause() {
    _c.stop();
    _audio.pause();
  }

  void _resume() {
    _c.forward();
    _audio.resume();
  }

  void _markSeen() {
    if (widget.mine && _i < widget.item.slides.length) {
      unawaited(StatusService.instance.loadViewers(widget.item.slides[_i]));
      return;
    }
    if (widget.mine || _i >= widget.item.slides.length) return;
    StatusService.instance.viewed(widget.item, widget.item.slides[_i]);
  }

  Future<void> _showViews() async {
    final slide = widget.item.slides[_i];
    _pause();
    unawaited(StatusService.instance.loadViewers(slide));
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: AppState.instance,
        builder: (sheet, _) {
          final list = StatusService.instance.viewerList(slide);
          return SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Viewed by ${slide.viewCount}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
              if (list.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Text('No views yet'))
              else
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final v in list)
                      ListTile(
                        leading: Avatar(initials: v.$1.isEmpty ? '#' : v.$1[0].toUpperCase(), colorIndex: v.$1.length % 7, size: 40, photo: v.$2),
                        title: Text(v.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(statusAgo(v.$3)),
                      ),
                  ]),
                ),
              const SizedBox(height: 8),
            ]),
          );
        },
      ),
    );
    if (mounted) _resume();
  }

  void _next() {
    if (_i < widget.item.slides.length - 1) {
      setState(() => _i++);
      _restart();
      _markSeen();
    } else {
      if (!widget.mine) {
        widget.item.seen = true;
        AppState.instance.toggle(() {});
      }
      if (mounted) Navigator.pop(context);
    }
  }

  void _prev() {
    if (_i > 0) {
      setState(() => _i--);
      _restart();
    } else {
      _restart(); // first story: just restart it
    }
  }

  Future<void> _delete() async {
    _pause();
    final slide = widget.item.slides[_i];
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete this story?'),
        content: const Text('It will be removed for everyone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete', style: TextStyle(color: Color(0xFFE5392F)))),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      _resume();
      return;
    }
    AppState.instance.deleteMyStatus(slide);
    if (widget.item.slides.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() => _i = _i.clamp(0, widget.item.slides.length - 1));
    _restart();
  }

  @override
  void dispose() {
    _audio.dispose();
    _c.dispose();
    _reply.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final slide = it.slides[_i];
    final bg = Color(slide.bg);
    final shade = [Shadow(blurRadius: 8, color: Colors.black.withOpacity(0.5))];
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => d.globalPosition.dx < MediaQuery.of(context).size.width * 0.35 ? _prev() : _next(),
        onLongPressStart: (_) => _pause(),
        onLongPressEnd: (_) => _resume(),
        child: SafeArea(
          top: false,
          child: Column(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
                child: Stack(fit: StackFit.expand, children: [
                  AnimatedSwitcher(
                    duration: Mitti.medium,
                    layoutBuilder: (now, before) => Stack(fit: StackFit.expand, children: [...before, if (now != null) now]),
                    child: slide.isPhoto
                        ? Stack(key: ValueKey('p$_i'), fit: StackFit.expand, children: [
                            // The whole photo is always visible; its own colours fill the rest.
                            ImageFiltered(
                              imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36, tileMode: TileMode.clamp),
                              child: Image.file(File(slide.imagePath!), fit: BoxFit.cover, cacheWidth: 90),
                            ),
                            const ColoredBox(color: Color(0x59000000)),
                            Image.file(File(slide.imagePath!), fit: BoxFit.contain, filterQuality: FilterQuality.high),
                          ])
                        : Container(
                            key: ValueKey('t$_i'),
                            decoration: BoxDecoration(gradient: storyGradient(bg)),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.all(28),
                            child: Text(slide.text ?? '',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w600, letterSpacing: -1, height: 1.2)),
                          ),
                  ),
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000), Color(0x00000000), Color(0x99000000)], stops: [0, 0.2, 0.72, 1]),
                      ),
                    ),
                  ),
                  if (slide.isPhoto && (slide.caption ?? '').isNotEmpty)
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 26,
                      child: Text(slide.caption!, textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 19, height: 1.3, letterSpacing: -0.4, fontWeight: FontWeight.w600, shadows: shade)),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: MediaQuery.of(context).padding.top + 8,
                    child: Column(children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: AnimatedBuilder(
                          animation: _c,
                          builder: (_, __) => Row(
                            children: List.generate(it.slides.length, (k) {
                              final v = k < _i ? 1.0 : (k == _i ? _c.value : 0.0);
                              return Expanded(
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 2),
                                  height: 3,
                                  decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(2)),
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: v,
                                    child: Container(decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2))),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 6, 0),
                        child: Row(children: [
                          Avatar(initials: it.initials, colorIndex: it.colorIndex, size: 42, photo: widget.mine ? AppState.instance.myPhoto : ownerPhoto(it)),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 16.5, letterSpacing: -0.35, fontWeight: FontWeight.w600, shadows: shade)),
                              Text(
                                '${widget.mine ? statusAgo(slide.at) : it.when}${slide.audio != null ? '   ♪ ${slide.audio!['name'] ?? 'Song'}' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 13.5, shadows: shade),
                              ),
                            ]),
                          ),
                          if (widget.mine) IconButton(onPressed: _delete, tooltip: 'Delete', icon: Icon(Icons.delete_outline_rounded, color: Colors.white, shadows: shade)),
                          IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: Icon(Icons.close_rounded, color: Colors.white, shadows: shade)),
                        ]),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 14),
            if (widget.mine)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                child: slide.uploading
                    ? const Text('Sending…', style: TextStyle(color: Colors.white70))
                    : slide.failed
                        ? const Text("Couldn't send this update", style: TextStyle(color: Colors.white70))
                        : ListenableBuilder(
                            listenable: AppState.instance,
                            builder: (_, __) => TextButton.icon(
                              onPressed: slide.remoteId == null ? null : _showViews,
                              icon: const Icon(Icons.visibility_outlined, color: Colors.white),
                              label: Text('${slide.viewCount} ${slide.viewCount == 1 ? 'view' : 'views'}', style: const TextStyle(color: Colors.white)),
                            ),
                          ),
              ),
            if (!widget.mine && widget.item.ownerId != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  for (final e in const ['😂', '😮', '😍', '😢', '👏', '🔥'])
                    GestureDetector(
                      onTap: () {
                        StatusService.instance.reply(widget.item, slide, e);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e sent'), duration: const Duration(seconds: 1)));
                      },
                      child: Text(e, style: const TextStyle(fontSize: 30)),
                    ),
                ]),
              ),
            if (!widget.mine)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _reply,
                    onTap: () => _pause(),
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Reply to ${it.name.split(' ').first}',
                      hintStyle: const TextStyle(color: Colors.white70),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: const BorderSide(color: Colors.white38)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: const BorderSide(color: Colors.white)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () {
                    final text = _reply.text.trim();
                    if (text.isEmpty) return;
                    _reply.clear();
                    FocusScope.of(context).unfocus();
                    if (widget.item.ownerId != null) {
                      StatusService.instance.reply(widget.item, slide, text);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reply sent')));
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reply sent (demo)')));
                    }
                    _resume();
                  },
                  icon: const Icon(Icons.send_rounded, color: Colors.white),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Create a text status: type, pick a colour, post.
class TextStatusScreen extends StatefulWidget {
  const TextStatusScreen({super.key});
  @override
  State<TextStatusScreen> createState() => _TextStatusScreenState();
}

class _TextStatusScreenState extends State<TextStatusScreen> {
  final _ctrl = TextEditingController();
  int _color = 0;
  Map<String, dynamic>? _song;
  Set<String> _mentions = {};
  static const _colors = [0xFFD9482B, 0xFF1C1C1F, 0xFF1F7A5C, 0xFF2B4FB8, 0xFFB5651D, 0xFF7446B8];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: Mitti.medium,
      color: Color(_colors[_color]),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          foregroundColor: Colors.white,
          leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
          actions: [
            IconButton(
              tooltip: 'Mention',
              icon: Icon(Icons.alternate_email_rounded, color: _mentions.isEmpty ? Colors.white : Colors.amberAccent),
              onPressed: () async {
                final r = await pickMentions(context, _mentions);
                if (r != null) setState(() => _mentions = r);
              },
            ),
            IconButton(
              tooltip: 'Add music',
              icon: Icon(_song == null ? Icons.music_note_outlined : Icons.music_note_rounded),
              onPressed: () async {
                final r = await pickStatusAudio(context);
                if (r != null) setState(() => _song = r);
              },
            ),
          ],
        ),
        body: SafeArea(
          child: Column(children: [
            if (_song != null)
              InputChip(
                avatar: const Icon(Icons.music_note_rounded, size: 18),
                label: Text('${_song!['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                onDeleted: () => setState(() => _song = null),
              ),
            if (_mentions.isNotEmpty) MentionChips(ids: _mentions, onRemove: (u) => setState(() => _mentions = {..._mentions}..remove(u))),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: TextField(
                    controller: _ctrl,
                    autofocus: true,
                    maxLines: null,
                    textAlign: TextAlign.center,
                    cursorColor: Colors.white,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w700),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Type a story…',
                      hintStyle: TextStyle(color: Colors.white60),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 56,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < _colors.length; i++)
                    GestureDetector(
                      onTap: () => setState(() => _color = i),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: Color(_colors[i]),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: i == _color ? 3 : 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(children: [
                const Expanded(
                  child: Text('Visible to my contacts · 24 hours', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                ),
                FloatingActionButton(
                  backgroundColor: Colors.white,
                  foregroundColor: brandColor,
                  onPressed: _ctrl.text.trim().isEmpty
                      ? null
                      : () {
                          final st = StatusSlide.text(_ctrl.text.trim(), _colors[_color]);
                          if (_song != null) {
                            st.audioPath = _song!['path'] as String;
                            st.audio = {'start': _song!['start'], 'dur': _song!['dur'], 'name': _song!['name']};
                          }
                          st.mentions = {..._mentions};
                          AppState.instance.addMyStatus(st);
                          Navigator.pop(context);
                        },
                  child: const Icon(Icons.send_rounded),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}



/// Choose camera or gallery, then preview + caption + post.
Future<void> pickPhotoStatus(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: Icon(Icons.photo_camera_outlined, color: ctx.primary),
          title: const Text('Take photo'),
          onTap: () => Navigator.pop(ctx, ImageSource.camera),
        ),
        ListTile(
          leading: Icon(Icons.photo_library_outlined, color: ctx.primary),
          title: const Text('Choose from gallery'),
          onTap: () => Navigator.pop(ctx, ImageSource.gallery),
        ),
        ListTile(
          leading: Icon(Icons.text_fields_rounded, color: ctx.primary),
          title: const Text('Text story'),
          onTap: () {
            Navigator.pop(ctx);
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TextStatusScreen()));
          },
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (source == null) return;
  XFile? file;
  try {
    if (source == ImageSource.gallery) {
      // Several photos: each becomes its own status.
      final many = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 82, limit: 10);
      if (many.isEmpty || !context.mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PhotoStatusScreen(paths: [for (final f in many) f.path])));
      return;
    }
    file = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 82);
  } catch (_) {
    if (context.mounted) showComingSoon(context, 'Camera permission needed');
    return;
  }
  if (file == null || !context.mounted) return;
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => PhotoStatusScreen(paths: [file!.path])));
}

String statusAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return 'yesterday';
}

/// Small round preview of a status slide (photo or coloured text).
class StatusThumb extends StatelessWidget {
  final StatusSlide slide;
  final double size;
  const StatusThumb({super.key, required this.slide, this.size = 44});
  @override
  Widget build(BuildContext context) {
    if (slide.isPhoto) {
      return ClipOval(child: Image.file(File(slide.imagePath!), width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round()));
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: Color(slide.bg), shape: BoxShape.circle),
      child: Text(slide.text ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white, fontSize: size * 0.16, fontWeight: FontWeight.w700, height: 1.1)),
    );
  }
}

/// List of my own updates with delete buttons.
void showMyUpdates(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => ListenableBuilder(
      listenable: AppState.instance,
      builder: (sheet, _) {
        final s = AppState.instance;
        final list = s.myStatuses.reversed.toList();
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(alignment: Alignment.centerLeft, child: Text('My updates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            ),
            if (list.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Text('No stories yet')),
            for (final st in list)
              ListTile(
                leading: StatusThumb(slide: st, size: 44),
                title: Text(st.isPhoto ? ((st.caption ?? '').isEmpty ? 'Photo' : st.caption!) : (st.text ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(st.uploading
                    ? 'Sending…'
                    : st.failed
                        ? (StatusService.instance.lastError ?? "Couldn't send")
                        : '${statusAgo(st.at)} · ${st.viewCount} ${st.viewCount == 1 ? 'view' : 'views'}'),
                onTap: st.failed ? () => StatusService.instance.post(st) : null,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (st.failed)
                    IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: 'Retry', onPressed: () => StatusService.instance.post(st)),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE5392F)),
                    tooltip: 'Delete',
                    onPressed: () => s.deleteMyStatus(st),
                  ),
                ]),
              ),
            ListTile(
              leading: CircleAvatar(backgroundColor: sheet.primary, child: const Icon(Icons.add_rounded, color: Colors.white)),
              title: const Text('Add to your story', style: TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(sheet);
                pickPhotoStatus(context);
              },
            ),
            const SizedBox(height: 8),
          ]),
        );
      },
    ),
  );
}


/// Pick people to @mention in a status. They get a note in their chat with you.
Future<Set<String>?> pickMentions(BuildContext context, Set<String> current) async {
  final people = AppState.instance.chats.where((c) => c.peerId != null && c.isReal && !c.isNotes && !c.isBroadcast).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final picked = {...current};
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    builder: (sh) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 2),
              child: Align(alignment: Alignment.centerLeft, child: Text('Mention people', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text("They'll be told in their chat with you, and can see this story", style: TextStyle(fontSize: 12.5, color: ctx.bc.muted)),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final c in people)
                  CheckboxListTile(
                    value: picked.contains(c.peerId),
                    onChanged: (v) => set(() => v == true ? picked.add(c.peerId!) : picked.remove(c.peerId)),
                    secondary: Avatar(initials: c.initials, colorIndex: c.colorIndex, photo: c.photo, size: 40),
                    title: Text(c.name),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
              child: FilledButton(onPressed: () => Navigator.pop(sh, picked), child: const Text('Done')),
            ),
          ]),
        ),
      ),
    ),
  );
}

class MentionChips extends StatelessWidget {
  final Set<String> ids;
  final void Function(String) onRemove;
  const MentionChips({super.key, required this.ids, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(spacing: 6, runSpacing: 4, alignment: WrapAlignment.center, children: [
        for (final u in ids)
          InputChip(
            avatar: const Icon(Icons.alternate_email_rounded, size: 16),
            label: Text(Messenger.instance.nameFor(u)),
            onDeleted: () => onRemove(u),
          ),
      ]),
    );
  }
}

/// Opens the status a chat reply or mention was about. Mentions from older versions
/// have no id: then it is the one [owner] posted around [near].
Future<void> openRepliedStatus(BuildContext context, String id, {String? owner, DateTime? near}) async {
  bool same(StatusSlide x) => x.remoteId == id || (id.isEmpty && near != null && x.at.difference(near).abs() < const Duration(minutes: 5));
  StatusViewer? find() {
    final s = AppState.instance;
    for (final x in s.myStatuses) {
      if (owner == null && same(x)) return StatusViewer(item: StatusItem('My story', 'M', 2, '', [x], seen: true), mine: true);
    }
    for (final i in s.statuses) {
      if (id.isEmpty && i.ownerId != owner) continue;
      for (final x in i.slides) {
        if (same(x)) return StatusViewer(item: StatusItem(i.name, i.initials, i.colorIndex, i.when, [x], seen: x.seen, ownerId: i.ownerId));
      }
    }
    return null;
  }

  var page = find();
  if (page == null) {
    await StatusService.instance.refresh();
    page = find();
  }
  if (!context.mounted) return;
  if (page == null) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Story no longer available')));
    return;
  }
  final found = page;
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => found));
}
