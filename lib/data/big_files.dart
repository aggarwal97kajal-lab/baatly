import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'api.dart';

/// Files bigger than [threshold] (up to 2 GB) go in 8 MB pieces: each piece is
/// encrypted on its own (AES-256-GCM, a fresh key per file, the piece number
/// as nonce) and uploaded as one part. The whole file is never in memory, and
/// a failed piece is simply sent again.
class BigFiles {
  BigFiles._();

  static const chunk = 8 * 1024 * 1024;
  static const threshold = 16 * 1024 * 1024;
  static const maxSize = 2 * 1024 * 1024 * 1024;
  static const _tag = 16;

  static List<int> _nonce(int i) {
    final n = Uint8List(12);
    ByteData.view(n.buffer).setUint32(8, i);
    return n;
  }

  // Phone's own AES (cryptography_flutter): fast and off the UI thread.
  static final _aes = AesGcm.with256bits();

  static Future<List<int>> _enc(List<int> plain, List<int> key, int i) async {
    final box = await _aes.encrypt(plain, secretKey: SecretKey(key), nonce: _nonce(i));
    final ct = box.cipherText;
    final out = Uint8List(ct.length + _tag)
      ..setAll(0, ct)
      ..setAll(ct.length, box.mac.bytes);
    return out;
  }

  static Future<List<int>> _dec(List<int> blob, List<int> key, int i) {
    final cipher = blob.sublist(0, blob.length - _tag);
    final mac = Mac(blob.sublist(blob.length - _tag));
    return _aes.decrypt(SecretBox(cipher, nonce: _nonce(i), mac: mac), secretKey: SecretKey(key));
  }

  /// Pieces in flight at once (upload).
  static const _lanes = 3;

  static Future<T> _retry<T>(Future<T> Function() f) async {
    Object? last;
    for (var a = 0; a < 5; a++) {
      try {
        return await f();
      } on TransferCancelled {
        rethrow;
      } on ApiException catch (e) {
        last = e;
        if (e.status >= 400 && e.status < 500 && e.status != 408 && e.status != 429) rethrow;
      } catch (e) {
        last = e;
      }
      await Future<void>.delayed(Duration(seconds: 1 << a));
    }
    throw last ?? ApiException(0, 'NETWORK', "Couldn't send. Check your internet.");
  }

  /// Encrypts and uploads [path]. Returns the media fields for the message.
  /// [saved] is what [keep] was last given: with it, an upload that stopped goes on where it was.
  static Future<Map<String, dynamic>> upload(String path,
      {void Function(double)? onProgress, bool Function()? cancelled, Map<String, dynamic>? saved, void Function(Map<String, dynamic>?)? keep}) async {
    bool stop() => cancelled?.call() == true;
    final file = File(path);
    final size = await file.length();
    if (size > maxSize) throw ApiException(413, 'FILE_TOO_LARGE', 'Files up to 2 GB can be sent.');
    final pieces = (size + chunk - 1) ~/ chunk;
    final total = size + pieces * _tag;
    final stamp = (await file.lastModified()).millisecondsSinceEpoch;
    // The same file, not changed since, and not so long ago that the server threw its half away.
    if (saved != null && (saved['size'] != size || saved['at'] != stamp || DateTime.now().millisecondsSinceEpoch - (saved['t'] as int) > const Duration(days: 5).inMilliseconds)) saved = null;
    if (saved == null) {
      final rnd = Random.secure();
      final start = await Api.instance.request('POST', '/v1/media/big', {'size': total});
      saved = {
        'id': start['id'],
        'up': start['upload'],
        'k': _b64(List<int>.generate(32, (_) => rnd.nextInt(256))),
        'size': size,
        'at': stamp,
        't': DateTime.now().millisecondsSinceEpoch,
        'tags': <String, dynamic>{},
      };
      keep?.call(saved);
    }
    final state = saved;
    final id = state['id'] as String;
    final up = state['up'] as String;
    final key = _unb64(state['k'] as String);
    final tags = (state['tags'] as Map).cast<String, dynamic>();
    int full(int i) => min(chunk, size - i * chunk) + _tag;
    final sent = [for (var i = 0; i < pieces; i++) tags['$i'] != null ? full(i) : 0];
    final report = _Report(onProgress, sent, total);
    final todo = [for (var i = 0; i < pieces; i++) if (tags['$i'] == null) i];
    var failed = false;
    try {
      Future<void> lane() async {
        final raf = await file.open();
        try {
          while (todo.isNotEmpty && !failed) {
            final i = todo.removeAt(0);
            if (stop()) throw TransferCancelled();
            await raf.setPosition(i * chunk);
            final plain = await raf.read(full(i) - _tag);
            final enc = await _enc(plain, key, i);
            final tag = await _retry(() => Api.instance.putPartStreamed(id, up, i + 1, enc, (b) {
                  sent[i] = b;
                  report();
                }, cancelled: stop));
            tags['$i'] = tag;
            state['tags'] = tags;
            keep?.call(state);
            sent[i] = enc.length;
            report();
          }
        } finally {
          await raf.close();
        }
      }

      await Future.wait([for (var l = 0; l < min(_lanes, pieces); l++) lane()], eagerError: true);
      final parts = [for (var i = 0; i < pieces; i++) {'n': i + 1, 'etag': tags['$i']}];
      await _retry(() => Api.instance.request('POST', '/v1/media/big/$id/done', {'upload': up, 'parts': parts}));
      keep?.call(null);
      return {'id': id, 'k': _b64(key), 'cv': 2, 'cs': chunk, 'size': size};
    } catch (e) {
      failed = true;
      // Paused or offline: kept for later. Refused by the server: from the start next time.
      final refused = e is ApiException && e.status >= 400 && e.status < 500 && !const {401, 408, 429}.contains(e.status);
      if (keep == null || refused) {
        keep?.call(null);
        try {
          await Api.instance.request('DELETE', '/v1/media/big/$id?u=${Uri.encodeQueryComponent(up)}');
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Connections at once for a download. Each brings several pieces in one go, straight to the
  /// phone's storage, so no connection waits for another and pausing loses nothing.
  static const _down = 4;

  /// Nothing arrived for this long: the connection is dead (network changed), take a new one.
  static const _silence = Duration(seconds: 8);

  static File _half(Directory work, String name, int i) => File('${work.path}/$name.p$i');
  static File _list(Directory work, String name) => File('${work.path}/$name.ok');

  /// Downloads + decrypts a big file into [out]. What has arrived stays in [work] until it's
  /// complete, so a download that was paused, or lost its connection, goes on where it was.
  /// Throws away what had arrived of [name].
  static Future<void> forget(Directory work, String name) async {
    try {
      await for (final f in work.list()) {
        if (f is File && f.uri.pathSegments.last.startsWith('$name.')) await f.delete();
      }
    } catch (_) {}
  }

  static Future<void> download(Map<String, dynamic> md, File out, Directory work,
      {void Function(double)? onProgress, bool Function()? cancelled, Future<Stream<List<int>>> Function(int offset, int length)? open}) async {
    final id = md['id'] as String;
    final fetch = open ?? (int offset, int length) => Api.instance.openRange(id, offset, length);
    final key = _unb64(md['k'] as String);
    final size = (md['size'] as num).toInt();
    final cs = (md['cs'] as num?)?.toInt() ?? chunk;
    final pieces = (size + cs - 1) ~/ cs;
    final total = size + pieces * _tag;
    final name = out.uri.pathSegments.last;
    int full(int i) => min(cs, size - i * cs) + _tag;
    await work.create(recursive: true);
    final tmp = File('${work.path}/$name.part');
    final list = _list(work, name);
    final done = <int>{};
    if (await tmp.exists() && await list.exists()) {
      for (final l in await list.readAsLines()) {
        final i = int.tryParse(l);
        if (i != null && i >= 0 && i < pieces) done.add(i);
      }
    }
    final got = List<int>.filled(pieces, 0);
    for (var i = 0; i < pieces; i++) {
      if (done.contains(i)) {
        got[i] = full(i);
        continue;
      }
      final f = _half(work, name, i);
      if (!await f.exists()) continue;
      final n = await f.length();
      n <= full(i) ? got[i] = n : await f.delete();
    }
    final report = _Report(onProgress, got, total)..call(now: true);
    final todo = [for (var i = 0; i < pieces; i++) if (!done.contains(i)) i];
    final sink = await tmp.open(mode: FileMode.append);
    var writing = Future<void>.value();
    Object? failure;
    bool stop() => failure != null || cancelled?.call() == true;
    final broken = <int, int>{};

    /// Piece [i] is here: open it and put it in its place.
    Future<void> finish(int i) async {
      final f = _half(work, name, i);
      List<int> plain;
      try {
        plain = await _dec(await f.readAsBytes(), key, i);
      } on SecretBoxAuthenticationError {
        // Spoilt on the way or on the disk: once more from the start.
        await f.delete();
        got[i] = 0;
        broken[i] = (broken[i] ?? 0) + 1;
        if (broken[i]! > 2) throw ApiException(422, 'BAD_FILE', 'This file is damaged. Ask them to send it again.');
        todo.add(i);
        return;
      }
      await (writing = writing.then((_) async {
        await sink.setPosition(i * cs);
        await sink.writeFrom(plain);
        await list.writeAsString('$i\n', mode: FileMode.append);
      }));
      await f.delete();
    }

    /// Brings pieces [i] to [end] over one connection, or as far as that one gets.
    Future<int> run(int i, int end, void Function() alive) async {
      final offset = i * (cs + _tag) + got[i];
      final last = end * (cs + _tag) + full(end);
      final opening = <Future<void>>[];
      RandomAccessFile? half;
      try {
        if (got[i] < full(i)) {
          half = await _half(work, name, i).open(mode: FileMode.append);
          await for (final c in (await fetch(offset, last - offset)).timeout(_silence)) {
            if (stop()) throw TransferCancelled();
            alive();
            var from = 0;
            while (from < c.length) {
              if (i > end) throw const FormatException('more than asked for');
              half ??= await _half(work, name, i).open(mode: FileMode.append);
              final n = min(c.length - from, full(i) - got[i]);
              await half.writeFrom(c, from, from + n);
              from += n;
              got[i] += n;
              report();
              if (got[i] < full(i)) continue;
              await half.close();
              half = null;
              opening.add(finish(i)..ignore()); // looked at below, together with the others
              i++;
              // Not more than two locked pieces in memory.
              if (opening.length > 1) await opening.removeAt(0);
            }
          }
        } else {
          opening.add(finish(i++));
        }
      } finally {
        await half?.close();
        await Future.wait(opening);
      }
      return i;
    }

    Future<void> lane() async {
      while (todo.isNotEmpty) {
        if (stop()) throw TransferCancelled();
        // Long runs first, single pieces at the end: all connections finish at about the same time.
        final most = max(1, todo.length * 2 ~/ (_down * 3));
        final first = todo.removeAt(0);
        var end = first;
        while (end - first + 1 < most && todo.isNotEmpty && todo.first == end + 1 && got[end + 1] == 0 && got[first] < full(first)) {
          end = todo.removeAt(0);
        }
        var i = first;
        var tries = 0;
        while (i <= end) {
          try {
            i = await run(i, end, () => tries = 0);
            if (i <= end && ++tries > 6) throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
          } on TransferCancelled {
            rethrow;
          } on FileSystemException {
            rethrow; // the phone is full
          } catch (e) {
            if (stop()) throw TransferCancelled();
            if (e is ApiException && e.status >= 400 && e.status < 500 && e.status != 408 && e.status != 429) rethrow;
            if (++tries > 6) throw ApiException(0, 'NETWORK', "Couldn't download. Check your internet.");
            // What came before it broke is on the phone. At once, then slower: about 25 seconds in all.
            await Future<void>.delayed(Duration(milliseconds: 200 << tries));
            while (i <= end && (got[i] >= full(i) || todo.contains(i))) {
              i++;
            }
          }
        }
      }
    }

    try {
      Object? first;
      StackTrace? where;
      await Future.wait([
        for (var l = 0; l < min(_down, max(1, todo.length)); l++)
          lane().catchError((Object e, StackTrace s) {
            if (first == null || first is TransferCancelled) (first, where) = (e, s);
            failure ??= e;
          }),
      ]);
      if (first != null) Error.throwWithStackTrace(first!, where!);
      await writing;
    } finally {
      await sink.close();
      report(now: true);
    }
    if (await out.exists()) await out.delete();
    await tmp.rename(out.path);
    await list.delete();
  }

  /// Deletes what is left of a download that will not be finished.
  static Future<void> forget(Directory work, String name) async {
    try {
      await for (final f in work.list()) {
        if (f is File && f.uri.pathSegments.last.startsWith('$name.')) await f.delete();
      }
    } catch (_) {}
  }

  /// Halves nobody came back to in two weeks.
  static Future<void> sweep(Directory work) async {
    try {
      final old = DateTime.now().subtract(const Duration(days: 14));
      await for (final f in work.list()) {
        if (f is File && (await f.lastModified()).isBefore(old)) await f.delete();
      }
    } catch (_) {}
  }

  /// Brings the locked pieces to this phone as they are, for a key that comes later.
  static Future<void> fetchLocked(String id, int size, int cs, File out) async {
    final pieces = (size + cs - 1) ~/ cs;
    final tmp = File('${out.path}.part');
    final sink = await tmp.open(mode: FileMode.write);
    try {
      for (var i = 0; i < pieces; i++) {
        await sink.writeFrom(await _retry(() => Api.instance.getRangeStreamed(id, i * (cs + _tag), min(cs, size - i * cs) + _tag, (_) {})));
      }
    } finally {
      await sink.close();
    }
    await tmp.rename(out.path);
  }

  /// Unlocks a file saved by [fetchLocked], piece by piece.
  static Future<void> unlockFile(File locked, List<int> key, int size, int cs, File out) async {
    final pieces = (size + cs - 1) ~/ cs;
    final tmp = File('${out.path}.part');
    final src = await locked.open();
    final sink = await tmp.open(mode: FileMode.write);
    try {
      for (var i = 0; i < pieces; i++) {
        await sink.writeFrom(await _dec(await src.read(min(cs, size - i * cs) + _tag), key, i));
      }
    } finally {
      await src.close();
      await sink.close();
    }
    await tmp.rename(out.path);
  }

  static String _b64(List<int> b) => base64Encode(b);
  static List<int> _unb64(String s) => base64Decode(s);
}

/// Progress for the screen: five times a second at most, and never backwards.
class _Report {
  final void Function(double)? to;
  final List<int> parts;
  final int total;
  double _shown = 0;
  DateTime _at = DateTime(0);
  _Report(this.to, this.parts, this.total);

  void call({bool now = false}) {
    if (to == null) return;
    final t = DateTime.now();
    if (!now && t.difference(_at) < const Duration(milliseconds: 200)) return;
    _at = t;
    final p = parts.fold<int>(0, (a, b) => a + b) / total;
    if (p < _shown) return;
    to!(_shown = p);
  }
}
