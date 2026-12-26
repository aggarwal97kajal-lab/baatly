import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../data/status_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/palettes.dart';
import 'status_audio.dart';
import 'status_privacy_screen.dart';
import 'status_tab.dart';

/// One pencil line. Points are 0..1 of the photo, so they fit any size.
class PhotoStroke {
  final Color color;
  final double width; // of the photo's width
  final List<Offset> points = [];
  PhotoStroke(this.color, this.width);
}

/// A text or emoji placed on the photo.
class PhotoLabel {
  String text;
  final bool emoji;
  Color color;
  /// Text on a filled box.
  bool boxed;
  Offset at = const Offset(0.5, 0.5);
  double scale = 1;
  double turn = 0;
  PhotoLabel(this.text, {this.emoji = false, this.color = Colors.white, this.boxed = false});

  TextPainter painter(Size photo) => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: emoji ? null : 'Poppins',
            fontSize: photo.width * (emoji ? 0.2 : 0.075),
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: boxed ? (color.computeLuminance() > 0.5 ? Colors.black : Colors.white) : color,
            shadows: emoji || boxed ? null : const [Shadow(blurRadius: 6, color: Colors.black54)],
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: photo.width * 0.9);

  /// Is [p] (in pixels on a photo of this size) on it? A little generous, for fingers.
  bool hit(Offset p, Size photo) {
    final t = painter(photo);
    final d = p - Offset(at.dx * photo.width, at.dy * photo.height);
    final c = math.cos(-turn), s = math.sin(-turn);
    final q = Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c) / scale;
    return q.dx.abs() < t.width / 2 + 16 && q.dy.abs() < t.height / 2 + 14;
  }
}

/// Everything drawn on a photo. The same painter is used on screen and for the picture that is sent.
class PhotoLayers extends CustomPainter {
  final List<PhotoStroke> strokes;
  final List<PhotoLabel> labels;
  PhotoLayers(this.strokes, this.labels);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      Offset px(Offset p) => Offset(p.dx * size.width, p.dy * size.height);
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = s.width * size.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (s.points.length == 1) {
        canvas.drawCircle(px(s.points.first), paint.strokeWidth / 2, Paint()..color = s.color);
        continue;
      }
      final path = Path()..moveTo(px(s.points.first).dx, px(s.points.first).dy);
      for (var i = 1; i < s.points.length; i++) {
        // Through the middle of each step: smooth curves instead of corners.
        final a = px(s.points[i - 1]), b = px(s.points[i]);
        path.quadraticBezierTo(a.dx, a.dy, (a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
      }
      final end = px(s.points.last);
      path.lineTo(end.dx, end.dy);
      canvas.drawPath(path, paint);
    }
    for (final l in labels) {
      final t = l.painter(size);
      canvas.save();
      canvas.translate(l.at.dx * size.width, l.at.dy * size.height);
      canvas.rotate(l.turn);
      canvas.scale(l.scale);
      if (l.boxed) {
        final pad = size.width * 0.025;
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: t.width + pad * 2, height: t.height + pad), Radius.circular(pad)),
          Paint()..color = l.color,
        );
      }
      t.paint(canvas, Offset(-t.width / 2, -t.height / 2));
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PhotoLayers old) => true;
}

/// One photo on its way to becoming a status.
class _Shot {
  String path;
  Size? size;
  final strokes = <PhotoStroke>[];
  final labels = <PhotoLabel>[];
  /// Undo order: strokes and labels as they were added.
  final added = <Object>[];
  final caption = TextEditingController();
  Map<String, dynamic>? song;
  Set<String> mentions = {};
  _Shot(this.path);
  bool get drawn => strokes.isNotEmpty || labels.isNotEmpty;
}

Uint8List _jpeg((Uint8List, int, int) a) => img.encodeJpg(img.Image.fromBytes(width: a.$2, height: a.$3, bytes: a.$1.buffer, numChannels: 4), quality: 88);

/// Photo with its drawings and texts, as a new JPEG. The photo itself when nothing was added.
Future<String> flattenPhoto(String path, List<PhotoStroke> strokes, List<PhotoLabel> labels) async {
  if (strokes.isEmpty && labels.isEmpty) return path;
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  final photo = (await codec.getNextFrame()).image;
  final size = Size(photo.width.toDouble(), photo.height.toDouble());
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawImage(photo, Offset.zero, Paint());
  PhotoLayers(strokes, labels).paint(canvas, size);
  final pic = rec.endRecording();
  final out = await pic.toImage(photo.width, photo.height);
  final raw = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  final w = photo.width, h = photo.height;
  photo.dispose();
  out.dispose();
  pic.dispose();
  final jpg = await compute(_jpeg, (raw!.buffer.asUint8List(), w, h));
  final f = File('${(await getApplicationDocumentsDirectory()).path}/status_edit_${DateTime.now().microsecondsSinceEpoch}.jpg');
  await f.writeAsBytes(jpg, flush: true);
  return f.path;
}

const _colors = [Colors.white, Colors.black, Color(0xFFE5484D), Color(0xFFF2813A), Color(0xFFF7CE45), Color(0xFF3FB950), Color(0xFF2F81F7), Color(0xFF9466E0), Color(0xFFF778BA)];

/// New photo status: the photo opens straight away; crop, stickers, text,
/// pencil, music and mentions are there if wanted. Several photos at once
/// become one status each.
class PhotoStatusScreen extends StatefulWidget {
  final List<String> paths;
  const PhotoStatusScreen({super.key, required this.paths});
  @override
  State<PhotoStatusScreen> createState() => _PhotoStatusScreenState();
}

class _PhotoStatusScreenState extends State<PhotoStatusScreen> {
  late final List<_Shot> _shots = [for (final p in widget.paths) _Shot(p)];
  int _i = 0;
  bool _draw = false;
  Color _pen = _colors[2];
  double _width = 0.012;
  bool _sending = false;

  PhotoLabel? _held;
  late Offset _heldAt;
  late double _heldScale, _heldTurn;
  Offset _grab = Offset.zero;
  bool _overBin = false;
  final _photoKey = GlobalKey();
  final _binKey = GlobalKey();

  _Shot get _s => _shots[_i];

  @override
  void initState() {
    super.initState();
    for (final s in _shots) {
      unawaited(_measure(s));
    }
  }

  @override
  void dispose() {
    for (final s in _shots) {
      s.caption.dispose();
    }
    super.dispose();
  }

  Future<void> _measure(_Shot s) async {
    try {
      final codec = await ui.instantiateImageCodec(await File(s.path).readAsBytes());
      final im = (await codec.getNextFrame()).image;
      s.size = Size(im.width.toDouble(), im.height.toDouble());
      im.dispose();
    } catch (_) {
      s.size = const Size(3, 4);
    }
    if (mounted) setState(() {});
  }

  void _toast(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  // ------------------------------------------------------------------ tools
  Future<void> _crop() async {
    try {
      final f = await ImageCropper().cropImage(
        sourcePath: _s.path,
        maxWidth: 1600,
        maxHeight: 1600,
        compressQuality: 85,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop & rotate',
            toolbarColor: Colors.black,
            toolbarWidgetColor: Colors.white,
            statusBarLight: false,
            backgroundColor: Colors.black,
            activeControlsWidgetColor: brandColor,
            lockAspectRatio: false,
            freeStyleCropEnabled: true,
            hideBottomControls: false,
            initAspectRatio: CropAspectRatioPreset.original,
            aspectRatioPresets: const [CropAspectRatioPreset.original, CropAspectRatioPreset.square, CropAspectRatioPreset.ratio4x3, CropAspectRatioPreset.ratio16x9],
          ),
        ],
      );
      if (f == null || !mounted) return;
      _s.path = f.path;
      await _measure(_s);
    } catch (_) {
      _toast("Couldn't open the cropper");
    }
  }

  Future<void> _sticker() async {
    final e = await showModalBottomSheet<String>(
      context: context,
      builder: (p) => SafeArea(
        child: SizedBox(
          height: 340,
          child: EmojiPicker(
            onEmojiSelected: (_, em) => Navigator.pop(p, em.emoji),
            config: const Config(height: 340, bottomActionBarConfig: BottomActionBarConfig(enabled: false)),
          ),
        ),
      ),
    );
    if (e != null && mounted) _add(PhotoLabel(e, emoji: true));
  }

  Future<void> _text([PhotoLabel? edit]) async {
    final r = await Navigator.of(context).push<PhotoLabel>(PageRouteBuilder(
      opaque: false,
      pageBuilder: (_, __, ___) => _TextEntry(start: edit),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
    if (r == null || !mounted) return;
    if (edit == null) {
      if (r.text.isNotEmpty) _add(r);
      return;
    }
    setState(() {
      if (r.text.isEmpty) {
        _remove(edit);
      } else {
        edit
          ..text = r.text
          ..color = r.color
          ..boxed = r.boxed;
      }
    });
  }

  void _add(PhotoLabel l) => setState(() {
        _draw = false;
        _s.labels.add(l);
        _s.added.add(l);
      });

  void _remove(PhotoLabel l) {
    _s.labels.remove(l);
    _s.added.remove(l);
  }

  void _undo() => setState(() {
        final last = _s.added.isEmpty ? null : _s.added.removeLast();
        _s.strokes.remove(last);
        _s.labels.remove(last);
      });

  Future<void> _morePhotos() async {
    try {
      final many = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 82);
      if (many.isEmpty || !mounted) return;
      final fresh = [for (final f in many.take(10 - _shots.length)) _Shot(f.path)];
      if (many.length > fresh.length) _toast('Up to 10 photos at a time');
      if (fresh.isEmpty) return;
      setState(() {
        _shots.addAll(fresh);
        _i = _shots.length - fresh.length;
      });
      for (final s in fresh) {
        unawaited(_measure(s));
      }
    } catch (_) {
      _toast("Couldn't open your gallery");
    }
  }

  Future<void> _close() async {
    if (_shots.any((s) => s.drawn || s.caption.text.trim().isNotEmpty)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Discard this status?'),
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
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final paths = [for (final s in _shots) await flattenPhoto(s.path, s.strokes, s.labels)];
      for (final (i, s) in _shots.indexed) {
        final st = StatusSlide.photo(paths[i], caption: s.caption.text.trim());
        final song = s.song;
        if (song != null) {
          st.audioPath = song['path'] as String;
          st.audio = {'start': song['start'], 'dur': song['dur'], 'name': song['name']};
        }
        AppState.instance.addMyStatus(st);
        if (s.mentions.isNotEmpty) unawaited(StatusService.instance.mention(st, s.mentions));
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending = false);
      _toast("Couldn't prepare the photo. Try again.");
    }
  }

  // ------------------------------------------------------------------ fingers on the photo
  Size get _box => (_photoKey.currentContext?.findRenderObject() as RenderBox?)?.size ?? const Size(1, 1);

  PhotoLabel? _labelAt(Offset p) {
    for (final l in _s.labels.reversed) {
      if (l.hit(p, _box)) return l;
    }
    return null;
  }

  void _down(ScaleStartDetails d) {
    final p = d.localFocalPoint;
    if (_draw) {
      final s = PhotoStroke(_pen, _width)..points.add(Offset(p.dx / _box.width, p.dy / _box.height));
      setState(() {
        _s.strokes.add(s);
        _s.added.add(s);
      });
      return;
    }
    final l = _labelAt(p);
    _held = l;
    if (l == null) return;
    _heldAt = l.at;
    _heldScale = l.scale;
    _heldTurn = l.turn;
    _grab = p;
  }

  void _move(ScaleUpdateDetails d) {
    final box = _box;
    if (_draw) {
      if (_s.strokes.isEmpty) return;
      setState(() => _s.strokes.last.points.add(Offset(d.localFocalPoint.dx / box.width, d.localFocalPoint.dy / box.height)));
      return;
    }
    final l = _held;
    if (l == null) return;
    final by = d.localFocalPoint - _grab;
    final bin = _binKey.currentContext?.findRenderObject() as RenderBox?;
    final over = bin != null && (bin.localToGlobal(bin.size.center(Offset.zero)) - d.focalPoint).distance < 56;
    if (over && !_overBin) unawaited(HapticFeedback.mediumImpact());
    setState(() {
      l.at = Offset(_heldAt.dx + by.dx / box.width, _heldAt.dy + by.dy / box.height);
      l.scale = (_heldScale * d.scale).clamp(0.4, 5.0);
      l.turn = _heldTurn + d.rotation;
      _overBin = over;
    });
  }

  void _up(ScaleEndDetails d) {
    final l = _held;
    if (l == null) return;
    setState(() {
      if (_overBin) {
        _remove(l);
      } else {
        // Never lost off the edge.
        l.at = Offset(l.at.dx.clamp(0.0, 1.0), l.at.dy.clamp(0.0, 1.0));
      }
      _held = null;
      _overBin = false;
    });
  }

  // ------------------------------------------------------------------ screen
  Widget _tool(IconData i, String tip, VoidCallback onTap, {bool on = false}) => Padding(
        padding: const EdgeInsets.only(left: 6),
        child: IconButton(
          tooltip: tip,
          onPressed: _sending ? null : onTap,
          style: IconButton.styleFrom(backgroundColor: on ? Colors.white : Colors.black45, foregroundColor: on ? Colors.black : Colors.white),
          icon: Icon(i, size: 23),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final size = s.size;
    final who = switch (AppState.instance.statusAudience) { 0 => 'My contacts', 1 => 'My contacts except…', 2 => 'Only some people', _ => 'Close friends' };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_draw) {
          setState(() => _draw = false);
        } else {
          unawaited(_close());
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: Center(
                    child: size == null
                        ? const CircularProgressIndicator()
                        : AspectRatio(
                            aspectRatio: size.width / size.height,
                            child: GestureDetector(
                              onScaleStart: _down,
                              onScaleUpdate: _move,
                              onScaleEnd: _up,
                              onTapUp: (d) {
                                final l = _draw ? null : _labelAt(d.localPosition);
                                if (l != null && !l.emoji) unawaited(_text(l));
                              },
                              child: Stack(key: _photoKey, fit: StackFit.expand, children: [
                                Image.file(File(s.path), key: ValueKey(s.path), fit: BoxFit.fill, gaplessPlayback: true),
                                CustomPaint(painter: PhotoLayers(s.strokes, s.labels)),
                              ]),
                            ),
                          ),
                  ),
                ),
                Positioned(
                  left: 6,
                  right: 8,
                  top: 6,
                  child: Row(children: [
                    if (_draw)
                      TextButton(
                        style: TextButton.styleFrom(backgroundColor: Colors.black45, foregroundColor: Colors.white),
                        onPressed: () => setState(() => _draw = false),
                        child: const Text('Done'),
                      )
                    else
                      _tool(Icons.close_rounded, 'Discard', _close),
                    const Spacer(),
                    if (s.added.isNotEmpty) _tool(Icons.undo_rounded, 'Undo', _undo),
                    if (!_draw) ...[
                      _tool(s.song == null ? Icons.music_note_outlined : Icons.music_note_rounded, 'Music', () async {
                        final r = await pickStatusAudio(context);
                        if (r != null && mounted) setState(() => s.song = r);
                      }, on: s.song != null),
                      _tool(Icons.crop_rotate_rounded, 'Crop and rotate', _crop),
                      _tool(Icons.emoji_emotions_outlined, 'Stickers', _sticker),
                      _tool(Icons.title_rounded, 'Text', _text),
                    ],
                    _tool(Icons.edit_rounded, 'Draw', () => setState(() => _draw = !_draw), on: _draw),
                  ]),
                ),
                if (_held != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 14,
                    child: Center(
                      child: AnimatedScale(
                        key: _binKey,
                        scale: _overBin ? 1.35 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: CircleAvatar(radius: 26, backgroundColor: _overBin ? const Color(0xFFE5484D) : Colors.black54, child: const Icon(Icons.delete_outline_rounded, color: Colors.white)),
                      ),
                    ),
                  ),
              ]),
            ),
            if (_draw) _pens() else ..._bottom(who),
          ]),
        ),
      ),
    );
  }

  Widget _pens() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final w in const [0.006, 0.012, 0.026])
              IconButton(
                tooltip: w == 0.006 ? 'Thin' : (w == 0.012 ? 'Medium' : 'Thick'),
                onPressed: () => setState(() => _width = w),
                style: IconButton.styleFrom(backgroundColor: _width == w ? Colors.white24 : null),
                icon: CircleAvatar(radius: 3 + w * 300, backgroundColor: Colors.white),
              ),
          ]),
          const SizedBox(height: 8),
          _ColorRow(value: _pen, onPick: (c) => setState(() => _pen = c)),
        ]),
      );

  List<Widget> _bottom(String who) {
    final s = _s;
    return [
      if (_shots.length > 1)
        SizedBox(
          height: 62,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            children: [
              for (final (i, x) in _shots.indexed)
                GestureDetector(
                  onTap: () => setState(() => _i = i),
                  child: Container(
                    width: 50,
                    margin: const EdgeInsets.only(right: 8),
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: i == _i ? brandColor : Colors.white24, width: 2)),
                    child: Stack(fit: StackFit.expand, children: [
                      Image.file(File(x.path), cacheWidth: 150, fit: BoxFit.cover),
                      if (i == _i)
                        GestureDetector(
                          onTap: () => setState(() {
                            _shots.removeAt(i);
                            _i = math.min(_i, _shots.length - 1);
                          }),
                          child: const ColoredBox(color: Colors.black45, child: Icon(Icons.delete_outline_rounded, color: Colors.white, size: 20)),
                        ),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      if (s.mentions.isNotEmpty) MentionChips(ids: s.mentions, onRemove: (u) => setState(() => s.mentions = {...s.mentions}..remove(u))),
      if (s.song != null)
        InputChip(
          avatar: const Icon(Icons.music_note_rounded, size: 18),
          label: Text('${s.song!['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          onDeleted: () => setState(() => s.song = null),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: TextField(
          key: ObjectKey(s),
          controller: s.caption,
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
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            prefixIcon: IconButton(tooltip: 'Add more photos', color: Colors.white, icon: const Icon(Icons.add_photo_alternate_outlined), onPressed: _morePhotos),
            suffixIcon: IconButton(
              tooltip: 'Mention',
              color: s.mentions.isEmpty ? Colors.white : brandColor,
              icon: const Icon(Icons.alternate_email_rounded),
              onPressed: () async {
                final r = await pickMentions(context, s.mentions);
                if (r != null && mounted) setState(() => s.mentions = r);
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
              label: Text('Status · $who', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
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
            tooltip: 'Post status',
            backgroundColor: brandColor,
            foregroundColor: Colors.white,
            onPressed: _send,
            child: _sending ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : const Icon(Icons.send_rounded),
          ),
        ]),
      ),
    ];
  }
}

class _ColorRow extends StatelessWidget {
  final Color value;
  final ValueChanged<Color> onPick;
  const _ColorRow({required this.value, required this.onPick});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final c in _colors)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onPick(c),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: c == value ? brandColor : Colors.white54, width: c == value ? 4 : 1.5)),
                ),
              ),
            ),
        ]),
      );
}

/// Typing a text for the photo.
class _TextEntry extends StatefulWidget {
  final PhotoLabel? start;
  const _TextEntry({this.start});
  @override
  State<_TextEntry> createState() => _TextEntryState();
}

class _TextEntryState extends State<_TextEntry> {
  late final _c = TextEditingController(text: widget.start?.text ?? '');
  late Color _color = widget.start?.color ?? Colors.white;
  late bool _boxed = widget.start?.boxed ?? false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, PhotoLabel(_c.text.trim(), color: _color, boxed: _boxed));

  @override
  Widget build(BuildContext context) {
    final fg = _boxed ? (_color.computeLuminance() > 0.5 ? Colors.black : Colors.white) : _color;
    return Scaffold(
      backgroundColor: Colors.black.withOpacity(0.72),
      body: SafeArea(
        child: Column(children: [
          Row(children: [
            const SizedBox(width: 10),
            IconButton(
              tooltip: 'Background',
              onPressed: () => setState(() => _boxed = !_boxed),
              color: Colors.white,
              icon: Icon(_boxed ? Icons.font_download_rounded : Icons.font_download_outlined),
            ),
            const Spacer(),
            TextButton(onPressed: _done, child: const Text('Done', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700))),
            const SizedBox(width: 6),
          ]),
          Expanded(
            child: Center(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 24),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(color: _boxed ? _color : null, borderRadius: BorderRadius.circular(12)),
                child: IntrinsicWidth(
                  child: TextField(
                    controller: _c,
                    autofocus: true,
                    maxLines: null,
                    maxLength: 150,
                    textAlign: TextAlign.center,
                    textCapitalization: TextCapitalization.sentences,
                    cursorColor: fg,
                    style: TextStyle(color: fg, fontSize: 28, fontWeight: FontWeight.w600),
                    decoration: const InputDecoration(counterText: '', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, hintText: 'Type here', hintStyle: TextStyle(color: Colors.white54)),
                  ),
                ),
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.only(bottom: 12), child: _ColorRow(value: _color, onPick: (c) => setState(() => _color = c))),
        ]),
      ),
    );
  }
}
