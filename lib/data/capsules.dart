import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'api.dart';
import 'app_state.dart';
import 'e2e.dart';
import 'media.dart';
import 'messenger.dart';
import 'models.dart';

/// Something picked for a capsule.
class CapsuleItem {
  final MsgKind kind; // image, video or voice
  final String path;
  final int seconds;
  const CapsuleItem(this.kind, this.path, {this.seconds = 0});
}

/// Chat Capsules: photos, videos, a voice note and a message, locked until a date.
///
/// Every file has its own key. Those keys and the message sit in a "box" locked
/// with one more key, and only that last key is left with the server, which gives
/// it out after the date. The box itself travels end-to-end encrypted, so the
/// server can't open anything and neither can a phone whose date was changed.
class Capsules {
  Capsules._();

  static const maxItems = 10;
  static const maxFile = 60 * 1024 * 1024;

  /// Locked files wait here (inside media, so chat backups include them).
  static Future<Directory> _dir() async {
    final d = Directory('${(await MediaFiles.dir()).path}/capsules/${Api.instance.userId ?? 'me'}');
    await d.create(recursive: true);
    return d;
  }

  static DateTime opensAt(Message m) => DateTime.fromMillisecondsSinceEpoch((m.media?['at'] as num?)?.toInt() ?? 0);
  static bool isOpen(Message m) => m.media?['open'] is Map;

  /// Locks everything and returns the card to send.
  static Future<Map<String, dynamic>> create({
    required String title,
    required String note,
    required List<CapsuleItem> items,
    required DateTime openAt,
    void Function(double)? onProgress,
  }) async {
    final dir = await _dir();
    final inside = <Map<String, dynamic>>[];
    final files = <String>[];
    var size = 0;
    for (final (i, it) in items.indexed) {
      final bytes = await File(it.path).readAsBytes();
      final (key, blob) = await E2E.lockInBackground(bytes);
      final id = await Api.instance.upload(blob, onProgress: (p) => onProgress?.call((i + p) / items.length));
      await File('${dir.path}/$id.cap').writeAsBytes(blob, flush: true);
      final ext = MediaFiles.ext(it.path);
      inside.add({'id': id, 'k': base64Encode(key), 't': it.kind.name, if (ext.isNotEmpty) 'x': ext, if (it.seconds > 0) 'dur': it.seconds});
      files.add(id);
      size += bytes.length;
    }
    final (key, box) = await E2E.lockInBackground(utf8.encode(jsonEncode({'note': note, 'items': inside})));
    final d = await Api.instance.request('POST', '/v1/capsules', {'key': base64Encode(key), 'openAt': openAt.millisecondsSinceEpoch});
    int n(MsgKind k) => items.where((x) => x.kind == k).length;
    return {
      'type': 'capsule',
      'title': title,
      'at': openAt.millisecondsSinceEpoch,
      'cid': d['id'],
      'box': base64Encode(box),
      'files': files,
      'size': size,
      'np': n(MsgKind.image),
      'nv': n(MsgKind.video),
      'na': n(MsgKind.voice),
      'nt': note.isEmpty ? 0 : 1,
    };
  }

  /// The server drops files after 30 days, so a capsule's files are brought to
  /// this phone early, still locked. Big ones wait for Wi-Fi, but not for ever.
  static Future<void> keep(Chat chat, Message m) async {
    final md = m.media;
    if (md == null || m.deleted || isOpen(m)) return;
    unawaited(_remind(chat, m));
    try {
      final dir = await _dir();
      final missing = [for (final id in (md['files'] as List? ?? []).cast<String>()) if (!await File('${dir.path}/$id.cap').exists()) id];
      if (missing.isEmpty) return;
      final big = ((md['size'] as num?) ?? 0) > 25 * 1024 * 1024;
      if (big && DateTime.now().difference(m.time).inDays < 20) {
        final c = await Connectivity().checkConnectivity();
        if (!c.contains(ConnectivityResult.wifi) && !c.contains(ConnectivityResult.ethernet)) return;
      }
      for (final id in missing) {
        await _fetch(dir, id);
      }
    } catch (_) {
      // Tried again the next time BAATLY opens.
    }
  }

  static Future<void> _fetch(Directory dir, String id) async {
    final tmp = File('${dir.path}/$id.part');
    await tmp.writeAsBytes(await Api.instance.download(id), flush: true);
    await tmp.rename('${dir.path}/$id.cap');
  }

  /// "Your capsule can be opened now". The server books at most a year ahead,
  /// so later ones are booked when their last year starts.
  static Future<void> _remind(Chat chat, Message m) async {
    final at = opensAt(m);
    final left = at.difference(DateTime.now());
    if (m.media?['rem'] == true || left.isNegative || left.inDays > 360) return;
    try {
      await Api.instance.request('POST', '/v1/reminders', {'id': 'cap-${m.id}', 'at': at.millisecondsSinceEpoch, 'chat': chat.id, 'msgId': m.id});
      m.media?['rem'] = true;
      Messenger.instance.saveSoon();
    } catch (_) {}
  }

  /// On every start: fetch what is still missing.
  static Future<void> keepAll() async {
    for (final c in AppState.instance.chats.toList()) {
      for (final m in c.messages.where((m) => m.kind == MsgKind.capsule).toList()) {
        await keep(c, m);
      }
    }
  }

  /// Opens it if the date has come. Returns null when done, or what to tell the user.
  static Future<String?> open(Message m) async {
    final md = m.media!;
    if (isOpen(m)) return null;
    try {
      final d = await Api.instance.request('GET', '/v1/capsules/${md['cid']}');
      if (d['open'] != true) return "It isn't time yet. This capsule is still locked.";
      final box = jsonDecode(utf8.decode(await E2E.unlockInBackground(base64Decode(md['box'] as String), base64Decode(d['key'] as String)))) as Map<String, dynamic>;
      final dir = await _dir();
      final media = await MediaFiles.dir();
      final items = <Map<String, dynamic>>[];
      final used = <File>[];
      var lost = 0;
      for (final x in (box['items'] as List? ?? []).cast<Map<String, dynamic>>()) {
        final id = x['id'] as String;
        final cap = File('${dir.path}/$id.cap');
        if (!await cap.exists()) {
          try {
            await _fetch(dir, id);
          } on ApiException catch (e) {
            if (e.status != 404) rethrow;
            lost++; // gone from the server and never reached this phone
            continue;
          }
        }
        final clear = await E2E.unlockInBackground(await cap.readAsBytes(), base64Decode(x['k'] as String));
        final out = File('${media.path}/cap_$id${x['x'] == null ? '' : '.${x['x']}'}');
        await out.writeAsBytes(clear, flush: true);
        items.add({'t': x['t'], 'p': out.path, if (x['dur'] != null) 'dur': x['dur']});
        used.add(cap);
      }
      md['open'] = {'note': box['note'] ?? '', 'items': items, if (lost > 0) 'lost': lost};
      AppState.instance.changed();
      Messenger.instance.saveSoon();
      for (final f in used) {
        try {
          await f.delete();
        } catch (_) {}
      }
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't open the capsule. Check your internet and try again.";
    }
  }
}
