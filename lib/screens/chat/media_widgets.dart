import '../../data/sticker_packs.dart';
import '../../data/downloads.dart';
import '../../widgets/spoiler.dart';
import '../../widgets/states.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_player/video_player.dart';

import '../../theme/app_theme.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../widgets/photo_viewer.dart';

/// Photo inside a chat bubble: blurred preview until downloaded, tap for full screen.
/// A sticker: no bubble, transparent, fixed size.
class StickerContent extends StatelessWidget {
  final Message m;
  const StickerContent({super.key, required this.m});
  @override
  Widget build(BuildContext context) {
    final path = m.mediaPath;
    final has = path != null && File(path).existsSync();
    final own = has ? null : StickerPacks.known(m.media?['bs']);
    return GestureDetector(
      onTap: has || own != null || m.busy ? null : () => Messenger.instance.downloadMedia(m),
      child: SizedBox(
        width: 150,
        height: 150,
        child: has
            ? Image.file(File(path), fit: BoxFit.contain, cacheWidth: 400, gaplessPlayback: true)
            : own != null
            ? Image.asset(StickerPacks.assetOf(own), fit: BoxFit.contain, cacheWidth: 400)
            : Center(
                child: m.busy
                    ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : const Icon(Icons.download_rounded, size: 30, color: Colors.black38),
              ),
      ),
    );
  }
}

class ImageContent extends StatelessWidget {
  final Message m;
  final Color fg;
  final VoidCallback? onOpen;
  const ImageContent({super.key, required this.m, required this.fg, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final md = m.media ?? {};
    final rot = (md['rot'] as int?) ?? 0;
    var w = (md['w'] as int?) ?? 4, h = (md['h'] as int?) ?? 3;
    if (rot.isOdd) (w, h) = (h, w);
    // WhatsApp-like size: wide, and portrait photos stand tall.
    final maxW = chatWidth(context, 0.72);
    final ratio = (w / h).clamp(0.8, 1.9); // tall photos are cropped in the chat; tap for the full one
    final path = m.mediaPath;
    final has = path != null && File(path).existsSync();
    Widget img;
    if (has) {
      img = Image.file(File(path), fit: BoxFit.cover, cacheWidth: 900);
      if (rot != 0) img = RotatedBox(quarterTurns: rot, child: img);
    } else if (md['thumb'] is String) {
      img = Image.memory(base64Decode(md['thumb'] as String), fit: BoxFit.cover, filterQuality: FilterQuality.low, gaplessPlayback: true);
    } else {
      img = Container(color: Colors.black26);
    }
    return GestureDetector(
      onTap: () async {
        if (has) {
          if (onOpen != null) {
            onOpen!();
          } else {
            PhotoViewerScreen.open(context, path, 'Photo');
          }
        } else {
          final p = await Messenger.instance.downloadMedia(m);
          if (p == null && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't download this photo")));
          }
        }
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: maxW,
          height: maxW / ratio,
          child: Stack(fit: StackFit.expand, children: [
            img,
            if (md['gif'] == true)
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                  child: const Text('GIF', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                ),
              ),
            if (m.busy)
              Positioned(
                right: 8,
                bottom: 8,
                child: ValueListenableBuilder<double?>(
                  valueListenable: m.transfer,
                  builder: (_, p, __) => p == null
                      ? const SizedBox.shrink()
                      : Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                          child: Text('${(p * 100).floor()}%', style: const TextStyle(color: Colors.white, fontSize: 11, fontFeatures: [FontFeature.tabularFigures()])),
                        ),
                ),
              ),
            if (!has || m.busy || m.media?['paused'] == true)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                  child: TransferIcon(m: m, size: 24),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Document: icon, name, size; tap to download / open.
class DocContent extends StatelessWidget {
  final Message m;
  final Color fg;
  const DocContent({super.key, required this.m, required this.fg});

  @override
  Widget build(BuildContext context) {
    final md = m.media ?? {};
    final name = (md['name'] as String?) ?? 'Document';
    final size = (md['size'] as int?) ?? (m.mediaPath != null && File(m.mediaPath!).existsSync() ? File(m.mediaPath!).lengthSync() : 0);
    final ext = MediaFiles.ext(name).toUpperCase();
    final has = m.mediaPath != null && File(m.mediaPath!).existsSync();
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        if (m.busy) return Messenger.instance.cancelTransfer(m);
        final p = has ? m.mediaPath : await Messenger.instance.downloadMedia(m);
        if (p == null) {
          if (context.mounted && !m.stopped) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't download this file")));
          return;
        }
        final r = await OpenFilex.open(p);
        if (r.type != ResultType.done && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No app found to open $ext files')));
        }
      },
      child: Container(
        width: chatWidth(context, 0.62),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: fg.withOpacity(0.08), borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Container(
            width: 40,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: fg.withOpacity(0.15), borderRadius: BorderRadius.circular(6)),
            child: Text(ext.isEmpty ? 'FILE' : (ext.length > 4 ? ext.substring(0, 4) : ext),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: fg)),
              const SizedBox(height: 2),
              ValueListenableBuilder<double?>(
                valueListenable: m.transfer,
                builder: (_, p, __) => Text(
                    m.waiting
                        ? Downloads.instance.whyOf(m)
                        : m.busy && p != null && size > 0
                        ? MediaFiles.part(size, p)
                        : m.busy
                            ? 'Preparing…'
                            : !has && m.have != null || m.fromMe && m.media?['paused'] == true
                                ? 'Paused${m.have == null || size == 0 ? '' : ' · ${MediaFiles.partOf(size, m.have!)}'}'
                                : '${size > 0 ? MediaFiles.size(size) : ''}${ext.isEmpty ? '' : ' · $ext'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, height: 1.3, color: fg.withOpacity(0.75), fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ]),
          ),
          const SizedBox(width: 6),
          if (m.waiting || m.busy || (m.fromMe && m.media?['paused'] == true) || (!has && m.have != null))
            TransferIcon(m: m, color: fg, size: 32)
          else if (!has)
            SizedBox(width: 32, child: Icon(Icons.download_rounded, color: fg)),
        ]),
      ),
    );
  }
}

/// Voice note with play/pause and a progress bar.
class VoiceContent extends StatefulWidget {
  final Message m;
  final Color fg;
  final Color accent;
  const VoiceContent({super.key, required this.m, required this.fg, required this.accent});
  @override
  State<VoiceContent> createState() => _VoiceContentState();
}

class _VoiceContentState extends State<VoiceContent> {
  static _VoiceContentState? _playing;
  AudioPlayer? _p;
  Duration _pos = Duration.zero;
  Duration? _dur;
  bool _on = false;
  final _subs = <StreamSubscription<dynamic>>[];

  double _speed = 1;

  /// Loads the file into the player (downloading it first if needed).
  Future<bool> _ensure() async {
    if (_p != null) return true;
    var path = widget.m.mediaPath;
    if (path == null || !File(path).existsSync()) {
      path = await Messenger.instance.downloadMedia(widget.m);
      if (path == null) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't download this audio")));
        return false;
      }
    }
    final p = _p = AudioPlayer();
    _subs.add(p.positionStream.listen((d) => mounted ? setState(() => _pos = d) : null));
    _subs.add(p.playerStateStream.listen((st) {
      if (!mounted) return;
      setState(() => _on = st.playing && st.processingState != ProcessingState.completed);
      if (st.processingState == ProcessingState.completed) {
        p.pause();
        p.seek(Duration.zero);
      }
    }));
    _dur = await p.setFilePath(path);
    await p.setSpeed(_speed);
    return true;
  }

  /// Drag the bar to jump forward / back.
  Future<void> _seek(double frac) async {
    if (!await _ensure()) return;
    final total = _dur?.inMilliseconds ?? widget.m.voiceSeconds * 1000;
    final to = Duration(milliseconds: (total * frac).round());
    setState(() => _pos = to);
    await _p!.seek(to);
  }

  Future<void> _cycleSpeed() async {
    _speed = _speed == 1 ? 1.5 : (_speed == 1.5 ? 2 : 1);
    setState(() {});
    await _p?.setSpeed(_speed);
  }

  Future<void> _toggle() async {
    if (_on) {
      await _p?.pause();
      return;
    }
    if (!await _ensure()) return;
    if (_playing != null && _playing != this) await _playing!._p?.pause();
    _playing = this;
    await _p!.play();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _p?.dispose();
    if (_playing == this) _playing = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    final total = _dur?.inMilliseconds ?? widget.m.voiceSeconds * 1000;
    final v = total > 0 ? (_pos.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
    final shown = _on || _pos > Duration.zero ? _pos.inSeconds : (total ~/ 1000);
    return SizedBox(
      width: 230,
      child: Row(children: [
        GestureDetector(
          onTap: _toggle,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: widget.accent, shape: BoxShape.circle),
            child: widget.m.waiting || widget.m.busy || (widget.m.fromMe && widget.m.media?['paused'] == true)
                ? Padding(padding: const EdgeInsets.all(7), child: TransferIcon(m: widget.m, size: 22, color: widget.m.fromMe ? context.bc.outBubble : context.onPrimary))
                : Icon(_on ? Icons.pause_rounded : Icons.play_arrow_rounded, color: widget.m.fromMe ? context.bc.outBubble : context.onPrimary),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (widget.m.media?['audio'] == true || widget.m.kind == MsgKind.doc)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  Icon(Icons.headphones_rounded, size: 15, color: fg.withOpacity(0.8)),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text((widget.m.media?['name'] as String?) ?? 'Audio',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
                  ),
                ]),
              ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: fg,
                inactiveTrackColor: fg.withOpacity(0.25),
                thumbColor: fg,
                overlayColor: fg.withOpacity(0.15),
              ),
              child: SizedBox(
                height: 22,
                child: Slider(value: v.toDouble(), onChanged: (x) => _seek(x)),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Text(MediaFiles.fmtDur(shown), style: TextStyle(fontSize: 11, color: fg.withOpacity(0.8))),
              const Spacer(),
              GestureDetector(
                onTap: _cycleSpeed,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: fg.withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
                  child: Text('${_speed == 1 ? '1' : (_speed == 1.5 ? '1.5' : '2')}×', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
                ),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Preview a photo before sending, with a caption.
class SendPhotoScreen extends StatefulWidget {
  final String path;
  final String to;
  const SendPhotoScreen({super.key, required this.path, required this.to});
  @override
  State<SendPhotoScreen> createState() => _SendPhotoScreenState();
}

class _SendPhotoScreenState extends State<SendPhotoScreen> {
  final _c = TextEditingController();
  bool _once = false, _spoiler = false;
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(widget.to)),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: Center(child: SpoilerPreview(on: _spoiler, child: Image.file(File(widget.path), fit: BoxFit.contain)))),
          SpoilerSwitch(on: _spoiler, onChanged: (v) => setState(() => _spoiler = v)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _c,
                  style: const TextStyle(color: Colors.white),
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText: 'Add a caption…',
                    hintStyle: const TextStyle(color: Colors.white54),
                    filled: true,
                    fillColor: const Color(0xFF222222),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'View once',
                onPressed: () {
                  setState(() => _once = !_once);
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    duration: const Duration(seconds: 2),
                    content: Text(_once ? 'Photo set to view once' : 'View once turned off'),
                  ));
                },
                icon: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _once ? Theme.of(context).colorScheme.primary : Colors.transparent,
                    border: Border.all(color: Colors.white, width: 1.6),
                  ),
                  child: const Text('1', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(width: 4),
              FloatingActionButton(
                heroTag: 'send-photo',
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                onPressed: () => Navigator.pop(context, (_c.text.trim(), _once, _spoiler)),
                child: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Video in a chat bubble: tap to download (if needed) and play.
class VideoContent extends StatelessWidget {
  final Message m;
  final Color fg;
  const VideoContent({super.key, required this.m, required this.fg});
  @override
  Widget build(BuildContext context) {
    final md = m.media ?? {};
    final size = (md['size'] as int?) ?? (m.mediaPath != null && File(m.mediaPath!).existsSync() ? File(m.mediaPath!).lengthSync() : 0);
    final dur = (md['dur'] as int?) ?? 0;
    final has = m.mediaPath != null && File(m.mediaPath!).existsSync();
    final w = chatWidth(context, 0.64);
    return GestureDetector(
      onTap: () async {
        if (m.busy) return Messenger.instance.cancelTransfer(m);
        final p = has ? m.mediaPath : await Messenger.instance.downloadMedia(m);
        if (p == null) {
          if (context.mounted && !m.stopped) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't download this video")));
          return;
        }
        if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => VideoPlayerScreen(path: p)));
      },
      child: ClipRRect(
        // Video notes are round, like WhatsApp.
        borderRadius: BorderRadius.circular(md['note'] == true ? w : 12),
        child: Container(
          width: md['note'] == true ? w * 0.85 : w,
          height: md['note'] == true ? w * 0.85 : w * 9 / 16,
          decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF2B2B2B), Color(0xFF111111)])),
          child: Stack(children: [
            if (md['thumb'] is String)
              Positioned.fill(child: Image.memory(base64Decode(md['thumb'] as String), fit: BoxFit.cover, gaplessPlayback: true)),
            Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                child: m.waiting || m.busy || (m.fromMe && m.media?['paused'] == true) || (!has && m.have != null)
                    ? TransferIcon(m: m, size: 26)
                    : Icon(has ? Icons.play_arrow_rounded : Icons.download_rounded, color: Colors.white, size: 30),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 8,
              child: Row(children: [
                const Icon(Icons.videocam_rounded, color: Colors.white70, size: 16),
                const SizedBox(width: 4),
                Text('${dur > 0 ? MediaFiles.fmtDur(dur) : ''}${dur > 0 && size > 0 ? ' · ' : ''}${size > 0 ? MediaFiles.size(size) : ''}',
                    style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class VideoPlayerScreen extends StatefulWidget {
  final String path;
  const VideoPlayerScreen({super.key, required this.path});
  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final VideoPlayerController _c = VideoPlayerController.file(File(widget.path));
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _c.play();
    });
    _c.addListener(() => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Video')),
      body: !_ready
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : GestureDetector(
              onTap: () => _c.value.isPlaying ? _c.pause() : _c.play(),
              child: Column(children: [
                Expanded(child: Center(child: AspectRatio(aspectRatio: _c.value.aspectRatio, child: VideoPlayer(_c)))),
                VideoProgressIndicator(_c, allowScrubbing: true, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    IconButton(
                      iconSize: 44,
                      color: Colors.white,
                      icon: Icon(_c.value.isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded),
                      onPressed: () => _c.value.isPlaying ? _c.pause() : _c.play(),
                    ),
                    Text('${MediaFiles.fmtDur(_c.value.position.inSeconds)} / ${MediaFiles.fmtDur(_c.value.duration.inSeconds)}',
                        style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
              ]),
            ),
    );
  }
}


/// While a file is sending or downloading: progress ring, tap to pause (a small one: ✕, it starts again).
/// Paused: the ring stays where it was, tap to go on. Otherwise ↓ (download).
class TransferIcon extends StatelessWidget {
  final Message m;
  final Color color;
  final double size;
  final IconData idle;
  const TransferIcon({super.key, required this.m, this.color = Colors.white, this.size = 26, this.idle = Icons.download_rounded});

  Widget _ring(double? p, IconData icon, VoidCallback? onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: color, value: p, backgroundColor: color.withOpacity(0.25)),
            ),
            Icon(icon, size: size * 0.6, color: color),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // Not its turn yet: a tap takes it out of the queue.
    if (m.waiting) return _ring(m.have ?? 0, Icons.schedule_rounded, () => Downloads.instance.pause(m));
    if (m.busy) {
      final big = m.resumable;
      return RepaintBoundary(
        child: ValueListenableBuilder<double?>(
          valueListenable: m.transfer,
          builder: (_, p, __) => _ring(p, big ? Icons.pause_rounded : Icons.close_rounded, () => Messenger.instance.cancelTransfer(m)),
        ),
      );
    }
    if (m.have != null) {
      return _ring(m.have, Icons.play_arrow_rounded, m.fromMe && m.media?['paused'] == true ? () => Messenger.instance.resumeUpload(m) : null);
    }
    if (m.fromMe && m.media?['paused'] == true) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Messenger.instance.resumeUpload(m),
        child: Icon(Icons.upload_rounded, size: size + 4, color: color),
      );
    }
    return Icon(idle, size: size + 4, color: color);
  }
}
