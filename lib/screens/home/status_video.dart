import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../data/app_state.dart';
import '../../data/media.dart';
import '../../data/models.dart';
import '../../data/story_film.dart';
import '../../theme/palettes.dart';
import 'status_privacy_screen.dart';
import 'status_tab.dart';

/// What was picked in the gallery: photos, videos.
(List<String>, List<String>) splitPicked(List<XFile> l) {
  bool film(XFile f) => f.mimeType?.startsWith('video/') ?? const {'mp4', 'mov', 'm4v', '3gp', 'webm', 'mkv', 'avi'}.contains(MediaFiles.ext(f.path));
  return ([for (final f in l) if (!film(f)) f.path], [for (final f in l) if (film(f)) f.path]);
}

/// "Sending…", with how far a video is.
class StorySending extends StatelessWidget {
  final StatusSlide slide;
  final TextStyle? style;
  const StorySending({super.key, required this.slide, this.style});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double?>(
        valueListenable: slide.progress,
        builder: (_, p, __) => Text(p == null ? 'Sending…' : 'Sending… ${(p * 100).floor()}%', style: style),
      );
}

/// New video story: choose the part, say something, post.
class VideoStatusScreen extends StatefulWidget {
  final String path;
  const VideoStatusScreen({super.key, required this.path});
  @override
  State<VideoStatusScreen> createState() => _VideoStatusScreenState();
}

class _VideoStatusScreenState extends State<VideoStatusScreen> {
  late final VideoPlayerController _v = VideoPlayerController.file(File(widget.path));
  final _caption = TextEditingController();
  Set<String> _mentions = {};
  final _frames = <Uint8List?>[];
  Duration _all = Duration.zero, _from = Duration.zero, _to = Duration.zero;
  bool _mute = false, _sending = false, _broken = false, _wasPlaying = true;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await _v.initialize();
    } catch (_) {
      if (mounted) setState(() => _broken = true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _all = _v.value.duration;
      _to = _all > StoryFilm.longest ? StoryFilm.longest : _all;
      if (_all < const Duration(milliseconds: 500)) _broken = true;
    });
    if (_broken) return;
    _v.addListener(_round);
    unawaited(_v.play());
    unawaited(StoryFilm.awake(true));
    for (var i = 0; i < 8 && mounted; i++) {
      final f = await StoryFilm.frame(widget.path, _all * ((i + 0.5) / 8), side: 120, quality: 60);
      if (mounted) setState(() => _frames.add(f));
    }
  }

  /// Only the chosen part, again and again.
  void _round() {
    if (!mounted) return;
    final p = _v.value.position;
    if (_v.value.isPlaying && (p >= _to || p < _from - const Duration(milliseconds: 700)) || _v.value.isCompleted) {
      unawaited(_v.seekTo(_from).then((_) => mounted && _wasPlaying && !_sending ? _v.play() : null));
    }
    setState(() {});
  }

  @override
  void dispose() {
    unawaited(StoryFilm.awake(false));
    _v.dispose();
    _caption.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_caption.text.trim().isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Discard this story?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard')),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _send() async {
    if (_sending || _all == Duration.zero) return;
    setState(() => _sending = true);
    unawaited(_v.pause());
    final first = await StoryFilm.frame(widget.path, _from + const Duration(milliseconds: 100));
    if (first == null) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("This video can't be used. Try another one.")));
      return;
    }
    final f = File('${(await getApplicationDocumentsDirectory()).path}/status_edit_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await f.writeAsBytes(first, flush: true);
    final size = _v.value.size;
    AppState.instance.addMyStatus(StatusSlide.photo(f.path, caption: _caption.text.trim())
      ..videoPath = widget.path
      ..video = {
        'from': _from.inMilliseconds,
        'to': _to.inMilliseconds,
        'all': _all.inMilliseconds,
        'dur': (_to - _from).inMilliseconds,
        'w': size.width.round(),
        'h': size.height.round(),
        if (_mute) 'mute': true,
      }
      ..mentions = {..._mentions});
    if (mounted) Navigator.pop(context);
  }

  void _part(Duration from, Duration to, {required bool end}) {
    setState(() {
      _from = from;
      _to = to;
    });
    // Shows the picture under the finger.
    unawaited(_v.seekTo(end ? to - const Duration(milliseconds: 100) : from));
  }

  @override
  Widget build(BuildContext context) {
    final who = switch (AppState.instance.statusAudience) { 0 => 'My contacts', 1 => 'My contacts except…', 2 => 'Only some people', _ => 'Close friends' };
    final v = _v.value;
    Widget tool(IconData i, String tip, VoidCallback onTap) => IconButton(
          tooltip: tip,
          onPressed: _sending ? null : onTap,
          style: IconButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
          icon: Icon(i, size: 23),
        );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) => popped ? null : unawaited(_close()),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _wasPlaying = !v.isPlaying;
                      _wasPlaying ? _v.play() : _v.pause();
                    },
                    child: Center(
                      child: _broken
                          ? const Padding(padding: EdgeInsets.all(32), child: Text("This video can't be opened. Try another one.", textAlign: TextAlign.center, style: TextStyle(color: Colors.white)))
                          : !v.isInitialized
                              ? const CircularProgressIndicator()
                              : Stack(alignment: Alignment.center, children: [
                                  AspectRatio(aspectRatio: v.aspectRatio, child: VideoPlayer(_v)),
                                  if (!v.isPlaying && !_wasPlaying) const Icon(Icons.play_circle_fill_rounded, size: 68, color: Colors.white70),
                                ]),
                    ),
                  ),
                ),
                Positioned(
                  left: 6,
                  right: 8,
                  top: 6,
                  child: Row(children: [
                    tool(Icons.close_rounded, 'Discard', _close),
                    const Spacer(),
                    if (!_broken)
                      tool(_mute ? Icons.volume_off_rounded : Icons.volume_up_rounded, _mute ? 'Turn sound on' : 'Turn sound off', () {
                        setState(() => _mute = !_mute);
                        unawaited(_v.setVolume(_mute ? 0 : 1));
                      }),
                  ]),
                ),
              ]),
            ),
            if (_all > Duration.zero && !_broken)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: FilmStrip(
                  frames: _frames,
                  all: _all,
                  from: _from,
                  to: _to,
                  now: v.position,
                  onChanged: _part,
                  onStart: () => unawaited(_v.pause()),
                  onDone: () {
                    unawaited(_v.seekTo(_from).then((_) => mounted && _wasPlaying ? _v.play() : null));
                  },
                ),
              ),
            if (_mentions.isNotEmpty) MentionChips(ids: _mentions, onRemove: (u) => setState(() => _mentions = {..._mentions}..remove(u))),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: TextField(
                controller: _caption,
                maxLength: 200,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: 'Add a caption…',
                  hintStyle: const TextStyle(color: Colors.white60),
                  filled: true,
                  fillColor: const Color(0xFF222222),
                  contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
                  suffixIcon: IconButton(
                    tooltip: 'Mention',
                    color: _mentions.isEmpty ? Colors.white : brandColor,
                    icon: const Icon(Icons.alternate_email_rounded),
                    onPressed: () async {
                      final r = await pickMentions(context, _mentions);
                      if (r != null && mounted) setState(() => _mentions = r);
                    },
                  ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(children: [
                Flexible(
                  child: ActionChip(
                    avatar: const Icon(Icons.donut_large_rounded, size: 18, color: Colors.white),
                    backgroundColor: const Color(0xFF2A211E),
                    side: BorderSide.none,
                    label: Text('Story · $who', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StatusPrivacyScreen()));
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                const SizedBox(width: 12),
                const Spacer(),
                FloatingActionButton(
                  heroTag: 'st-send',
                  tooltip: 'Post story',
                  backgroundColor: brandColor,
                  foregroundColor: Colors.white,
                  onPressed: _broken || _all == Duration.zero ? null : _send,
                  child: _sending ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : const Icon(Icons.send_rounded),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The film as a row of pictures, with the part that is shared inside the frame.
/// Drag an end to make it shorter, or the middle to choose another part.
class FilmStrip extends StatefulWidget {
  final List<Uint8List?> frames;
  final Duration all, from, to, now;
  final void Function(Duration from, Duration to, {required bool end}) onChanged;
  final VoidCallback? onStart, onDone;
  const FilmStrip({super.key, required this.frames, required this.all, required this.from, required this.to, this.now = Duration.zero, required this.onChanged, this.onStart, this.onDone});

  static const shortest = Duration(seconds: 1);

  /// The part after moving its [grip] (-1 start, 0 all of it, 1 end) by [by].
  static (Duration, Duration) move(int grip, Duration from, Duration to, Duration by, Duration all) {
    Duration within(Duration x, Duration a, Duration b) => x < a ? a : (x > b ? (b < a ? a : b) : x);
    const most = StoryFilm.longest;
    final least = all < shortest ? all : shortest;
    if (grip < 0) return (within(from + by, to - most < Duration.zero ? Duration.zero : to - most, to - least), to);
    if (grip > 0) return (from, within(to + by, from + least, from + most > all ? all : from + most));
    final d = to - from, a = within(from + by, Duration.zero, all - d);
    return (a, a + d);
  }

  @override
  State<FilmStrip> createState() => _FilmStripState();
}

class _FilmStripState extends State<FilmStrip> {
  int _grip = 0;
  late Duration _a, _b;
  double _moved = 0;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    String t(Duration d) => MediaFiles.fmtDur(d.inSeconds);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth, all = w.all.inMilliseconds;
      double x(Duration d) => width * d.inMilliseconds / all;
      final a = x(w.from), b = x(w.to);
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          label: 'Shared part: ${t(w.from)} to ${t(w.to)}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (d) {
              final p = d.localPosition.dx;
              final (da, db) = ((p - a).abs(), (p - b).abs());
              // The nearer end; the middle when neither is close.
              _grip = da < 30 && da <= db ? -1 : (db < 30 ? 1 : 0);
              _a = w.from;
              _b = w.to;
              _moved = 0;
              w.onStart?.call();
            },
            onHorizontalDragUpdate: (d) {
              _moved += d.delta.dx;
              final (f, to) = FilmStrip.move(_grip, _a, _b, Duration(milliseconds: (_moved / width * all).round()), w.all);
              w.onChanged(f, to, end: _grip > 0);
            },
            onHorizontalDragEnd: (_) => w.onDone?.call(),
            child: SizedBox(
              height: 54,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (var i = 0; i < 8; i++)
                        Expanded(
                          child: i < w.frames.length && w.frames[i] != null ? Image.memory(w.frames[i]!, fit: BoxFit.cover, gaplessPlayback: true, cacheHeight: 160) : const ColoredBox(color: Color(0xFF2A211E)),
                        ),
                    ]),
                  ),
                ),
                Positioned(left: 0, width: a, top: 0, bottom: 0, child: const ColoredBox(color: Color(0xB3000000))),
                Positioned(left: b, right: 0, top: 0, bottom: 0, child: const ColoredBox(color: Color(0xB3000000))),
                if (w.now >= w.from && w.now <= w.to) Positioned(left: x(w.now) - 1, width: 2, top: 0, bottom: 0, child: const ColoredBox(color: Colors.white)),
                Positioned(
                  left: a,
                  width: b - a,
                  top: 0,
                  bottom: 0,
                  child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: brandColor, width: 3), borderRadius: BorderRadius.circular(12))),
                ),
                for (final p in [a, b - 14])
                  Positioned(
                    left: p,
                    width: 14,
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: brandColor, borderRadius: BorderRadius.circular(7)),
                      child: Center(child: Container(width: 2.5, height: 20, decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)))),
                    ),
                  ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 7),
        Row(children: [
          Text(t(w.to - w.from), style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          if (w.all > StoryFilm.longest) const Expanded(child: Text('Up to 3 minutes. Drag to choose the part.', textAlign: TextAlign.end, style: TextStyle(color: Colors.white70, fontSize: 13))),
        ]),
      ]);
    });
  }
}
