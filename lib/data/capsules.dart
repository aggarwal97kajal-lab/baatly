import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'api.dart';
import 'app_state.dart';
import 'big_files.dart';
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

  /// Fields that stay on this phone and never travel with the message.
  static const localKeys = {'open', 'ready', 'rem', 'src', 'note', 'key', 'mine', 'upd'};

  static bool needsSealing(Message m) => m.media?['src'] is List;

  /// The card to send, at once: nothing is uploaded yet, [seal] does that in the background.
  static Future<Map<String, dynamic>> create({required String title, required String note, required List<CapsuleItem> items, required DateTime openAt}) async {
    final dir = await _dir();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final src = <Map<String, dynamic>>[];
    for (final (i, it) in items.indexed) {
      // Our own copy: the gallery's temporary one can disappear before it's sent.
      final ext = MediaFiles.ext(it.path);
      final f = await File(it.path).copy('${dir.path}/mine_${stamp}_$i${ext.isEmpty ? '' : '.$ext'}');
      src.add({'t': it.kind.name, 'p': f.path, if (it.seconds > 0) 'dur': it.seconds});
    }
    int n(MsgKind k) => items.where((x) => x.kind == k).length;
    return {
      'type': 'capsule',
      'title': title,
      'at': openAt.millisecondsSinceEpoch,
      'np': n(MsgKind.image),
      'nv': n(MsgKind.video),
      'na': n(MsgKind.voice),
      'nt': note.isEmpty ? 0 : 1,
      'src': src,
      'note': note,
    };
  }

  /// Locks and uploads everything in [m], several files at a time. Can be called
  /// again after a failure: files already up are not sent twice.
  static Future<void> seal(Message m, {void Function(double)? onProgress}) async {
    final md = m.media!;
    final src = (md['src'] as List).cast<Map<String, dynamic>>();
    // The key goes first, so a slow upload can't run past the opening time.
    if (md['cid'] == null) {
      final rnd = Random.secure();
      final key = base64Encode(List<int>.generate(32, (_) => rnd.nextInt(256)));
      // Offline until after its time? Then it opens a minute from now.
      final soon = DateTime.now().add(const Duration(minutes: 1)).millisecondsSinceEpoch;
      if ((md['at'] as num) < DateTime.now().millisecondsSinceEpoch + 5000) md['at'] = soon;
      final d = await Api.instance.request('POST', '/v1/capsules', {'key': key, 'openAt': md['at']});
      md['key'] = key;
      md['cid'] = d['id'];
    }
    final sizes = [for (final x in src) await File(x['p'] as String).length()];
    final total = sizes.fold<int>(0, (a, b) => a + b);
    final done = [for (final x in src) x['id'] == null ? 0.0 : 1.0];
    void report() {
      if (total == 0) return;
      var sum = 0.0;
      for (var i = 0; i < src.length; i++) {
        sum += done[i] * sizes[i];
      }
      onProgress?.call(sum / total);
    }

    var next = 0;
    Future<void> lane() async {
      while (next < src.length) {
        final i = next++;
        final x = src[i];
        if (x['id'] != null) continue;
        void p(double v) {
          done[i] = v;
          report();
        }

        final path = x['p'] as String;
        if (sizes[i] > BigFiles.threshold) {
          final r = await BigFiles.upload(path, onProgress: p);
          x.addAll({'id': r['id'], 'k': r['k'], 'sz': r['size'], 'cs': r['cs']});
        } else {
          final (key, blob) = await E2E.lockInBackground(await File(path).readAsBytes());
          final id = await Api.instance.upload(blob, onProgress: p);
          x.addAll({'id': id, 'k': base64Encode(key)});
        }
        Messenger.instance.saveSoon();
      }
    }

    await Future.wait([for (var l = 0; l < min(3, src.length); l++) lane()]);
    final inside = [
      for (final x in src)
        {
          'id': x['id'],
          'k': x['k'],
          't': x['t'],
          if (MediaFiles.ext(x['p'] as String).isNotEmpty) 'x': MediaFiles.ext(x['p'] as String),
          if (x['dur'] != null) 'dur': x['dur'],
        },
    ];
    md['box'] = base64Encode(await E2E.lockWith(utf8.encode(jsonEncode({'note': md['note'] ?? '', 'items': inside})), base64Decode(md['key'] as String)));
    md['files'] = [for (final x in src) x['id']];
    md['big'] = {for (final x in src) if (x['cs'] != null) x['id'] as String: [x['sz'], x['cs']]};
    md['size'] = total;
    // My own files are already on this phone: nothing to download when it opens.
    md['mine'] = {for (final x in src) x['id'] as String: x['p']};
    md
      ..remove('src')
      ..remove('note')
      ..remove('key');
  }

  /// The server drops files after 30 days, so a capsule's files are brought to
  /// this phone early, still locked. Big ones wait for Wi-Fi, but not for ever.
  static Future<void> keep(Chat chat, Message m) async {
    final md = m.media;
    if (md == null || m.deleted || needsSealing(m)) return;
    if (isOpen(m)) return _finish(m, 'open');
    unawaited(_remind(chat, m));
    _arm(m);
    if (md['mine'] != null) return;
    try {
      final dir = await _dir();
      final missing = [for (final id in (md['files'] as List? ?? []).cast<String>()) if (!await File('${dir.path}/$id.cap').exists()) id];
      if (missing.isEmpty) return;
      final big = ((md['size'] as num?) ?? 0) > 25 * 1024 * 1024;
      if (big && DateTime.now().isBefore(opensAt(m)) && DateTime.now().difference(m.time).inDays < 20) {
        final c = await Connectivity().checkConnectivity();
        if (!c.contains(ConnectivityResult.wifi) && !c.contains(ConnectivityResult.ethernet)) return;
      }
      await Future.wait(missing.map((id) => _fetch(dir, md, id)));
    } catch (_) {
      // Tried again the next time BAATLY opens.
    }
  }

  static final _fetching = <String, Future<void>>{};

  static Future<void> _fetch(Directory dir, Map<String, dynamic> md, String id) => _fetching[id] ??= () async {
        final cap = File('${dir.path}/$id.cap');
        if (await cap.exists()) return;
        final big = (md['big'] as Map?)?[id] as List?;
        if (big != null) {
          await BigFiles.fetchLocked(id, (big[0] as num).toInt(), (big[1] as num).toInt(), cap);
        } else {
          final tmp = File('${dir.path}/$id.part');
          await tmp.writeAsBytes(await Api.instance.download(id), flush: true);
          await tmp.rename(cap.path);
        }
      }()
          .whenComplete(() {
        _fetching.remove(id);
      });

  static final _timers = <String, Timer>{};

  /// Unlocks it in the background the moment its time comes, so the tap opens it at once.
  static void _arm(Message m) {
    if (m.media?['ready'] is Map || _timers.containsKey(m.id)) return;
    final left = opensAt(m).difference(DateTime.now());
    if (left.inHours > 24) return;
    _timers[m.id] = Timer(left.isNegative ? Duration.zero : left + const Duration(milliseconds: 1500), () async {
      _timers.remove(m.id);
      if (m.deleted || isOpen(m)) return;
      if (await _unlock(m, 'ready') == null) await _finish(m, 'ready');
      AppState.instance.changed(); // "Opens…" becomes "Tap to open"
    });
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
  /// The message inside is there at once; photos and videos follow as they unlock.
  static Future<String?> open(Message m) async {
    final md = m.media!;
    if (isOpen(m)) return null;
    if (needsSealing(m)) return 'This capsule is still being locked.';
    if (md['ready'] is Map) {
      md['open'] = md.remove('ready');
    } else {
      final problem = await _unlock(m, 'open');
      if (problem != null) return problem;
    }
    AppState.instance.changed();
    Messenger.instance.saveSoon();
    unawaited(_finish(m, 'open'));
    return null;
  }

  /// Gets the key and opens the box: what is inside, files still locked.
  static Future<String?> _unlock(Message m, String slot) async {
    final md = m.media!;
    try {
      final d = await Api.instance.request('GET', '/v1/capsules/${md['cid']}');
      if (d['open'] != true) return "It isn't time yet. This capsule is still locked.";
      if (isOpen(m)) return null;
      final box = jsonDecode(utf8.decode(await E2E.unlockInBackground(base64Decode(md['box'] as String), base64Decode(d['key'] as String)))) as Map<String, dynamic>;
      final mine = (md['mine'] as Map?) ?? {};
      md[slot] = {
        'note': box['note'] ?? '',
        'items': [
          for (final x in (box['items'] as List? ?? []).cast<Map<String, dynamic>>()) {...x, if (mine[x['id']] != null) 'p': mine[x['id']]},
        ],
      };
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't open the capsule. Check your internet and try again.";
    }
  }

  /// Deleted for everyone: every copy this phone holds goes, locked or open.
  static Future<void> discard(Map<String, dynamic> md) async {
    try {
      final dir = await _dir();
      final paths = <String>{
        for (final id in (md['files'] as List? ?? [])) '${dir.path}/$id.cap',
        for (final x in (md['src'] as List? ?? [])) '${(x as Map)['p']}',
        ...((md['mine'] as Map?) ?? {}).values.map((p) => '$p'),
        for (final slot in ['open', 'ready'])
          for (final x in ((md[slot] as Map?)?['items'] as List? ?? [])) if ((x as Map)['p'] != null) '${x['p']}',
      };
      for (final p in paths) {
        final f = File(p);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
  }

  static final _finishing = <String>{};

  /// Unlocks the files listed in [slot], all together. Picks up where it stopped if it was interrupted.
  static Future<void> _finish(Message m, String slot) async {
    final md = m.media!;
    final o = md[slot];
    if (o is! Map) return;
    final items = [for (final x in (o['items'] as List? ?? []).cast<Map<String, dynamic>>()) if (x['p'] == null && x['gone'] != true) x];
    if (items.isEmpty || !_finishing.add(m.id)) return;
    try {
      final dir = await _dir();
      final media = await MediaFiles.dir();
      await Future.wait(items.map((x) async {
        final id = x['id'] as String;
        try {
          await _fetch(dir, md, id);
          final cap = File('${dir.path}/$id.cap');
          final out = File('${media.path}/cap_$id${x['x'] == null ? '' : '.${x['x']}'}');
          final key = base64Decode(x['k'] as String);
          final big = (md['big'] as Map?)?[id] as List?;
          if (big != null) {
            await BigFiles.unlockFile(cap, key, (big[0] as num).toInt(), (big[1] as num).toInt(), out);
          } else {
            await out.writeAsBytes(await E2E.unlockInBackground(await cap.readAsBytes(), key), flush: true);
          }
          x['p'] = out.path;
          await cap.delete();
        } on ApiException catch (e) {
          if (e.status == 404) x['gone'] = true; // gone from the server and never reached this phone
        } catch (_) {
          // Tried again the next time BAATLY opens.
        }
        AppState.instance.changed();
      }));
    } finally {
      _finishing.remove(m.id);
      Messenger.instance.saveSoon();
    }
  }
}
