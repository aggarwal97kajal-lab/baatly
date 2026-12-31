import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';

import 'app_state.dart';
import 'media.dart';
import 'models.dart';
import 'story_film.dart';

/// A file another app shared with BAATLY, already copied here.
class SharedFile {
  final String path, name, mime;
  const SharedFile(this.path, this.name, this.mime);

  MsgKind get kind {
    final e = MediaFiles.ext(name);
    if (mime.startsWith('image/') || (mime.isEmpty && const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic'}.contains(e))) {
      // Other kinds (drawings, raw photos) go as they are.
      return RegExp(r'^image/(jpe?g|png|webp|gif|heic|heif|bmp|x-ms-bmp|\*)?$').hasMatch(mime) || mime.isEmpty ? MsgKind.image : MsgKind.doc;
    }
    if (mime.startsWith('video/')) return MsgKind.video;
    if (mime.startsWith('audio/')) return MsgKind.voice;
    return MsgKind.doc;
  }

  bool get isGif => mime == 'image/gif' || MediaFiles.ext(name) == 'gif';
}

/// What another app shared: words, files or both.
class SharedIn {
  final String text;
  final int count;

  /// There were more files than fit at once.
  final bool more;
  final Future<({List<SharedFile> files, int failed})> files;
  const SharedIn({this.text = '', this.count = 0, this.more = false, required this.files});

  static const _ch = MethodChannel('baatly/share');

  /// Runs [then] at once if something is waiting, and each time something is shared.
  static Future<void> listen(void Function(SharedIn s) then) async {
    Future<void> look() async {
      try {
        final s = await _ch.invokeMapMethod<String, dynamic>('take');
        if (s == null) return;
        final n = (s['count'] as int?) ?? 0;
        final text = ((s['text'] as String?) ?? '').trim();
        if (n == 0 && text.isEmpty) return;
        then(SharedIn(text: text, count: n, more: s['more'] == true, files: _copy(n)));
      } on MissingPluginException {
        return; // not on Android
      } on PlatformException {
        return;
      }
    }

    _ch.setMethodCallHandler((c) async {
      if (c.method == 'shared') await look();
    });
    await look();
  }

  static Future<({List<SharedFile> files, int failed})> _copy(int n) async {
    if (n == 0) return (files: const <SharedFile>[], failed: 0);
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('files');
      final l = [for (final f in (r?['files'] as List?) ?? const []) SharedFile('${f['path']}', '${f['name']}', '${f['mime']}')];
      return (files: l, failed: n - l.length);
    } catch (_) {
      return (files: const <SharedFile>[], failed: n);
    }
  }
}

/// A shared file as it goes into a chat.
typedef ReadyFile = ({String path, MsgKind kind, String name, int seconds, Map<String, dynamic>? extra});

/// Like a video from the gallery: about 720p, with its length and a picture of it.
Future<({String path, int seconds, String? thumb})> readyVideo(String path) async {
  var secs = 0;
  try {
    final c = VideoPlayerController.file(File(path));
    await c.initialize();
    secs = c.value.duration.inSeconds;
    await c.dispose();
  } catch (_) {}
  var src = path;
  String? thumb;
  try {
    final frame = await VideoCompress.getByteThumbnail(path, quality: 60, position: -1);
    if (frame != null) thumb = await MediaFiles.thumbFromBytes(frame);
    final info = await VideoCompress.compressVideo(path, quality: VideoQuality.Res1280x720Quality, deleteOrigin: false, includeAudio: true);
    if (info?.path != null && (info!.filesize ?? 1 << 62) < await File(path).length()) src = info.path!;
  } catch (_) {
    // Then it goes as it is.
  }
  if (src != path) await StoryFilm.forgetPlace(File(src));
  return (path: src, seconds: secs, thumb: thumb);
}

var _n = 0;
Future<String> _keep(String src, String name) async {
  final to = File('${(await MediaFiles.dir()).path}/${DateTime.now().millisecondsSinceEpoch}_${_n++}_${name.replaceAll(RegExp(r'[^\w.\- ]'), '_')}');
  await File(src).copy(to.path);
  return to.path;
}

/// Makes a shared file ready the way the same file from the attach menu would be.
Future<ReadyFile> readyShared(SharedFile f) async {
  final size = await File(f.path).length();
  switch (f.kind) {
    case MsgKind.image when f.isGif && size <= 16 << 20:
      return (path: await _keep(f.path, 'anim.gif'), kind: MsgKind.image, name: 'anim.gif', seconds: 0, extra: {'gif': true});
    case MsgKind.image when !f.isGif:
      final hd = AppState.instance.hdPhotos;
      try {
        final png = f.mime == 'image/png';
        final out = await FlutterImageCompress.compressWithFile(f.path, minWidth: hd ? 4096 : 1600, minHeight: hd ? 4096 : 1600, quality: hd ? 95 : 80, format: png ? CompressFormat.png : CompressFormat.jpeg);
        if (out != null && out.isNotEmpty) {
          final name = png ? 'photo.png' : 'photo.jpg';
          final to = File(await _keep(f.path, name));
          await to.writeAsBytes(out, flush: true);
          return (path: to.path, kind: MsgKind.image, name: name, seconds: 0, extra: null);
        }
      } catch (_) {}
    // Bigger ones go as a file, untouched.
    case MsgKind.video when size <= 500 << 20:
      final v = await readyVideo(f.path);
      final name = f.name.toLowerCase().endsWith('.mp4') ? f.name : '${f.name}.mp4';
      return (path: await _keep(v.path, name), kind: MsgKind.video, name: name, seconds: v.seconds, extra: {if (v.thumb != null) 'thumb': v.thumb});
    case MsgKind.voice:
      var secs = 0;
      final p = AudioPlayer();
      try {
        secs = (await p.setFilePath(f.path))?.inSeconds ?? 0;
      } catch (_) {
      } finally {
        await p.dispose();
      }
      return (path: await _keep(f.path, f.name), kind: MsgKind.voice, name: f.name, seconds: secs, extra: {'audio': true});
    default:
  }
  return (path: await _keep(f.path, f.name), kind: MsgKind.doc, name: f.name, seconds: 0, extra: null);
}
