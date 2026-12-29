import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'bubble_lines.dart';
import 'app_state.dart';
import 'contacts.dart';
import 'e2e.dart';
import 'messenger.dart';
import 'media.dart';
import 'models.dart';
import 'story_film.dart';

/// Real status updates, end-to-end encrypted.
///
/// Each update is encrypted once with a random key. That key is then sealed
/// separately for every person allowed by Status privacy (and for me), so
/// the server stores only ciphertext and only those people can open it.
/// Updates disappear after 24 hours.
class StatusService {
  StatusService._();
  static final StatusService instance = StatusService._();

  AppState get _s => AppState.instance;
  Set<String> _seen = {};
  bool _seenLoaded = false;
  String? lastError;

  // ------------------------------------------------------------------ posting
  /// Who may see my status, from the phone book + Status privacy.
  Future<Map<String, String>> _audience() async {
    final r = await ContactBook.instance.load();
    if (!r.permission) {
      throw ApiException(-1, 'NO_CONTACTS', 'Allow contacts so your contacts can see your story.');
    }
    final withKey = {for (final c in r.onBaatly) if (c.key != null) c.userId: c.key!};
    final Set<String> allowed = switch (_s.statusAudience) {
      1 => withKey.keys.where((id) => !_s.statusExcept.contains(id)).toSet(),
      2 => withKey.keys.where(_s.statusOnly.contains).toSet(),
      3 => withKey.keys.where(_s.closeFriends.contains).toSet(),
      _ => withKey.keys.toSet(),
    };
    return {for (final id in allowed) id: withKey[id]!};
  }

  /// Who sees what I post, for my computer: it can't look into the phone book. Null: not known right now.
  Future<List<String>?> audienceIds() async {
    if (ContactBook.instance.names.isEmpty) return null; // never ask for the permission from here
    try {
      return (await _audience()).keys.toList()..sort();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _payload(StatusSlide st) async {
    if (st.isVideo) {
      return {
        'type': 'video',
        // Versions before video stories show these words.
        'text': 'Video story. Update BAATLY to watch it.',
        'bg': 0xFFC8553D,
        'caption': st.caption ?? '',
        'img': base64Encode(await File(st.imagePath!).readAsBytes()),
        'v': st.video,
        if (st.reshared) 'rs': true,
      };
    }
    if (st.isPhoto) {
      final bytes = await MediaFiles.photoBytes(st.imagePath!);
      return {'type': 'photo', 'caption': st.caption ?? '', 'img': base64Encode(bytes), if (st.reshared) 'rs': true};
    }
    return {'type': 'text', 'text': st.text ?? '', 'bg': st.bg, if (st.reshared) 'rs': true};
  }

  Future<void> post(StatusSlide st) async {
    st.uploading = true;
    st.failed = false;
    _s.changed();
    try {
      final me = Api.instance.userId!;
      final audience = await _audience();
      // Someone I mention can always see it, like WhatsApp.
      for (final u in st.mentions) {
        final key = Messenger.instance.keyOf(u);
        if (key != null) audience.putIfAbsent(u, () => key);
      }
      if (st.isVideo) await StoryFilm.send(st);
      final payload = await _payload(st);
      if (st.audioPath != null && st.audio != null) {
        // The song goes to media storage (encrypted with its own key); the status carries the key.
        final (ak, ablob) = await E2E.lockInBackground(await File(st.audioPath!).readAsBytes());
        final id = await Api.instance.upload(ablob);
        st.audio!['id'] = id;
        st.audio!['k'] = base64Encode(ak);
        payload['audio'] = {'id': id, 'k': base64Encode(ak), 'start': st.audio!['start'], 'dur': st.audio!['dur'], 'name': st.audio!['name']};
      }
      final (key, blob) = await E2E.lockInBackground(utf8.encode(jsonEncode(payload)));
      final keys = <String, String>{};
      final k = {'k': base64Encode(key)};
      keys[me] = await E2E.instance.seal(k, E2E.instance.publicKey);
      for (final e in audience.entries) {
        keys[e.key] = await E2E.instance.seal(k, e.value);
      }
      if (!_s.myStatuses.contains(st)) return; // deleted while it was on its way
      final d = await Api.instance.request('POST', '/v1/status', {
        'body': base64Encode(blob),
        'keys': keys,
        'allowShare': _s.statusAllowSharing,
        if (st.mentions.isNotEmpty) 'mentions': st.mentions.toList(),
        if (st.reshareOf != null) 'reshareOf': st.reshareOf,
        if (st.isVideo) 'media': st.video!['id'],
      });
      st.remoteId = d['id'] as String;
      if (!_s.myStatuses.contains(st)) return unawaited(delete(st));
      unawaited(HapticFeedback.vibrate());
      unawaited(_keep());
      lastError = null;
      // Only now: the note in their chat needs the status's id to open it.
      if (st.mentions.isNotEmpty) unawaited(_mention(st, st.mentions).then((_) {}, onError: (_) {}));
    } on ApiException catch (e) {
      st.failed = true;
      lastError = e.message;
    } catch (e) {
      st.failed = true;
      lastError = "Couldn't post your story. ($e)";
    } finally {
      st.progress.value = null;
      st.uploading = false;
      _s.changed();
    }
  }

  Future<void> delete(StatusSlide st) async {
    final id = st.remoteId;
    if (id == null) return;
    try {
      unawaited(_keep());
      await Api.instance.request('DELETE', '/v1/status/$id');
    } catch (_) {}
  }

  // ------------------------------------------------------------------ reading
  Future<File> _file(String id) async => File('${(await getTemporaryDirectory()).path}/status_$id.jpg');

  /// Downloads and decrypts one update.
  Future<StatusSlide?> _open(String id, String sealed, String ownerKey, DateTime at) async {
    try {
      final k = await E2E.instance.open(sealed, ownerKey);
      final key = base64Decode(k['k'] as String);
      final d = await Api.instance.request('GET', '/v1/status/$id/body');
      final clear = await E2E.instance.unlock(base64Decode(d['body'] as String), key);
      final p = jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
      final StatusSlide slide;
      final film = p['type'] == 'video' ? StoryFilm.read(p['v']) : null;
      if (p['type'] == 'photo' || film != null) {
        final f = await _file(id);
        if (!await f.exists()) await f.writeAsBytes(base64Decode(p['img'] as String), flush: true);
        slide = StatusSlide.photo(f.path, caption: p['caption'] as String?, at: at, remoteId: id)..video = film;
      } else {
        slide = StatusSlide.text(p['text'] as String? ?? '', (p['bg'] as int?) ?? 0xFFC8553D, at: at, remoteId: id);
      }
      slide.audio = (p['audio'] as Map?)?.cast<String, dynamic>();
      slide.reshared = p['rs'] == true;
      _missed.remove(id);
      return slide;
    } catch (e) {
      if (e is! ApiException || e.status != 404) _missed.add(id);
      return null; // expired, deleted, or not decryptable on this phone
    }
  }

  Future<void> _loadSeen() async {
    if (_seenLoaded) return;
    final p = await SharedPreferences.getInstance();
    _seen = (p.getStringList('status_seen') ?? []).toSet();
    _noticed = (p.getStringList('status_noticed') ?? []).toSet();
    _seenLoaded = true;
  }

  Future<void> _saveSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('status_seen', _seen.toList());
  }

  static Future<File> _store(String uid) async => File('${(await getApplicationDocumentsDirectory()).path}/stories_$uid.json');

  /// The stories this phone had last time, before the network answers.
  Future<void> restore(String uid) async {
    try {
      final f = await _store(uid);
      if (!await f.exists()) return;
      await _loadSeen();
      final d = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final (others, mine) = readStored(d, DateTime.now(), (p) => File(p).existsSync());
      for (final i in others) {
        for (final x in i.slides) {
          if (_seen.contains(x.remoteId)) x.seen = true;
        }
        i.seen = i.slides.every((x) => x.seen);
      }
      if (_s.statuses.isEmpty && _s.myStatuses.isEmpty) _s.useRealStatuses(others, mine);
    } catch (_) {}
  }

  static Map<String, dynamic> stored(List<StatusItem> others, List<StatusSlide> mine) => {
        'mine': [for (final x in mine) if (x.remoteId != null) x.toJson()],
        'others': [
          for (final i in others)
            {'n': i.name, 'i': i.initials, 'c': i.colorIndex, 'o': i.ownerId, 's': [for (final x in i.slides) if (x.remoteId != null) x.toJson()]},
        ],
      };

  /// Leaves out what is over (24 hours) and photos Android has cleared away.
  static (List<StatusItem>, List<StatusSlide>) readStored(Map<String, dynamic> d, DateTime now, bool Function(String path) has) {
    List<StatusSlide> slides(Object? l) => [
          for (final x in (l as List? ?? []))
            if (now.difference(DateTime.fromMillisecondsSinceEpoch((x as Map)['at'] as int)) < const Duration(hours: 24) && (x['p'] == null || has(x['p'] as String))) StatusSlide.fromJson(x.cast<String, dynamic>()),
        ];
    final others = <StatusItem>[];
    for (final i in (d['others'] as List? ?? [])) {
      final m = (i as Map).cast<String, dynamic>();
      final l = slides(m['s']);
      if (l.isEmpty) continue;
      others.add(StatusItem(m['n'] as String, m['i'] as String, m['c'] as int, _ago(l.last.at), l, seen: l.every((x) => x.seen), ownerId: m['o'] as String?));
    }
    return (others, slides(d['mine']));
  }

  Future<void> _keep() async {
    final uid = Api.instance.userId;
    if (uid == null) return;
    try {
      final f = await _store(uid);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(stored(_s.statuses, _s.myStatuses)), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  /// Fetches my updates and everyone else's.
  /// Asked for again while it runs: it runs once more afterwards.
  Future<void> refresh() {
    final now = _running;
    if (now != null) {
      _again = true; // something new arrived meanwhile
      return now;
    }
    return _running = _refresh().whenComplete(() {
      _running = null;
      if (!_again) return;
      _again = false;
      refreshSoon();
    });
  }

  Future<void>? _running;

  /// The last refresh got its answer from the server.
  bool _answered = false;

  /// Stories the server has, but that didn't come down (no internet, usually).
  final _missed = <String>{};

  /// Waits until [found] says yes: first for what is loading already, then for a fresh list.
  /// False: it isn't known whether the story still exists.
  Future<bool> load(String id, bool Function() found) async {
    // The app may only just be starting.
    for (var i = 0; !Messenger.instance.active && i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (found()) return true;
    }
    final now = _running;
    if (now != null) {
      await now;
      if (found()) return true;
    }
    await refresh();
    return found() || (_answered && !_missed.contains(id));
  }

  Future<void> _refresh() async {
    _answered = false;
    if (!Messenger.instance.active) return;
    try {
      await _loadSeen();
      final me = Api.instance.userId!;
      // Mine
      // Asked for together: stories are on screen sooner.
      final before = {for (final x in _s.myStatuses) if (x.remoteId != null) x};
      final [mine, feed] = await Future.wait([Api.instance.request('GET', '/v1/status/mine'), Api.instance.request('GET', '/v1/status/feed')]);
      final myKey = E2E.instance.publicKey;
      final known = {for (final x in _s.myStatuses) if (x.remoteId != null) x.remoteId!: x};
      final myList = <StatusSlide>[];
      final rows = (mine['statuses'] as List? ?? []).cast<Map<String, dynamic>>();
      final slides = await Future.wait([
        for (final m in rows)
          known[m['id']] != null
              ? Future.value(known[m['id']])
              : _open(m['id'] as String, m['sealed'] as String, myKey, DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int)),
      ]);
      for (final (n, m) in rows.indexed) {
        final st = slides[n];
        if (st == null) continue;
        final v = (m['views'] as int?) ?? 0;
        if (v > st.views) st.views = v;
        st.likes = (m['likes'] as int?) ?? 0;
        myList.add(st);
      }
      // Others
      final oldSlides = {for (final it in _s.statuses) for (final sl in it.slides) if (sl.remoteId != null) sl.remoteId!: sl};
      final byOwner = <String, List<StatusSlide>>{};
      // Download all new ones together, not one after another.
      final opened = <String, StatusSlide?>{};
      await Future.wait([
        for (final m in (feed['statuses'] as List? ?? []).cast<Map<String, dynamic>>())
          if (m['owner_id'] != me && m['x25519'] != null && oldSlides[m['id']] == null)
            _open(m['id'] as String, m['sealed'] as String, m['x25519'] as String, DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int))
                .then((v) => opened[m['id'] as String] = v)
                .catchError((_) => null),
      ]);
      final owners = <String, Map<String, dynamic>>{};
      for (final r in (feed['statuses'] as List? ?? [])) {
        final m = r as Map<String, dynamic>;
        final id = m['id'] as String;
        final owner = m['owner_id'] as String;
        final ownerKey = m['x25519'] as String?;
        if (owner == me || ownerKey == null) continue;
        final at = DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int);
        final st = oldSlides[id] ?? opened[id];
        if (st == null) continue;
        st.seen = _seen.contains(id) || m['viewed'] == 1;
        st.liked = m['liked'] == 1;
        st.mentionsMe = m['mentioned'] == 1;
        st.canReshare = st.mentionsMe && m['allow_share'] == 1;
        byOwner.putIfAbsent(owner, () => []).add(st);
        owners[owner] = m;
      }
      final items = <StatusItem>[];
      byOwner.forEach((owner, slides) {
        slides.sort((a, b) => a.at.compareTo(b.at));
        final m = owners[owner]!;
        final name = Messenger.instance.nameFor(owner, phone: m['phone'] as String?, profileName: m['name'] as String?);
        items.add(StatusItem(
          name,
          Messenger.initialsOf(name),
          owner.codeUnits.fold<int>(0, (a, b) => a + b) % 7,
          _ago(slides.last.at),
          slides,
          seen: slides.every((x) => x.seen),
          ownerId: owner,
        ));
      });
      items.sort((a, b) => b.slides.last.at.compareTo(a.slides.last.at));
      if (Api.instance.userId != me) return; // another account was opened meanwhile
      _s.useRealStatuses(items, mergeMine(myList, before, _s.myStatuses));
      _answered = true;
      unawaited(_keep());
      unawaited(_films());
      for (final owner in byOwner.keys) {
        unawaited(Messenger.instance.ensurePeer(owner));
      }
      lastError = null;
    } on ApiException catch (e) {
      lastError = e.message;
    } catch (_) {}
  }

  bool _fetching = false;

  /// On Wi-Fi, the next films are here before anyone opens them.
  Future<void> _films() async {
    if (_fetching) return;
    _fetching = true;
    try {
      await StoryFilm.sweep();
      final want = [for (final i in _s.statuses) if (!_s.hiddenStatus.contains(i.ownerId)) ...i.slides.where((x) => x.isVideo && !x.seen).take(2)].take(6).toList();
      if (want.isEmpty || !(await Connectivity().checkConnectivity()).contains(ConnectivityResult.wifi)) return;
      for (final x in want) {
        await StoryFilm.file(x);
      }
    } catch (_) {
    } finally {
      _fetching = false;
    }
  }

  /// My stories after a refresh. [server]: what it had when asked. [before]: those of mine it had then, [now]: my list now.
  /// What I posted or deleted while the answer was on its way counts, not the older answer.
  static List<StatusSlide> mergeMine(List<StatusSlide> server, Set<StatusSlide> before, List<StatusSlide> now) {
    final gone = {for (final x in before) if (!now.contains(x)) x.remoteId};
    final posted = {for (final x in now) if (x.remoteId != null) x.remoteId};
    return [
      for (final x in server)
        if (now.contains(x) || (!posted.contains(x.remoteId) && !gone.contains(x.remoteId))) x,
      for (final x in now)
        if (!server.contains(x) && !before.contains(x)) x,
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  /// Downloads + decrypts a status song (cached).
  Future<String?> audioFile(StatusSlide st) async {
    if (st.audioPath != null && File(st.audioPath!).existsSync()) return st.audioPath;
    final a = st.audio;
    if (a == null || !safeId(a['id'])) return null;
    try {
      final f = File('${(await getTemporaryDirectory()).path}/status_audio_${a['id']}');
      if (!await f.exists()) {
        final blob = await Api.instance.download(a['id'] as String);
        await f.writeAsBytes(await E2E.unlockInBackground(blob, base64Decode(a['k'] as String)), flush: true);
      }
      st.audioPath = f.path;
      return f.path;
    } catch (_) {
      return null;
    }
  }

  bool _again = false;
  Set<String> _noticed = {};

  /// The dot on Updates: an unseen status that arrived since the tab was last open.
  bool get hasNew => _s.statuses.any((i) => !_s.hiddenStatus.contains(i.ownerId) && i.slides.any((x) => !x.seen && !_noticed.contains(x.remoteId)));

  Future<void> noticeAll() async {
    _noticed = {for (final i in _s.statuses) for (final x in i.slides) if (x.remoteId != null) x.remoteId!};
    _s.changed();
    try {
      await (await SharedPreferences.getInstance()).setStringList('status_noticed', _noticed.toList());
    } catch (_) {} // no storage in widget tests
  }

  /// Marks an update as seen (tells the owner once).
  void viewed(StatusItem item, StatusSlide st) {
    final id = st.remoteId;
    if (id == null || st.seen) return;
    st.seen = true;
    _seen.add(id);
    unawaited(_saveSeen());
    unawaited(Api.instance.request('POST', '/v1/status/$id/view').catchError((_) => <String, dynamic>{}));
  }

  /// Likes someone's story, or takes it back. Theirs to see, not a chat message.
  Future<void> like(StatusSlide st, bool on) async {
    final id = st.remoteId;
    if (id == null || st.liked == on) return;
    st.liked = on;
    _s.changed();
    try {
      await Api.instance.request('POST', '/v1/status/$id/like', {'on': on});
    } catch (_) {
      st.liked = !on;
      _s.changed();
    }
  }

  /// Puts a story I'm mentioned in into my own.
  /// False: its video didn't come down.
  Future<bool> reshare(StatusSlide st, {String caption = ''}) async {
    final mine = st.isPhoto ? StatusSlide.photo(st.imagePath, caption: caption) : StatusSlide.text(st.text, st.bg);
    mine
      ..reshared = true
      ..reshareOf = st.remoteId;
    if (st.isVideo) {
      final film = await StoryFilm.file(st);
      if (film == null) return false;
      // My own copy, with a key of its own: theirs goes when their story goes.
      mine
        ..videoPath = film
        ..video = {'dur': st.video!['dur'], 'w': st.video!['w'], 'h': st.video!['h'], 'ready': true};
    }
    final song = st.audio == null ? null : await audioFile(st);
    if (song != null) {
      mine.audioPath = song;
      mine.audio = {'start': st.audio!['start'], 'dur': st.audio!['dur'], 'name': st.audio!['name']};
    }
    _s.addMyStatus(mine);
    return true;
  }

  Timer? _soon;

  /// New status from someone (pushed live): refresh shortly.
  void refreshSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 600), () => unawaited(refresh()));
  }

  /// Someone just viewed one of my updates (pushed live).
  /// [more]: they also liked it, took that back, or reshared it.
  void onView(String statusId, String viewer, int at, {bool more = false}) {
    for (final st in _s.myStatuses) {
      if (st.remoteId == statusId) {
        st.viewerAt[viewer] = at;
        _s.changed();
        if (more) unawaited(loadViewers(st));
      }
    }
  }

  /// Loads who saw one of my updates into [StatusSlide.viewerAt].
  Future<void> loadViewers(StatusSlide st) async {
    final id = st.remoteId;
    if (id == null) return;
    try {
      final d = await Api.instance.request('GET', '/v1/status/$id/views');
      st.likedBy.clear();
      st.resharedBy.clear();
      for (final v in (d['views'] as List? ?? [])) {
        final m = v as Map<String, dynamic>;
        final who = m['viewer_id'] as String;
        st.viewerAt[who] = m['at'] as int;
        if (m['liked'] == 1) st.likedBy.add(who);
        if (m['reshared'] == 1) st.resharedBy.add(who);
      }
      st.likes = st.likedBy.length;
      if (st.viewerAt.length > st.views) st.views = st.viewerAt.length;
      _s.changed();
    } catch (_) {}
  }

  /// Viewers of an update: likes first, then newest first.
  List<({String name, String? photo, DateTime at, bool liked, bool reshared})> viewerList(StatusSlide st) {
    int first(String id) => st.likedBy.contains(id) || st.resharedBy.contains(id) ? 0 : 1;
    final l = st.viewerAt.entries.toList()
      ..sort((a, b) => first(a.key) != first(b.key) ? first(a.key) - first(b.key) : b.value.compareTo(a.value));
    return [
      for (final e in l)
        (
          name: Messenger.instance.nameFor(e.key),
          photo: Messenger.instance.photoOf(e.key),
          at: DateTime.fromMillisecondsSinceEpoch(e.value),
          liked: st.likedBy.contains(e.key),
          reshared: st.resharedBy.contains(e.key),
        ),
    ];
  }

  /// @mentions in my status: each person gets a note (with a small copy) in their chat with me.
  Future<void> _mention(StatusSlide st, Set<String> people) async {
    String? thumb;
    if (st.isPhoto && st.imagePath != null) thumb = await MediaFiles.preview(st.imagePath!, 540);
    for (final u in people) {
      final chat = await Messenger.instance.chatForUser(u);
      if (chat == null) continue;
      Messenger.instance.send(chat, '', extra: {
        'mention': {
          'id': st.remoteId,
          't': (st.isPhoto ? (st.caption ?? '') : (st.text ?? '')).split('\n').first,
          if (!st.isPhoto) 'bg': st.bg,
          if (thumb != null) 'th': thumb,
        },
      });
    }
  }

  /// Reply to a status: goes to the owner's chat with a small copy of the status on top.
  Future<void> reply(StatusItem item, StatusSlide st, String text) async {
    final owner = item.ownerId;
    if (owner == null) return;
    final chat = Messenger.instance.chatWithUser(owner, item.name, '', null);
    final what = st.isPhoto ? ((st.caption ?? '').isEmpty ? st.kindName : st.caption!) : (st.text ?? '');
    String? thumb;
    if (st.isPhoto && st.imagePath != null) thumb = await MediaFiles.preview(st.imagePath!, 160);
    Messenger.instance.send(chat, text, extra: {
      'sr': {
        'n': item.name,
        't': what.split('\n').first,
        if (!st.isPhoto) 'bg': st.bg,
        if (thumb != null) 'th': thumb,
        if (st.remoteId != null) 'id': st.remoteId,
      },
    });
  }

  /// The story's own picture, while it is still on this phone. Small copies sent by older versions are blurry.
  File? pictureOf(Object? id) {
    if (id is! String || id.isEmpty) return null;
    for (final x in [..._s.myStatuses, for (final i in _s.statuses) ...i.slides]) {
      if (x.remoteId != id || !x.isPhoto || x.imagePath == null) continue;
      final f = File(x.imagePath!);
      return f.existsSync() ? f : null;
    }
    return null;
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final time = '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    return DateTime.now().day == t.day ? 'Today, $time' : 'Yesterday, $time';
  }
}
