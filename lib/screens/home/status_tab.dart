import '../../widgets/dust.dart';
import 'status_editor.dart';
import 'dart:async';
import 'dart:math' as math;

import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import '../../data/story_film.dart';
import 'package:video_player/video_player.dart';
import 'status_video.dart';
import '../../data/messenger.dart';
import '../../data/channels.dart';
import '../../config.dart';
import 'channels_ui.dart';
import 'reshare_screen.dart';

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
        final cards = <Widget>[const _MyCard(), for (final st in [...fresh, ...seen]) StoryCard(item: st), if (hiddenList.isNotEmpty) const _HiddenCard()];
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
                RoundIconButton(icon: Icons.photo_camera_rounded, tooltip: 'Photo or video story', strong: true, onTap: () => pickPhotoStatus(context)),
              ]),
              const SizedBox(height: 20),
              SizedBox(
                height: 192,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: cards.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 9),
                  itemBuilder: (_, i) => SizedBox(width: 108, child: cards[i]),
                ),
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
    final bc = context.bc;
    return Scaffold(
      appBar: AppBar(title: const Text('Hidden stories'), shape: Border(bottom: BorderSide(color: bc.line, width: 0.8))),
      body: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final list = s.statuses.where((x) => x.ownerId != null && s.hiddenStatus.contains(x.ownerId) && x.slides.isNotEmpty).toList();
          if (list.isEmpty) return const Center(child: Text('No hidden stories'));
          return ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
            for (final st in list)
              InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: st))),
                onLongPress: () => askHideStatus(context, st), // offers Unhide
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
                  child: Row(children: [
                    // What they posted, not their photo; one piece of ring per story.
                    _Ring(seen: [for (final x in st.slides) x.seen], segments: st.slides.length, active: true, child: StatusThumb(slide: st.slides.firstWhere((x) => !x.seen, orElse: () => st.slides.last), size: 54)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(st.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17.5, letterSpacing: -0.35, fontWeight: FontWeight.w500, color: bc.text)),
                        const SizedBox(height: 2),
                        Text(st.when, style: TextStyle(fontSize: 14.5, color: bc.muted)),
                      ]),
                    ),
                  ]),
                ),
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
    final picture = Image(image: ResizeImage(FileImage(File(slide.imagePath!)), width: 500), fit: BoxFit.cover, errorBuilder: (_, __, ___) => words);
    if (!slide.isVideo) return picture;
    return Stack(fit: StackFit.expand, children: [picture, const Center(child: Icon(Icons.play_arrow_rounded, size: 40, color: Colors.white, shadows: [Shadow(blurRadius: 12, color: Colors.black54)]))]);
  }
}

/// A story's colour with light at the top and depth at the bottom.
Gradient storyGradient(Color c) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color.lerp(c, Colors.white, 0.10)!, Color.lerp(c, Colors.black, 0.18)!, Color.lerp(c, Colors.black, 0.62)!],
      stops: const [0, 0.45, 1],
    );

Widget _cardFrame({required Widget art, required List<Widget> over, VoidCallback? onTap, VoidCallback? onLongPress}) => GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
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

const _cardName = TextStyle(fontSize: 14.5, height: 1.2, letterSpacing: -0.25, color: Colors.white, fontWeight: FontWeight.w600);

/// First card: add a story, or see my own (+ adds more, long-press manages).
class _MyCard extends StatelessWidget {
  const _MyCard();
  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    final bc = context.bc;
    final name = s.name.isEmpty ? 'You' : s.name;
    final mine = s.myStatuses;
    Widget add(double size) => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: context.primary, shape: BoxShape.circle, border: Border.all(color: mine.isEmpty ? bc.surface : Colors.white, width: 2.5)),
          child: Icon(Icons.add_rounded, size: size * 0.62, color: context.onPrimary),
        );
    if (mine.isEmpty) {
      return Semantics(
        button: true,
        label: 'Add story',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => pickPhotoStatus(context),
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), color: bc.surface, border: Border.all(color: bc.line)),
            padding: const EdgeInsets.fromLTRB(6, 30, 6, 13),
            child: Column(children: [
              Stack(clipBehavior: Clip.none, children: [
                Avatar(initials: name[0].toUpperCase(), colorIndex: 2, size: 54, photo: s.myPhoto),
                Positioned(right: -8, bottom: -5, child: add(27)),
              ]),
              const Spacer(),
              Text('Add\nstory', textAlign: TextAlign.center, maxLines: 2, style: _cardName.copyWith(color: bc.text, fontWeight: FontWeight.w500)),
            ]),
          ),
        ),
      );
    }
    final label = mine.any((x) => x.uploading)
        ? 'Sending…'
        : mine.any((x) => x.failed)
            ? 'Not sent, hold'
            : 'My story';
    return _cardFrame(
      art: _StoryArt(slide: mine.last, textSize: 12.5),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: StatusItem(name, name[0], 2, 'My story', mine), mine: true))),
      onLongPress: () => showMyUpdates(context),
      over: [
        Positioned(left: 8, top: 8, child: _Ring(segments: mine.length, active: true, color: Colors.white, child: Avatar(initials: name[0].toUpperCase(), colorIndex: 2, size: 40, photo: s.myPhoto))),
        Positioned(
          right: 7,
          top: 7,
          child: Semantics(button: true, label: 'Add to your story', child: GestureDetector(onTap: () => pickPhotoStatus(context), child: add(29))),
        ),
        Positioned(left: 11, right: 8, bottom: 11, child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: _cardName)),
      ],
    );
  }
}

class StoryCard extends StatelessWidget {
  final StatusItem item;
  const StoryCard({super.key, required this.item});
  @override
  Widget build(BuildContext context) => _cardFrame(
        art: _StoryArt(slide: item.slides.firstWhere((x) => !x.seen, orElse: () => item.slides.first), textSize: 12.5),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: item))),
        onLongPress: () => askHideStatus(context, item),
        over: [
          Positioned(
            left: 8,
            top: 8,
            child: _Ring(
              seen: [for (final x in item.slides) x.seen || item.seen],
              segments: item.slides.length,
              active: true,
              color: context.bc.accent,
              child: Avatar(initials: item.initials, colorIndex: item.colorIndex, size: 40, photo: ownerPhoto(item)),
            ),
          ),
          Positioned(left: 11, right: 8, bottom: 11, child: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: _cardName)),
        ],
      );
}

/// Last card: the people whose stories I've hidden.
class _HiddenCard extends StatelessWidget {
  const _HiddenCard();
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HiddenUpdatesScreen())),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 18, 10, 13),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), color: bc.raised, border: Border.all(color: bc.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.visibility_off_outlined, size: 29, color: bc.muted),
            const Spacer(),
            Text('Hidden', style: _cardName.copyWith(color: bc.muted, fontWeight: FontWeight.w500)),
          ]),
        ),
      ),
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

class _StatusViewerState extends State<StatusViewer> with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));
  int _i = 0;
  final _reply = TextEditingController();
  late final FocusNode _focus = FocusNode()..addListener(() => _focus.hasFocus ? _pause() : (mounted ? _resume() : null));
  /// Another screen is on top.
  bool _hold = false;
  int _hearts = 0;

  final _audio = StatusAudioPlayer();

  // A video story. The line on top runs with it.
  VideoPlayerController? _film;
  StatusSlide? _filmOf;
  bool _loading = false, _broken = false;
  int _turn = 0;

  void _dropFilm() {
    final f = _film;
    _film = null;
    _filmOf = null;
    _loading = _broken = false;
    if (f == null) return;
    unawaited(f.pause()); // silent at once
    unawaited(f.dispose());
    unawaited(StoryFilm.awake(false));
  }

  void _noFilm() => setState(() {
        _loading = false;
        _broken = true;
      });

  Future<void> _playFilm(StatusSlide slide) async {
    final my = ++_turn;
    unawaited(_audio.stop());
    if (_filmOf == slide && _film != null) {
      _c.stop();
      _c.value = 0;
      await _film!.seekTo(Duration.zero);
      if (mounted && my == _turn) _resume();
      return;
    }
    _dropFilm();
    _loading = true;
    _c.stop();
    _c.value = 0;
    final path = await StoryFilm.file(slide);
    if (!mounted || my != _turn) return;
    final f = path == null ? null : VideoPlayerController.file(File(path));
    try {
      await f?.initialize();
    } catch (_) {
      unawaited(f?.dispose());
      if (mounted && my == _turn) _noFilm();
      return;
    }
    if (!mounted || my != _turn) {
      unawaited(f?.dispose());
      return;
    }
    if (f == null) return _noFilm();
    _c.duration = f.value.duration > const Duration(seconds: 1) ? f.value.duration : const Duration(seconds: 1);
    setState(() {
      _film = f;
      _filmOf = slide;
      _loading = false;
    });
    unawaited(StoryFilm.awake(true));
    _resume();
    // The one after it is on its way already.
    final next = _i + 1 < widget.item.slides.length ? widget.item.slides[_i + 1] : null;
    if (next != null && next.isVideo) unawaited(StoryFilm.file(next));
  }

  /// Behind another app the film stops, and so does the line.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => state == AppLifecycleState.resumed ? _resume() : _pause();

  // Two fingers: a closer look, for as long as they are on the screen. Not with a song playing.
  final _zoom = ValueNotifier<(double, Offset)>((1, Offset.zero));
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
    ..addListener(() {
      final (z, o) = _from;
      final v = 1 - Curves.easeOutCubic.transform(_back.value);
      _zoom.value = (1 + (z - 1) * v, o * v);
    });
  (double, Offset) _from = (1, Offset.zero);
  Offset? _grip;
  bool _zooming = false;

  void _pinch(ScaleUpdateDetails d, StatusSlide slide) {
    if (d.pointerCount < 2 || slide.audio != null) return;
    if (_grip == null) {
      _back.stop();
      _grip = d.localFocalPoint;
      setState(() => _zooming = true);
      _pause();
    }
    final z = d.scale.clamp(1.0, 5.0);
    // The point between the fingers stays between them.
    _zoom.value = (z, d.localFocalPoint - _grip! * z);
  }

  void _pinchEnd() {
    if (_grip == null) return;
    _grip = null;
    _from = _zoom.value;
    _back.forward(from: 0);
    setState(() => _zooming = false);
    _resume();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    if (slide.isVideo) return _playFilm(slide);
    _turn++;
    _dropFilm();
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
    _film?.pause();
  }

  void _resume() {
    if (_hold || _zooming || _focus.hasFocus || _loading || _broken) return;
    final f = _film;
    if (f != null) {
      f.play();
      final all = f.value.duration.inMilliseconds;
      if (all > 0) _c.value = (f.value.position.inMilliseconds / all).clamp(0.0, 0.99);
    }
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
                  child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Text('Viewed by ${slide.viewCount}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    if (slide.likes > 0)
                      Padding(padding: const EdgeInsets.only(left: 12), child: Text('${slide.likes} ${slide.likes == 1 ? 'like' : 'likes'}', style: TextStyle(fontSize: 14.5, color: sheet.bc.muted))),
                  ]),
                ),
              ),
              if (list.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Text('No views yet'))
              else
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final v in list)
                      ListTile(
                        leading: Avatar(initials: v.name.isEmpty ? '#' : v.name[0].toUpperCase(), colorIndex: v.name.length % 7, size: 44, photo: v.photo),
                        title: Text(v.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(v.reshared ? 'Reshared to their story' : statusAgo(v.at)),
                        trailing: v.liked ? const Icon(Icons.favorite_rounded, color: _heart, semanticLabel: 'Liked') : null,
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
    Dust.burst('story');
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
    WidgetsBinding.instance.removeObserver(this);
    _turn++;
    _dropFilm();
    _audio.dispose();
    _back.dispose();
    _zoom.dispose();
    _c.dispose();
    _reply.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final slide = it.slides[_i];
    final bg = Color(slide.bg);
    final shade = [Shadow(blurRadius: 8, color: Colors.black.withOpacity(0.5))];
    final line = Text.rich(
      TextSpan(children: [
        TextSpan(text: widget.mine ? statusAgo(slide.at) : it.when),
        for (final (icon, text) in [
          if (slide.reshared) (Icons.repeat_rounded, 'Reshared from mention'),
          if (slide.mentionsMe) (Icons.alternate_email_rounded, 'Mentioned you'),
        ]) ...[
          const TextSpan(text: ' • '),
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(icon, size: 16, color: Colors.white, shadows: shade)),
          TextSpan(text: ' $text'),
        ],
        if (slide.audio != null) TextSpan(text: '   ♪ ${slide.audio!['name'] ?? 'Song'}'),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 13.5, shadows: shade),
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _focus.hasFocus ? _focus.unfocus() : d.globalPosition.dx < MediaQuery.of(context).size.width * 0.35 ? _prev() : _next(),
        onLongPressStart: (_) => _pause(),
        onLongPressEnd: (_) => _resume(),
        onScaleUpdate: (d) => _pinch(d, slide),
        onScaleEnd: (_) => _pinchEnd(),
        child: SafeArea(
          top: false,
          child: Column(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
                child: Stack(fit: StackFit.expand, children: [
                  ValueListenableBuilder<(double, Offset)>(
                    valueListenable: _zoom,
                    builder: (_, z, child) => Transform(transform: Matrix4.translationValues(z.$2.dx, z.$2.dy, 0)..multiply(Matrix4.diagonal3Values(z.$1, z.$1, 1)), child: child),
                    child: Dustable(id: 'story', child: AnimatedSwitcher(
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
                            if (_film != null && _filmOf == slide)
                              Center(child: AspectRatio(aspectRatio: _film!.value.aspectRatio, child: VideoPlayer(_film!)))
                            else if (slide.isVideo && _broken)
                              const Center(child: Text("Couldn't load this video", style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)))
                            else if (slide.isVideo)
                              Center(
                                child: ValueListenableBuilder<double?>(
                                  valueListenable: slide.progress,
                                  builder: (_, p, __) => SizedBox(width: 46, height: 46, child: CircularProgressIndicator(value: slide.uploading ? null : p, strokeWidth: 3.5, color: Colors.white, semanticsLabel: 'Loading video')),
                                ),
                              ),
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
                  ))),
                  if (!_zooming) const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000), Color(0x00000000), Color(0x99000000)], stops: [0, 0.2, 0.72, 1]),
                      ),
                    ),
                  ),
                  if (!_zooming && slide.isPhoto && (slide.caption ?? '').isNotEmpty)
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 26,
                      child: Text(slide.caption!, textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 19, height: 1.3, letterSpacing: -0.4, fontWeight: FontWeight.w600, shadows: shade)),
                    ),
                  if (_hearts > 0) _HeartBurst(key: ValueKey(_hearts)),
                  if (!_zooming) Positioned(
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
                              if (slide.audio == null)
                                FittedBox(fit: BoxFit.scaleDown, child: line)
                              else
                                line,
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
                    ? StorySending(slide: slide, style: const TextStyle(color: Colors.white70))
                    : slide.failed
                        ? const Text("Couldn't send this update", style: TextStyle(color: Colors.white70))
                        : ListenableBuilder(
                            listenable: AppState.instance,
                            builder: (_, __) => TextButton(
                              onPressed: slide.remoteId == null ? null : _showViews,
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                const Icon(Icons.visibility_outlined, size: 21, color: Colors.white),
                                const SizedBox(width: 8),
                                Text('${slide.viewCount} ${slide.viewCount == 1 ? 'view' : 'views'}', style: const TextStyle(color: Colors.white)),
                                // The likes are in there, with who gave them.
                              ]),
                            ),
                          ),
              ),
            if (!widget.mine) _answerBar(slide),
          ]),
        ),
      ),
    );
  }

  void _emoji(StatusSlide slide, String e) {
    _focus.unfocus();
    if (widget.item.ownerId != null) StatusService.instance.reply(widget.item, slide, e);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e sent'), duration: const Duration(seconds: 1)));
  }

  void _send(StatusSlide slide) {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    _reply.clear();
    _focus.unfocus();
    if (widget.item.ownerId != null) StatusService.instance.reply(widget.item, slide, text);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reply sent')));
  }

  void _like(StatusSlide slide) {
    final on = !slide.liked;
    unawaited(HapticFeedback.mediumImpact());
    if (slide.remoteId == null) {
      setState(() => slide.liked = on); // demo
    } else {
      unawaited(StatusService.instance.like(slide, on));
    }
    if (on && !MediaQuery.of(context).disableAnimations) setState(() => _hearts++);
  }

  Future<void> _reshare(StatusSlide slide) async {
    _hold = true;
    _pause();
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ReshareScreen(slide: slide)));
    if (!mounted) return;
    _hold = false;
    _resume();
    if (done == true) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to your story')));
  }

  /// Reply with quick emojis inside, like, and reshare when I'm mentioned and may.
  Widget _answerBar(StatusSlide slide) {
    Widget round(IconData icon, String label, Color color, Color bg, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(left: 9),
          child: Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: Material(
              color: bg,
              shape: const CircleBorder(),
              child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 54, height: 54, child: Icon(icon, size: 26, color: color))),
            ),
          ),
        );
    Widget quick(String e) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _emoji(slide, e),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8), child: Text(e, style: const TextStyle(fontSize: 26, color: Colors.white))),
        );
    return ListenableBuilder(
      listenable: Listenable.merge([_focus, _reply, AppState.instance]),
      builder: (context, _) {
        final typing = _focus.hasFocus || _reply.text.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (typing && _reply.text.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [for (final e in const ['😂', '😮', '😍', '😢', '👏', '🔥']) quick(e)]),
              ),
            Row(children: [
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 54),
                  decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(27)),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _reply,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(color: Colors.white, fontSize: 16.5),
                        decoration: const InputDecoration(
                          hintText: 'Reply',
                          hintStyle: TextStyle(color: Color(0xD0FFFFFF)),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.fromLTRB(20, 15, 6, 15),
                        ),
                      ),
                    ),
                    if (typing)
                      IconButton(tooltip: 'Send', onPressed: _reply.text.trim().isEmpty ? null : () => _send(slide), icon: Icon(Icons.send_rounded, color: _reply.text.trim().isEmpty ? Colors.white38 : Colors.white))
                    else ...[quick('😂'), quick('😍')],
                    const SizedBox(width: 9),
                  ]),
                ),
              ),
              if (!typing)
                round(slide.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, slide.liked ? 'Unlike' : 'Like', slide.liked ? _heart : Colors.white, slide.liked ? _heart.withOpacity(0.2) : const Color(0x1FFFFFFF),
                    () => _like(slide)),
              if (!typing && slide.canReshare) round(Icons.repeat_rounded, 'Add to my story', Colors.white, brandColor, () => _reshare(slide)),
            ]),
          ]),
        );
      },
    );
  }
}

const _heart = Color(0xFFFF4D5E);

/// A big heart with a few small ones, once per like.
class _HeartBurst extends StatelessWidget {
  const _HeartBurst({super.key});
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1000),
          builder: (_, t, __) {
            if (t >= 1) return const SizedBox.shrink();
            final grow = Curves.elasticOut.transform((t / 0.6).clamp(0.0, 1.0));
            final gone = ((t - 0.65) / 0.35).clamp(0.0, 1.0);
            final fly = Curves.easeOut.transform(t);
            return Opacity(
              opacity: 1 - gone,
              child: Stack(alignment: Alignment.center, children: [
                for (final (x, y, size, turn) in const [(-78.0, -52.0, 26.0, -0.3), (62.0, -66.0, 32.0, 0.28), (78.0, 26.0, 22.0, 0.4), (-88.0, 34.0, 20.0, -0.45)])
                  Transform.translate(offset: Offset(x, y - 30 * fly) * (0.4 + 0.6 * fly), child: Transform.rotate(angle: turn, child: Icon(Icons.favorite_rounded, size: size, color: _heart.withOpacity(0.85)))),
                Transform.scale(scale: grow, child: const Icon(Icons.favorite_rounded, size: 124, color: _heart, shadows: [Shadow(blurRadius: 24, offset: Offset(0, 8), color: Color(0x66000000))])),
              ]),
            );
          },
        ),
      );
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
  static const _colors = [0xFFC8553D, 0xFF2A211C, 0xFF1F7A5C, 0xFF2B4FB8, 0xFFB5651D, 0xFF7446B8];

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
  var film = false;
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
          leading: Icon(Icons.videocam_outlined, color: ctx.primary),
          title: const Text('Record video'),
          onTap: () {
            film = true;
            Navigator.pop(ctx, ImageSource.camera);
          },
        ),
        ListTile(
          leading: Icon(Icons.photo_library_outlined, color: ctx.primary),
          title: const Text('Choose from gallery'),
          subtitle: const Text('Photos, and videos up to 3 minutes'),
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
      // Several photos: each becomes its own status. Videos come after them, one by one.
      final many = await ImagePicker().pickMultipleMedia(maxWidth: 1600, imageQuality: 82, limit: 10);
      final (photos, films) = splitPicked(many);
      if (photos.isNotEmpty && context.mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PhotoStatusScreen(paths: photos)));
      for (final f in films) {
        if (!context.mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoStatusScreen(path: f)));
      }
      return;
    }
    if (film) {
      final f = await ImagePicker().pickVideo(source: source, maxDuration: StoryFilm.longest);
      if (f != null && context.mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoStatusScreen(path: f.path)));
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
      return ClipOval(
        child: Stack(alignment: Alignment.center, children: [
          Image.file(File(slide.imagePath!), width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round()),
          if (slide.isVideo) const Icon(Icons.play_arrow_rounded, color: Colors.white),
        ]),
      );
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
              Dustable(key: ObjectKey(st), id: 'my:${identityHashCode(st)}', child: ListTile(
                leading: StatusThumb(slide: st, size: 44),
                title: Text(st.isPhoto ? ((st.caption ?? '').isEmpty ? st.kindName : st.caption!) : (st.text ?? ''), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: st.uploading ? StorySending(slide: st) : Text(st.failed
                        ? (StatusService.instance.lastError ?? "Couldn't send")
                        : '${statusAgo(st.at)} · ${st.viewCount} ${st.viewCount == 1 ? 'view' : 'views'}'),
                onTap: st.failed ? () => StatusService.instance.post(st) : null,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (st.failed)
                    IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: 'Retry', onPressed: () => StatusService.instance.post(st)),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE5392F)),
                    tooltip: 'Delete',
                    onPressed: () {
                      Dust.burst('my:${identityHashCode(st)}');
                      s.deleteMyStatus(st);
                    },
                  ),
                ]),
              )),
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
              child: Text(AppState.instance.statusAllowSharing ? "They'll be told in their chat with you, and can add this story to theirs" : "They'll be told in their chat with you, and can see this story", style: TextStyle(fontSize: 12.5, color: ctx.bc.muted)),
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

  // A story lasts 24 hours, and the answer to it is never older than the story.
  final over = near != null && DateTime.now().difference(near) > const Duration(hours: 24);
  var page = find();
  var sure = true;
  if (page == null && !over) {
    sure = await StatusService.instance.load(id, () => (page = find()) != null);
  }
  if (!context.mounted) return;
  if (page == null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sure ? 'Story no longer available' : "Couldn't open the story. Check your internet and try again.")));
    return;
  }
  final found = page!;
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => found));
}

/// Something in a chat that opens a story. While the story is on its way, a small circle turns on its picture.
class StoryLink extends StatefulWidget {
  final Future<void> Function() open;
  final Widget child;
  const StoryLink({super.key, required this.open, required this.child});

  /// The picture inside [child] where the circle goes.
  static Widget wait(Widget picture) => Builder(builder: (context) {
        final busy = context.dependOnInheritedWidgetOfExactType<_StoryWait>()?.busy ?? false;
        return Stack(alignment: Alignment.center, children: [
          picture,
          if (busy)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x66000000),
                child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white, semanticsLabel: 'Opening story'))),
              ),
            ),
        ]);
      });

  @override
  State<StoryLink> createState() => _StoryLinkState();
}

class _StoryLinkState extends State<StoryLink> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.open();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: _StoryWait(busy: _busy, child: widget.child),
      );
}

class _StoryWait extends InheritedWidget {
  final bool busy;
  const _StoryWait({required this.busy, required super.child});
  @override
  bool updateShouldNotify(_StoryWait old) => old.busy != busy;
}
