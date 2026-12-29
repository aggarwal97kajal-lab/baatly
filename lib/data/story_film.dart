import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

import 'api.dart';
import 'big_files.dart';
import 'bubble_lines.dart';
import 'e2e.dart';
import 'media.dart';
import 'models.dart';

/// The film of a video story: made small, locked, sent, and brought back.
class StoryFilm {
  StoryFilm._();

  static const longest = Duration(minutes: 3);

  /// More than any film made here, so a wrong number can't fill the phone.
  static const _most = 400 * 1024 * 1024;

  /// What video_compress wants for the part [start]..[end] of a film: seconds to leave out at both ends.
  /// (It calls the second one "duration", but cuts that much off the end.)
  static (int, int)? cut(Duration start, Duration end, Duration all) {
    final a = start.inSeconds, b = (all - end).inSeconds;
    return a <= 0 && b <= 0 ? null : (a < 0 ? 0 : a, b < 0 ? 0 : b);
  }

  static Future<Uint8List?> frame(String path, Duration at, {int side = 720, int quality = 70}) async {
    try {
      final big = await VideoCompress.getByteThumbnail(path, quality: 90, position: at.inMilliseconds);
      if (big == null) return null;
      return await FlutterImageCompress.compressWithList(big, minWidth: side, minHeight: side, quality: quality);
    } catch (_) {
      return null;
    }
  }

  static bool _making = false;

  /// About 720p up to a minute, a little less after that: nobody waits long for it.
  static Future<String> _small(StatusSlide st, void Function(double) at) async {
    final path = st.videoPath!, all = Duration(milliseconds: st.video!['all'] as int);
    final c = cut(Duration(milliseconds: st.video!['from'] as int), Duration(milliseconds: st.video!['to'] as int), all);
    // One at a time: the phone's video chip is one.
    while (_making) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    _making = true;
    final sub = VideoCompress.compressProgress$.subscribe((p) => at((p / 100).clamp(0.0, 1.0)));
    try {
      final r = await VideoCompress.compressVideo(
        path,
        quality: (st.video!['dur'] as int) <= 60000 ? VideoQuality.Res1280x720Quality : VideoQuality.Res960x540Quality,
        deleteOrigin: false,
        includeAudio: st.video!['mute'] != true,
        startTime: c?.$1,
        duration: c?.$2,
      );
      final out = r?.path;
      if (out != null && await File(out).length() > 0) return out;
    } catch (_) {
    } finally {
      sub.unsubscribe();
      _making = false;
    }
    // As it is, when nothing was cut out of it.
    if (c == null && st.video!['mute'] != true && await File(path).length() < 100 * 1024 * 1024) return (await File(path).copy('${(await getTemporaryDirectory()).path}/story_${DateTime.now().microsecondsSinceEpoch}.mp4')).path;
    throw ApiException(-1, 'BAD_VIDEO', "This video can't be prepared on this phone. Try another one.");
  }

  /// Makes it small and sends it. Tried again after a failure, it isn't made again.
  static Future<void> send(StatusSlide st) async {
    final v = st.video!;
    if (v['id'] != null) return;
    if (v['ready'] != true) {
      final out = await _small(st, (p) => st.progress.value = p * 0.5);
      await forgetPlace(File(out));
      st.videoPath = out;
      v['ready'] = true;
    }
    st.progress.value = 0.5;
    final md = await BigFiles.upload(st.videoPath!, onProgress: (p) => st.progress.value = 0.5 + p * 0.5);
    v
      ..addAll(md)
      ..['mime'] = 'video/mp4'
      ..removeWhere((k, _) => const {'from', 'to', 'all', 'ready', 'mute'}.contains(k));
    try {
      // Mine plays from here, also after the app was closed.
      st.videoPath = (await File(st.videoPath!).copy((await _file(v['id'] as String)).path)).path;
    } catch (_) {}
  }

  static Future<File> _file(String id) async => File('${(await getTemporaryDirectory()).path}/story_film_$id.mp4');

  /// Only what is a film's address and size; the rest of what came is left out.
  static Map<String, dynamic>? read(Object? x) {
    if (x is! Map || !safeId(x['id']) || x['k'] is! String) return null;
    final size = (x['size'] as num?)?.toInt() ?? 0;
    if (size <= 0 || size > _most) return null;
    int n(String k) => ((x[k] as num?) ?? 0).toInt();
    return {'id': x['id'], 'k': x['k'], if (x['cv'] == 2) 'cv': 2, if (x['cs'] is num) 'cs': n('cs'), 'size': size, 'dur': n('dur'), 'w': n('w'), 'h': n('h')};
  }

  static final _coming = <String, Future<String?>>{};

  /// The film on this phone; brings it first if need be. Null: it didn't come.
  static Future<String?> file(StatusSlide st) async {
    final path = st.videoPath;
    if (path != null && File(path).existsSync()) return path;
    final v = st.video;
    if (v == null || !safeId(v['id'])) return null;
    final id = v['id'] as String;
    return _coming[id] ??= _bring(id, v, st).whenComplete(() => _coming.remove(id));
  }

  static Future<String?> _bring(String id, Map<String, dynamic> v, StatusSlide st) async {
    try {
      final f = await _file(id);
      if (!await f.exists()) {
        void on(double p) => st.progress.value = p;
        if (v['cv'] == 2) {
          await BigFiles.download(v, f, await MediaFiles.partial(), onProgress: on);
        } else {
          final tmp = File('${f.path}.part');
          await tmp.writeAsBytes(await E2E.unlockInBackground(await Api.instance.download(id, onProgress: on), base64Decode(v['k'] as String)), flush: true);
          await tmp.rename(f.path);
        }
      }
      return st.videoPath = f.path;
    } catch (_) {
      return null;
    } finally {
      st.progress.value = null;
    }
  }

  /// Stories last a day, and so do their films on this phone.
  static Future<void> sweep() async {
    try {
      final old = DateTime.now().subtract(const Duration(hours: 24));
      await for (final f in (await getTemporaryDirectory()).list()) {
        if (f is File && RegExp(r'/story_[^/]*\.mp4').hasMatch(f.path) && (await f.lastModified()).isBefore(old)) await f.delete();
      }
    } catch (_) {}
  }

  /// Takes out where the film was recorded: the camera writes the place into the file.
  static Future<bool> forgetPlace(File f) async {
    RandomAccessFile? r;
    var found = false;
    try {
      r = await f.open(mode: FileMode.append);
      final all = await r.length();
      var at = 0;
      while (at + 8 <= all) {
        await r.setPosition(at);
        final head = ByteData.sublistView(await r.read(16));
        var size = head.getUint32(0);
        final kind = String.fromCharCodes([for (var i = 4; i < 8; i++) head.getUint8(i)]);
        if (size == 1 && head.lengthInBytes >= 16) size = head.getUint32(8) * 0x100000000 + head.getUint32(12);
        if (size == 0) size = all - at;
        if (size < 8) break;
        if (kind == 'moov' && size < 64 * 1024 * 1024) {
          await r.setPosition(at);
          final box = await r.read(size);
          for (var i = 8; i + 4 < box.length; i++) {
            // "©xyz" becomes "free": players skip that. And the numbers go.
            if (box[i] != 0xA9 || box[i + 1] != 0x78 || box[i + 2] != 0x79 || box[i + 3] != 0x7A) continue;
            final len = ByteData.sublistView(Uint8List.fromList(box.sublist(i - 4, i))).getUint32(0);
            if (len < 8 || i - 4 + len > box.length) continue;
            await r.setPosition(at + i);
            await r.writeFrom([0x66, 0x72, 0x65, 0x65, ...List.filled(len - 8, 0)]);
            found = true;
          }
        }
        at += size;
      }
    } catch (_) {
    } finally {
      await r?.close();
    }
    return found;
  }

  static const _ch = MethodChannel('baatly/privacy');

  /// The screen stays on while a film plays.
  static Future<void> awake(bool on) async {
    try {
      await _ch.invokeMethod<bool>('awake', on);
    } catch (_) {}
  }
}
