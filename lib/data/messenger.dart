import 'emoji_motion.dart';
import 'sticker_packs.dart';
import 'web_link.dart';
import 'downloads.dart';
import 'day_profile.dart';
import 'assistant.dart';
import '../screens/chat/ghost_send.dart' show slowLabel;
import '../widgets/dust.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'dart:isolate';
import 'identities.dart';
import 'screen_share.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart' show Sha512;
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/io.dart';

import '../config.dart';
import 'api.dart';
import 'bubble_lines.dart';
import 'big_files.dart';
import 'app_state.dart';
import 'contacts.dart';
import 'e2e.dart';
import 'media.dart';
import 'models.dart';
import '../theme/topic_colors.dart';
import 'push.dart';
import 'notifier.dart';
import 'side_link.dart';
import 'capsules.dart';
import 'calls.dart';
import 'call_about.dart';
import 'group_calls.dart';
import 'voice_rooms.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'status_service.dart';
import 'channels.dart';

/// Who hears of my new number.
enum NumberNews { contacts, chats, nobody }

/// Someone we chat with: their public key is cached so we can encrypt.
class Peer {
  final String id;
  String name;
  String phone;
  String about;
  String? key;
  /// The name they show me; [name] is the phone book's, if saved.
  String profile = '';
  int photoVer = 0;
  String? photo;
  /// Shown instead of a number I may not see.
  String username = '';
  /// The wide picture behind their photo.
  int coverVer = 0;
  String? cover;
  Peer(this.id, this.name, this.phone, this.about, this.key);

  Map<String, dynamic> toJson() => {'name': name, 'phone': phone, 'about': about, 'key': key, 'pv': photoVer, 'photo': photo, if (coverVer > 0) 'cv': coverVer, if (cover != null) 'cover': cover, if (profile.isNotEmpty) 'pn': profile, if (username.isNotEmpty) 'un': username};
  factory Peer.fromJson(String id, Map<String, dynamic> j) =>
      Peer(id, j['name'] as String? ?? '', j['phone'] as String? ?? '', j['about'] as String? ?? '', j['key'] as String?)
        ..profile = j['pn'] as String? ?? ''
        ..username = j['un'] as String? ?? ''
        ..photoVer = (j['pv'] as int?) ?? 0
        ..photo = j['photo'] as String?
        ..coverVer = (j['cv'] as int?) ?? 0
        ..cover = j['cover'] as String?;
}

/// Real 1:1 messaging: encrypts on this phone, relays through the server,
/// receives live over a WebSocket and keeps chats in a file on this phone.
class Messenger {
  Messenger._();
  static final Messenger instance = Messenger._();

  String? _uid;
  final Map<String, Peer> _peers = {};
  IOWebSocketChannel? _ws;
  bool _wsReady = false;

  /// The phone has internet, as far as it knows. A message that doesn't get through after all is marked [Message.late].
  bool get live => _wsReady || _netKey != ConnectivityResult.none.name;
  final _acks = <String, Completer<bool>>{};

  /// Sends a message over the open socket (fast: no new request, the server
  /// answers "accepted" at once). Falls back to a normal request.
  Future<void> _post(String path, Map<String, dynamic> body) async {
    final ws = _ws;
    if (ws != null && _wsReady) {
      final rid = _newId();
      final done = Completer<bool>();
      _acks[rid] = done;
      try {
        ws.sink.add(jsonEncode({'type': 'send', 'rid': rid, 'path': path, 'body': body}));
        final ok = await done.future.timeout(const Duration(milliseconds: 2500), onTimeout: () => false);
        if (ok) return;
        // No answer: the socket is dead (network changed). Reconnect right away.
        if (identical(_ws, ws)) {
          _backoff = 1;
          _dropped();
        }
      } catch (_) {
      } finally {
        _acks.remove(rid);
      }
    }
    await Api.instance.request('POST', path, body);
  }
  StreamSubscription<dynamic>? _sub;
  Timer? _retry, _ping, _saveTimer, _presenceTimer, _purgeTimer;
  int _backoff = 1;
  DateTime _lastHeard = DateTime(0);
  StreamSubscription<List<ConnectivityResult>>? _net;

  /// Network came back / switched (Wi-Fi <-> mobile): reconnect at once.
  void _watchNetwork() {
    // Android reports "changes" very often (signal, 5G/4G); only act when the
    // kind of network really changes, and never kill a socket that still answers.
    _net ??= Connectivity().onConnectivityChanged.listen((r) {
      final key = (r.map((e) => e.name).toList()..sort()).join(',');
      if (key == _netKey) return;
      final first = _netKey == null;
      _netKey = key;
      if (first || _uid == null || _paused || r.contains(ConnectivityResult.none)) return;
      if (_ws == null || !_wsReady) {
        _backoff = 1;
        _retry?.cancel();
        unawaited(_connect());
        return;
      }
      // Ask the socket; if it doesn't answer in 4 s it died with the old network.
      final asked = DateTime.now();
      try {
        _ws?.sink.add('ping');
      } catch (_) {}
      Timer(const Duration(seconds: 4), () {
        if (_ws != null && _lastHeard.isBefore(asked)) {
          _backoff = 1;
          _dropped();
        }
      });
    });
  }

  String? _netKey;

  /// For Settings > Connection check: is the live connection working, and how fast.
  Future<Map<String, Object?>> connectionCheck() async {
    final out = <String, Object?>{'live': _ws != null && _wsReady};
    if (_ws != null && _wsReady) {
      final asked = DateTime.now();
      try {
        _ws?.sink.add('ping');
      } catch (_) {}
      for (var i = 0; i < 50 && !_lastHeard.isAfter(asked); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      out['liveMs'] = _lastHeard.isAfter(asked) ? _lastHeard.difference(asked).inMilliseconds : null;
    }
    try {
      final t = DateTime.now();
      final d = await Api.instance.request('GET', '/v1/users/$_uid/presence');
      out['serverMs'] = DateTime.now().difference(t).inMilliseconds;
      out['serverSeesOnline'] = d['online'] == true;
    } catch (_) {
      out['serverMs'] = null;
    }
    return out;
  }

  // ------------------------------------------------------------------ chat list presence
  Timer? _listPresence;

  /// Chat list is on screen: green dot for whoever is online (live updates
  /// arrive over the socket; re-subscribed every minute).
  void watchListPresence(bool on) {
    _listPresence?.cancel();
    _listPresence = null;
    if (!on) return;
    unawaited(_pullListPresence());
    _listPresence = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_pullListPresence()));
  }

  Future<void> _pullListPresence() async {
    if (_uid == null || _paused) return;
    final chats = _s.chats.where((c) => c.isReal && c.peerId != null && c.groupId == null && !c.isNotes && !c.archived).toList()
      ..sort((a, b) => (b.messages.isEmpty ? DateTime(0) : b.messages.last.time).compareTo(a.messages.isEmpty ? DateTime(0) : a.messages.last.time));
    final ids = [for (final c in chats.take(60)) c.peerId!];
    if (ids.isEmpty) return;
    try {
      final d = await Api.instance.request('POST', '/v1/users/presence', {'ids': ids});
      final users = (d['users'] as Map?)?.cast<String, dynamic>() ?? {};
      for (final c in chats) {
        final u = users[c.peerId];
        if (u is Map) {
          c.presence = _presenceText(u.cast<String, dynamic>());
          c.hidesOnline = u['hidden'] == true;
        }
      }
      _s.changed();
    } catch (_) {}
  }
  bool _paused = false;
  bool _syncing = false;
  final Set<String> _handled = {};
  final Map<String, Timer> _typingTimers = {};
  DateTime _lastTypingSent = DateTime(0);
  Chat? _typingIn;
  Timer? _typingIdle;
  Future<void> _typingLine = Future.value();
  final _rnd = Random.secure();

  AppState get _s => AppState.instance;
  bool get active => _uid != null;

  // ------------------------------------------------------------------ start / stop
  Future<void> start() async {
    if (!kHasBackend || !Api.instance.loggedIn) return;
    var uid = Api.instance.userId;
    if (uid == null) {
      try {
        final d = await Api.instance.request('GET', '/v1/me');
        uid = (d['user'] as Map<String, dynamic>)['id'] as String;
        await Api.instance.rememberUserId(uid);
      } catch (_) {
        return;
      }
    }
    if (_uid != uid) {
      _uid = uid;
      await E2E.instance.load(uid);
      await _loadLocal(uid);
      // Not awaited: saved chats must not wait for the network.
      unawaited(_publishKey(uid));
      _dropMissingPhotos();
      _s.removeListener(_scheduleSave);
      _s.addListener(_scheduleSave);
      _s.useRealStatuses([], []);
      await StatusService.instance.restore(uid);
    }
    _paused = false;
    await _loadWaiting();
    unawaited(_connect());
    unawaited(SideLinks.instance.start());
    unawaited(Push.instance.start());
    unawaited(StatusService.instance.refresh());
    unawaited(_pullPrivacy());
    ContactBook.instance.onLoaded = _applyProfileNames;
    ContactBook.instance.onUsers = (l) => unawaited(_takeContacts(l));
    unawaited(Identities.instance.start(uid));
    _resumeLive();
    _closeOldScreens();
    unawaited(_loadBlocks());
    unawaited(CallService.instance.loadLog());
    unawaited(_loadReminders());
    unawaited(MediaFiles.partial().then(BigFiles.sweep).then((_) {}, onError: (_) {}));
    unawaited(Capsules.keepAll());
    _ensureNotes();
    unawaited(_syncScheduled());
    unawaited(WebLink.instance.start(uid));
    unawaited(Downloads.instance.restore());
    unawaited(StickerPacks.instance.load());
    unawaited(EmojiMotion.load());
    unawaited(_fetchWelcomes());
    unawaited(Assistant.catchUp());
    unawaited(DayProfile.instance.sync());
    // Keeps "My contacts" privacy and contact names up to date.
    unawaited(ContactBook.instance.load().then((_) {}, onError: (_) {}));
    unawaited(_refreshPeers());
    unawaited(_ensureMyPhoto());
    unawaited(loadGroups().then((_) => _mergeNotificationReplies()));
    _purge();
    _purgeTimer?.cancel();
    _purgeTimer = Timer.periodic(const Duration(seconds: 20), (_) => _purge());
  }

  // ------------------------------------------------------------------ block / report
  final Set<String> blockedIds = {};

  Future<void> _loadBlocks() async {
    try {
      final d = await Api.instance.request('GET', '/v1/blocks');
      blockedIds
        ..clear()
        ..addAll([for (final x in (d['blocked'] as List? ?? [])) x.toString()]);
      _s.changed();
    } catch (_) {}
  }

  bool isBlocked(String? id) => id != null && blockedIds.contains(id);

  Future<void> setBlocked(String id, bool block) async {
    await Api.instance.request(block ? 'PUT' : 'DELETE', '/v1/blocks/$id');
    block ? blockedIds.add(id) : blockedIds.remove(id);
    _s.changed();
  }

  /// Report a user; optionally share their last 5 messages from this chat and block them.
  Future<void> report(Chat chat, {required bool includeMessages, required bool alsoBlock}) async {
    final evidence = includeMessages
        ? [for (final m in chat.messages.where((m) => !m.fromMe && m.kind != MsgKind.system && !m.deleted).toList().reversed.take(5).toList().reversed) m.text]
        : <String>[];
    await Api.instance.request('POST', '/v1/reports', {'user': chat.peerId, 'reason': 'spam', 'evidence': evidence, 'block': alsoBlock});
    if (alsoBlock) blockedIds.add(chat.peerId!);
    _s.changed();
  }

  // ------------------------------------------------------------------ safety number
  /// 60-digit number both people see; it matches only if no one swapped keys.
  Future<String?> safetyNumber(String peerId) async {
    final p = _peers[peerId];
    if (p?.key == null || _uid == null) return null;
    final mine = E2E.instance.publicKey;
    final keys = [mine, p!.key!]..sort();
    final digest = await Sha512().hash(utf8.encode('baatly-safety-v1|${keys[0]}|${keys[1]}'));
    final b = digest.bytes;
    final groups = <String>[];
    for (var i = 0; i < 12; i++) {
      var n = 0;
      for (var j = 0; j < 5; j++) {
        n = (n * 256 + b[i * 5 + j]) % 100000;
      }
      groups.add(n.toString().padLeft(5, '0'));
    }
    return groups.join(' ');
  }

  // ------------------------------------------------------------------ privacy & profile photo
  Future<void> _pullPrivacy() async {
    try {
      final d = await Api.instance.request('GET', '/v1/me/privacy');
      _s.applyPrivacyJson(d['privacy'] as Map<String, dynamic>);
    } catch (_) {}
  }

  /// Saves privacy settings on the server (which enforces them).
  Future<String?> pushPrivacy() async {
    try {
      await Api.instance.request('PUT', '/v1/me/privacy', {'privacy': _s.privacyJson()});
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return "Couldn't save. Check your internet.";
    }
  }

  Future<void> uploadMyPhoto(String path) async {
    // A tiny one goes ahead, so people who are online see it at once.
    unawaited(() async {
      try {
        final mini = await FlutterImageCompress.compressWithFile(path, minWidth: 192, minHeight: 192, quality: 62);
        if (mini != null && mini.length < 11500) await Api.instance.request('POST', '/v1/me/photo/live', {'mini': base64Encode(mini)});
      } catch (_) {}
    }());
    final bytes = await MediaFiles.photoBytes(path);
    await Api.instance.request('PUT', '/v1/me/photo', {'photo': base64Encode(bytes)});
  }

  Future<void> uploadMyCover(String path) async {
    await Api.instance.request('PUT', '/v1/me/cover', {'photo': base64Encode(await File(path).readAsBytes())});
  }

  Future<void> removeMyCover() async {
    await Api.instance.request('DELETE', '/v1/me/cover');
  }

  Future<void> removeMyPhoto() async {
    await Api.instance.request('DELETE', '/v1/me/photo');
  }

  /// My photo: on this phone but not on the server -> upload it again;
  /// on the server but not on this phone (fresh login) -> download it.
  Future<void> _ensureMyPhoto() async {
    final uid = _uid;
    if (uid == null) return;
    try {
      final path = _s.myPhoto;
      final have = path != null && File(path).existsSync();
      final d = await Api.instance.request('GET', '/v1/users/$uid');
      final cv = ((d['user'] as Map)['cover_ver'] as num?)?.toInt() ?? 0;
      final cover = _s.myCover;
      final haveCover = cover != null && File(cover).existsSync();
      if (cv == 0 && haveCover) {
        unawaited(uploadMyCover(cover).catchError((_) {}));
      } else if (cv > 0 && !haveCover) {
        final r = await Api.instance.request('GET', '/v1/users/$uid/cover');
        final p = await _savePhoto('me_cover_$cv.jpg', r['photo'] as String);
        _s.toggle(() => _s.myCover = p);
      }
      final ver = ((d['user'] as Map)['photo_ver'] as num?)?.toInt() ?? 0;
      if (ver == 0 && have) {
        await uploadMyPhoto(path!);
      } else if (ver > 0 && !have) {
        final r = await Api.instance.request('GET', '/v1/users/$uid/photo');
        final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
        await dir.create(recursive: true);
        final f = File('${dir.path}/me_$ver.jpg');
        await f.writeAsBytes(base64Decode(r['photo'] as String), flush: true);
        _s.myPhoto = f.path;
        _syncNotesProfile();
        _s.changed();
      }
    } catch (_) {}
  }

  /// Photos saved before (old login / restored backup) whose files are gone:
  /// show initials now, the refresh below downloads them again.
  void _dropMissingPhotos() {
    for (final p in _peers.values) {
      if (p.photo != null && !File(p.photo!).existsSync()) p.photo = null;
    }
    for (final c in _s.chats) {
      if (c.photo != null && !c.isNotes && !File(c.photo!).existsSync()) {
        c.photo = null;
        if (c.groupId != null) c.photoVer = 0;
      }
    }
    final mine = _s.myPhoto;
    if (mine != null && !File(mine).existsSync()) _s.myPhoto = null;
    _syncNotesProfile();
  }

  bool _takingContacts = false;

  /// Photos of everyone in my phone book, before I open their chat.
  Future<void> _takeContacts(List<Map<String, dynamic>> users) async {
    if (_takingContacts) return;
    _takingContacts = true;
    final me = _uid;
    // Without a photo here first.
    final l = [...users]..sort((a, b) => (_peers[a['id']]?.photo == null ? 0 : 1).compareTo(_peers[b['id']]?.photo == null ? 0 : 1));
    try {
      for (var k = 0; k < l.length && _uid == me; k += 6) {
        await Future.wait(l.skip(k).take(6).map((u) async {
          try {
            await _takePeer(u);
          } catch (_) {}
        }));
      }
    } finally {
      _takingContacts = false;
    }
    if (_uid != me) return;
    _s.changed();
    _scheduleSave();
  }

  /// Everyone's latest name/about/photo, a few at a time so photos show up fast.
  Future<void> _refreshPeers() async {
    final ids = [for (final c in _s.chats) if (c.peerId != null && !c.isNotes && c.groupId == null) c.peerId!]
      // Chats without a photo first.
      ..sort((a, b) => ((_peers[a]?.photo == null) ? 0 : 1).compareTo((_peers[b]?.photo == null) ? 0 : 1));
    for (var i = 0; i < ids.length; i += 80) {
      try {
        final d = await Api.instance.request('POST', '/v1/users/batch', {'ids': ids.skip(i).take(80).toList()});
        final users = (d['users'] as List).cast<Map<String, dynamic>>();
        for (var k = 0; k < users.length; k += 6) {
          await Future.wait(users.skip(k).take(6).map(_takePeer));
        }
      } catch (_) {}
    }
    _s.changed();
  }

  /// Replies sent from a notification while the app was closed.
  /// Read from their notification while BAATLY was closed.
  final _readOutside = <String>{};

  Future<void> _mergeNotificationReplies() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final read = p.getStringList('notif_read') ?? const <String>[];
      if (read.isNotEmpty) {
        // "Mark as read" on a notification. What isn't here yet is still on its way.
        _readOutside.addAll(read);
        await p.remove('notif_read');
        for (final c in _s.chats) {
          if (c.unread == 0) continue;
          for (final m in c.messages.where((m) => !m.fromMe && !m.readSent && _readOutside.remove(m.id)).toList()) {
            m.readSent = true;
            if (c.unread > 0) c.unread--;
            final t = c.topicById(m.topic);
            if (t != null && t.unread > 0) t.unread--;
          }
        }
        _s.changed();
        unawaited(_saveNow());
      }
      final out = p.getStringList('notif_outbox') ?? [];
      if (out.isEmpty) return;
      final keep = <String>[];
      for (final e in out) {
        final j = jsonDecode(e) as Map<String, dynamic>;
        // A reply sent from the other account's notification waits for that account.
        if (j['acct'] != null && j['acct'] != _uid) {
          keep.add(e);
          continue;
        }
        final target = j['chat'] as String;
        Chat? chat;
        for (final c in _s.chats) {
          if (c.peerId == target || c.groupId == target) chat = c;
        }
        if (chat == null || chat.messages.any((m) => m.id == j['id'])) continue;
        chat.messages.add(Message(
          id: j['id'] as String,
          text: j['t'] as String,
          fromMe: true,
          time: DateTime.fromMillisecondsSinceEpoch(j['ts'] as int),
          status: MsgStatus.sent,
          expiresAt: ((j['ttl'] as int?) ?? 0) > 0 ? DateTime.fromMillisecondsSinceEpoch((j['ts'] as int) + (j['ttl'] as int) * 1000) : null,
        )..topic = chat.takeTopic(j['tp']));
        chat.messages.sort((a, b) => a.time.compareTo(b.time));
      }
      if (keep.isEmpty) {
        await p.remove('notif_outbox');
      } else {
        await p.setStringList('notif_outbox', keep);
      }
      _s.changed();
    } catch (_) {}
  }

  /// Disappearing messages: drop expired ones from this phone.
  void _purge() {
    final now = DateTime.now();
    var changed = false;
    for (final c in _s.chats) {
      final over = [for (final m in c.messages) if (m.expiresAt != null && m.expiresAt!.isBefore(now) && !m.leaving) m];
      if (over.isEmpty) continue;
      changed = true;
      _s.dissolve(c, over);
    }
    if (changed) _s.changed();
  }

  /// After restoring a backup with the old key: tell the server again.
  Future<void> republishKey() async {
    final uid = _uid;
    if (uid != null) await _publishKey(uid);
  }

  Future<void> _publishKey(String uid) async {
    try {
      final p = await SharedPreferences.getInstance();
      final k = 'e2e_published_$uid';
      // Publish on every start: the server may hold another key (same number set up elsewhere).
      await Api.instance.request('PUT', '/v1/keys', {'x25519': E2E.instance.publicKey});
      await p.setString(k, E2E.instance.publicKey);
    } catch (_) {
      // Retried on next start.
    }
  }

  Future<void> stop() async {
    await GroupCallService.instance.leaveRoom();
    VoiceRooms.instance.clear();
    _s.removeListener(_scheduleSave);
    await _saveNow();
    SideLinks.instance.stop();
    Downloads.instance.stop();
    WebLink.instance.stop();
    _closeSocket();
    _retry?.cancel();
    _uid = null;
    _purgeTimer?.cancel();
    _presenceTimer?.cancel();
    Push.instance.forget();
    _peers.clear();
    _handled.clear();
    _receipts.clear();
    _controls.clear();
  }

  void pause() {
    if (CallService.instance.current != null || GroupCallService.instance.current != null || GroupCallService.instance.room != null || ScreenShare.instance.sharing) return; // keep signalling alive during a call
    _paused = true;
    SideLinks.instance.stop();
    _closeSocket();
    _retry?.cancel();
    unawaited(_saveNow());
  }

  /// Chat for a notification's chat id (peer id or group id).
  Chat? chatById(String id) {
    for (final c in _s.chats) {
      if (c.peerId == id || c.groupId == id) return c;
    }
    return null;
  }

  void resume() {
    final merged = _mergeNotificationReplies();
    if (_uid == null) {
      unawaited(merged);
      unawaited(start());
      return;
    }
    _paused = false;
    unawaited(merged.then((_) => _connect()));
    unawaited(SideLinks.instance.start());
    unawaited(Capsules.keepAll());
    StatusService.instance.refreshSoon();
  }

  // ------------------------------------------------------------------ local storage
  Future<File> _file(String uid) async => File('${(await getApplicationDocumentsDirectory()).path}/chats_$uid.json');

  /// Chats this version couldn't read: kept as they are and saved again, never dropped.
  final _unread = <Map<String, dynamic>>[];

  static (List<Chat>, List<Map<String, dynamic>>, Map<String, Peer>) _readChats(Map<String, dynamic> j) {
    final chats = <Chat>[], unread = <Map<String, dynamic>>[], peers = <String, Peer>{};
    for (final c in (j['chats'] as List? ?? [])) {
      try {
        chats.add(Chat.fromJson(c as Map<String, dynamic>));
      } catch (_) {
        if (c is Map<String, dynamic>) unread.add(c);
      }
    }
    (j['peers'] as Map<String, dynamic>? ?? {}).forEach((id, v) {
      try {
        peers[id] = Peer.fromJson(id, v as Map<String, dynamic>);
      } catch (_) {} // fetched again from the server
    });
    return (chats, unread, peers);
  }

  Future<void> _loadLocal(String uid) async {
    final chats = <Chat>[];
    _peers.clear();
    _unread.clear();
    try {
      final f = await _file(uid);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        final r = _readChats(j);
        chats.addAll(r.$1);
        _unread.addAll(r.$2);
        _peers.addAll(r.$3);
      }
    } catch (_) {
      // Not readable at all: the next save would replace it, so keep a copy.
      try {
        final f = await _file(uid);
        await f.copy('${f.path}.damaged');
      } catch (_) {}
    }
    _s.useRealChats(chats);
  }

  /// Writes chats to disk right now (before a backup).
  Future<void> flushLocal() => _saveNow();

  /// The chats of a backup, together with what is on this phone now: a message that came while the
  /// backup was downloading must not be lost, nor may it replace the backup.
  Future<void> adoptBackup(String json) async {
    final uid = _uid;
    if (uid == null) throw StateError('logged out');
    final j = jsonDecode(json) as Map<String, dynamic>; // throws before anything has changed
    await _saveNow();
    _restoring = true;
    try {
      final old = _readChats(j);
      final now = _s.chats.where((c) => c.isReal).toList();
      final merged = mergeBackup(old.$1, now);
      _unread.addAll(old.$2);
      old.$3.forEach((id, p) => _peers.putIfAbsent(id, () => p));
      _s.useRealChats(merged);
    } finally {
      _restoring = false;
    }
    await _saveNow();
    _ensureNotes();
    _dropMissingPhotos();
    unawaited(_refreshPeers());
    unawaited(loadGroups());
  }

  /// [now] wins where both have the same message or chat setting; the backup fills in the rest.
  static List<Chat> mergeBackup(List<Chat> backup, List<Chat> now) {
    String key(Chat c) => c.isNotes ? 'notes' : c.groupId ?? c.peerId ?? c.id;
    final fresh = {for (final c in now) key(c): c};
    final out = <Chat>[];
    for (final c in backup) {
      final n = fresh.remove(key(c));
      if (n != null) {
        // What was here before goes under what came since.
        final have = {for (final m in n.messages) m.id};
        c.messages.removeWhere((m) => have.contains(m.id));
        c.messages.addAll(n.messages);
        c.messages.sort((a, b) => a.time.compareTo(b.time));
        c.unread = n.unread;
        for (final t in n.topics) {
          if (c.topicById(t.id) == null) c.topics.add(t);
        }
        if (n.members.isNotEmpty) {
          c.members = n.members;
          c.admins = n.admins;
          c.left = n.left;
        }
      }
      out.add(c);
    }
    return out..addAll(fresh.values);
  }

  void saveSoon() => _scheduleSave();

  void _scheduleSave() {
    if (_uid == null) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _saveNow);
  }

  Future<void>? _saving;
  bool _saveMore = false;
  bool _restoring = false;

  /// One at a time: two at once would write into the same file and spoil it. Asked for while one runs,
  /// it writes once more, and whoever asked waits for that.
  Future<void> _saveNow() {
    _saveTimer?.cancel();
    if (_saving != null) {
      _saveMore = true;
      return _saving!;
    }
    return _saving = () async {
      do {
        _saveMore = false;
        await _write();
      } while (_saveMore);
    }()
        .whenComplete(() => _saving = null);
  }

  Future<void> _write() async {
    if (_restoring) return;
    final uid = _uid;
    if (uid == null || !_s.realChats) return;
    if (_syncNotesProfile()) _s.changed();
    try {
      final data = jsonEncode({
        'chats': [..._s.chats.where((c) => c.isReal && !c.leaving).map((c) => c.toJson()), ..._unread],
        'peers': _peers.map((k, v) => MapEntry(k, v.toJson())),
      });
      final f = await _file(uid);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  // ------------------------------------------------------------------ socket
  Future<void> _connect() async {
    if (_uid == null || _ws != null || _paused) return;
    _retry?.cancel();
    final uri = Uri.parse('${kApiBase.replaceFirst(RegExp(r'^http'), 'ws')}/v1/ws');
    final ch = IOWebSocketChannel.connect(uri, headers: {'authorization': 'Bearer ${Api.instance.token}'});
    _ws = ch;
    _sub = ch.stream.listen(
      (d) {
        _lastHeard = DateTime.now();
        if (d is! String || d == 'pong') return;
        try {
          final ev = jsonDecode(d) as Map<String, dynamic>;
          if (ev['type'] == 'ack') {
            _acks.remove(ev['rid'])?.complete(ev['ok'] == true);
            return;
          }
          if (ev['type'] == 'signed_out') {
            // The server says why on the next request, and that one takes us to the login screen.
            unawaited(Api.instance.request('GET', '/v1/me').then((_) {}, onError: (_) {}));
            return;
          }
          if (ev['type'] == 'send_failed') {
            final m = _find(ev['msgId'] as String? ?? '');
            if (m != null && m.fromMe && (m.status == MsgStatus.sent || m.media?['uq'] == 1)) {
              m.status = MsgStatus.sending;
              for (final k in const ['sched', 'wo', 'un', 'uq']) {
                m.media?.remove(k);
              }
              m.error = _whyNot('${ev['error']}');
              _s.changed();
            }
            return;
          }
          unawaited(_onLive(ev));
        } catch (_) {}
      },
      onDone: _dropped,
      onError: (_) => _dropped(),
      cancelOnError: true,
    );
    try {
      await ch.ready;
    } catch (_) {
      _dropped();
      return;
    }
    _wsReady = true;
    _backoff = 1;
    _ping?.cancel();
    _lastHeard = DateTime.now();
    _ping = Timer.periodic(const Duration(seconds: 15), (_) {
      // Nothing back for a while = silently dead connection: reconnect.
      if (DateTime.now().difference(_lastHeard) > const Duration(seconds: 35)) {
        _backoff = 1;
        _dropped();
        return;
      }
      try {
        _ws?.sink.add('ping');
      } catch (_) {}
    });
    _watchNetwork();
    await sync();
    WebLink.instance.online();
    if (_listPresence != null) unawaited(_pullListPresence());
  }

  void _closeSocket() {
    _wsReady = false;
    for (final c in _acks.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _acks.clear();
    _ping?.cancel();
    _sub?.cancel();
    try {
      _ws?.sink.close();
    } catch (_) {}
    _ws = null;
  }

  void _dropped() {
    if (_ws == null) return;
    _closeSocket();
    if (_uid == null || _paused) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _backoff), () => unawaited(_connect()));
    _backoff = min(_backoff * 2, 5);
  }

  /// Picks up everything that arrived while we were away, then resends
  /// anything that didn't go out.
  Future<void> sync() async {
    if (_uid == null || _syncing) return;
    _syncing = true;
    try {
      // Page by page, until everything that waited is here.
      String? next = '';
      while (next != null) {
        final d = await Api.instance.request('GET', '/v1/inbox?limit=200${next.isEmpty ? '' : '&after=${Uri.encodeQueryComponent(next)}'}');
        final done = <String>[];
        for (final e in (d['events'] as List? ?? [])) {
          final ev = e as Map<String, dynamic>;
          if (await _handle(ev)) done.add(ev['id'] as String);
        }
        if (done.isNotEmpty) await Api.instance.request('POST', '/v1/inbox/ack', {'ids': done});
        next = d['next'] as String?;
      }
      for (final c in _s.chats.where((c) => c.isReal).toList()) {
        for (final m in c.messages.where((m) => m.fromMe && m.status == MsgStatus.sending && m.error == null && !m.busy && m.media?['paused'] != true && m.media?['uq'] != 1 && !_held.contains(m.id)).toList()) {
          // Files go in the background so text messages aren't stuck behind them.
          if (_fileKinds.contains(m.kind)) {
            unawaited(_deliver(c, m));
          } else {
            await _deliver(c, m);
          }
        }
      }
      unawaited(_syncScheduled());
      unawaited(VoiceRooms.instance.refresh());
      unawaited(_fetchWelcomes());
      await _retryRecalls();
      await _flushControls();
      await _flushReceipts();
      for (final id in _unsentReactions.toList()) {
        final m = _find(id);
        if (m == null) {
          _unsentReactions.remove(id);
        } else {
          await sendReaction(m);
        }
      }
    } catch (_) {
    } finally {
      _syncing = false;
    }
  }

  Future<void> _onLive(Map<String, dynamic> ev) async {
    final id = ev['id'] as String?;
    if (await _handle(ev) && id != null) {
      try {
        await Api.instance.request('POST', '/v1/inbox/ack', {'ids': [id]});
      } catch (_) {}
    }
  }

  /// Returns true when the event is safely stored and can be removed from the server.
  Future<bool> _handle(Map<String, dynamic> ev) async {
    final id = ev['id'] as String?;
    if (id != null && _handled.contains(id)) return true;
    bool ok;
    switch (ev['type']) {
      case 'msg':
        ok = await _onMessage(ev);
      case 'receipt':
        ok = await _takeReceipt(ev);
      case 'typing' || 'typing_stop':
        _onTyping(ev);
        ok = false;
      case 'presence':
        _onPresence(ev);
        ok = false;
      case 'group':
        ok = await _onGroupEvent(ev);
      case 'self':
        ok = await _onSelf(ev);
      case 'web_linked':
        WebLink.instance.onLinked(ev);
        ok = false;
      case 'web_gone':
        WebLink.instance.onGone(ev['session'] as String?);
        ok = false;
      case 'number':
        ok = await _onNumber(ev);
      case 'call':
        CallService.instance.onEvent(ev);
        ok = false;
      case 'share':
        ScreenShare.instance.onEvent(ev);
        ok = false;
      case 'gcall':
        GroupCallService.instance.onEvent(ev);
        ok = false;
      case 'voice':
        if (ev['action'] == 'started') {
          ok = await _onVoiceStarted(ev);
        } else {
          VoiceRooms.instance.onState(ev);
          ok = false;
        }
      case 'profile':
        unawaited(_onProfile(ev['user'] as String));
        ok = false;
      case 'photo':
        unawaited(_onLivePhoto(ev['user'] as String, ev['mini'] as String));
        ok = false;
      case 'status':
        StatusService.instance.refreshSoon();
        ok = false;
      case 'channel':
        ChannelService.instance.onNewPost(ev['channel'] as String? ?? '');
        ok = false;
      case 'sched_sent':
        _schedSent(ev['msgId'] as String? ?? '');
        ok = false;
      case 'reminder':
        _onReminder(ev);
        ok = false;
      case 'status_view':
        StatusService.instance.onView(ev['statusId'] as String, ev['viewer'] as String, ev['at'] as int, more: ev.containsKey('liked'));
        ok = false;
      default:
        ok = true;
    }
    if (ok && id != null) _handled.add(id);
    return ok;
  }

  // ------------------------------------------------------------------ peers & chats
  final _keyChecked = <String, DateTime>{};

  final _keyChecks = <String, Future<Peer?>>{};

  /// The person to encrypt for. Uses the key saved on this phone so sending
  /// never waits; [_fixKey] checks it right after.
  Future<Peer> _peerToSeal(String id) => _peer(id);

  /// This person's key as the server has it now (asked at most once a minute). Null: offline.
  Future<Peer?> _freshKey(String id) {
    final last = _keyChecked[id];
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return Future.value(_peers[id]);
    return _keyChecks[id] ??= _checkKey(id).whenComplete(() {
      _keyChecks.remove(id);
    });
  }

  Future<Peer?> _checkKey(String id) async {
    try {
      final p = await _peer(id, refresh: true);
      _keyChecked[id] = DateTime.now();
      return p;
    } catch (_) {
      return null;
    }
  }

  /// The key used was out of date (they reinstalled): send it again with the
  /// new one, or they'd only see "couldn't be decrypted". Same message id, so it shows once.
  Future<void> _fixKey(Chat chat, String msgId, Map<String, dynamic> payload, Map<String, String?> used, {bool silent = false, String? onlyTo}) async {
    final stale = <String>[];
    await Future.wait(used.entries.map((e) async {
      final now = (await _freshKey(e.key))?.key;
      if (now != null && now != e.value) stale.add(e.key);
    }));
    if (stale.isEmpty) return;
    try {
      final r = await _seal(chat, msgId, payload, silent: silent, onlyTo: onlyTo);
      if (r == null) return;
      final bodies = r.$2['bodies'];
      if (bodies is Map) bodies.removeWhere((k, _) => !stale.contains(k));
      await _post(r.$1, r.$2);
    } catch (_) {}
  }

  Future<Peer> _peer(String id, {bool refresh = false}) async {
    final p = _peers[id];
    if (p != null && !refresh && p.key != null) return p;
    final d = await Api.instance.request('GET', '/v1/users/$id');
    return _takePeer(d['user'] as Map<String, dynamic>);
  }

  /// Keeps what the server says about a person.
  Future<Peer> _takePeer(Map<String, dynamic> u) async {
    final id = u['id'] as String;
    final p = _peers[id];
    final phone = _numberOf(p, u['phone'] as String? ?? '');
    final username = u['username'] as String? ?? '';
    final profile = u['name'] as String? ?? '';
    final name = ContactBook.instance.names[phone] ?? (p != null && !p.name.startsWith('+') ? p.name : null) ?? (profile.isNotEmpty ? profile : _noName(phone, username));
    final peer = Peer(id, name, phone, u['about'] as String? ?? '', u['x25519'] as String?)
      ..profile = profile
      ..username = username
      ..photoVer = p?.photoVer ?? 0
      ..photo = p?.photo
      ..coverVer = p?.coverVer ?? 0
      ..cover = p?.cover;
    if (p?.key != null && peer.key != null && p!.key != peer.key && _s.securityNotices) {
      // Like WhatsApp: tell the user their contact's security code changed (new phone / reinstall).
      for (final c in _s.chats) {
        if (c.peerId == id) {
          c.messages.add(Message(
            id: 'sys_key_${DateTime.now().millisecondsSinceEpoch}',
            text: "${p.name}'s security code changed. Tap to verify.",
            fromMe: false,
            time: DateTime.now(),
            kind: MsgKind.system,
          ));
        }
      }
    }
    _peers[id] = peer;
    for (final c in _s.chats) {
      if (c.peerId != id || c.isNotes) continue;
      c.phone = phone;
      c.username = username;
      if (u['request'] != true) {
        c.request = false;
      } else if (c.messages.any((m) => m.fromMe && m.kind != MsgKind.system && m.kind != MsgKind.call)) {
        unawaited(acceptRequest(c).then((_) {}, onError: (_) {})); // we talk already
      } else {
        c.request = true;
      }
    }
    if (_applyProfileName(peer)) _s.changed();
    final ver = (u['photo_ver'] as int?) ?? 0;
    final gone = peer.photo != null && !File(peer.photo!).existsSync();
    if (ver != peer.photoVer || (ver > 0 && (peer.photo == null || gone))) await _syncPhoto(peer, ver);
    // A chat that lost its photo gets it back.
    if (peer.photo != null) {
      for (final c in _s.chats) {
        if (c.peerId == id && !c.isNotes && c.photo != peer.photo) {
          c.photo = peer.photo;
          _s.changed();
        }
      }
    }
    final cv = (u['cover_ver'] as num?)?.toInt() ?? 0;
    if (cv != peer.coverVer || (cv > 0 && (peer.cover == null || !File(peer.cover!).existsSync()))) unawaited(_covers = _covers.then((_) => _syncCover(peer, cv))); // one at a time, photos go first
    return peer;
  }

  /// Their number as the server shows it to me. One that is in my own phone book is never lost.
  static String _numberOf(Peer? known, String shown) => shown.isEmpty && known != null && ContactBook.instance.names.containsKey(known.phone) ? known.phone : shown;

  static String _noName(String phone, String username) => phone.isNotEmpty ? ContactBook.pretty(phone) : (username.isNotEmpty ? '@$username' : 'BAATLY user');

  String usernameOf(String id) => _peers[id]?.username ?? '';

  /// The person with exactly this username, or null. They get to know it only when I write.
  Future<Peer?> findByUsername(String username) async {
    try {
      final d = await Api.instance.request('GET', '/v1/users/find?u=${Uri.encodeQueryComponent(username)}');
      return await _takePeer(d['user'] as Map<String, dynamic>);
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// From now on they see me like everyone else who isn't saved, and can call.
  Future<void> acceptRequest(Chat chat) async {
    if (chat.peerId == null) return;
    await Api.instance.request('POST', '/v1/users/${chat.peerId}/accept', {});
    chat.request = false;
    _s.changed();
    _scheduleSave();
    if (_s.activeChatId == chat.id) markRead(chat);
  }

  /// Someone I haven't saved: their chat follows the name they show me now.
  bool _applyProfileName(Peer p) {
    final names = ContactBook.instance.names;
    if (p.profile.isEmpty || p.id == _uid || names.isEmpty || names.containsKey(p.phone) || p.name == p.profile) return false;
    p.name = p.profile;
    for (final c in _s.chats) {
      if (c.peerId == p.id) {
        c.name = p.name;
        c.initials = initialsOf(p.name);
      }
    }
    return true;
  }

  void _applyProfileNames() {
    var any = false;
    for (final p in _peers.values) {
      if (_applyProfileName(p)) any = true;
    }
    if (any) _s.changed();
  }

  Future<void> _covers = Future.value();

  Future<void> _syncCover(Peer peer, int ver) async {
    try {
      String? path;
      if (ver > 0) {
        final d = await Api.instance.request('GET', '/v1/users/${peer.id}/cover');
        path = await _savePhoto('${peer.id}_cover_$ver.jpg', d['photo'] as String);
      }
      final old = peer.cover;
      peer.coverVer = ver;
      peer.cover = path;
      _s.changed();
      if (old != null && old != path) await File(old).delete();
    } catch (_) {}
  }

  Future<String> _savePhoto(String name, String data) async {
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
    await dir.create(recursive: true);
    final f = File('${dir.path}/$name');
    await f.writeAsBytes(base64Decode(data), flush: true);
    return f.path;
  }

  /// Someone's cover, when I have one.
  String? coverOf(String id) {
    final c = _peers[id]?.cover;
    return c != null && File(c).existsSync() ? c : null;
  }

  /// A new photo came as a thumbnail, straight from their phone: show it now.
  /// The full one follows in a moment ('profile').
  Future<void> _onLivePhoto(String user, String mini) async {
    final p = _peers[user];
    if (p == null) return;
    try {
      final path = await _savePhoto('${user}_live_${DateTime.now().millisecondsSinceEpoch}.jpg', mini);
      final old = p.photo;
      p.photoVer = -1;
      p.photo = path;
      for (final c in _s.chats) {
        if (c.peerId == user) c.photo = path;
      }
      _s.changed();
      if (old != null) await File(old).delete();
    } catch (_) {}
  }

  Future<void> _syncPhoto(Peer peer, int ver) async {
    try {
      String? path;
      if (ver > 0) {
        final d = await Api.instance.request('GET', '/v1/users/${peer.id}/photo');
        final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
        await dir.create(recursive: true);
        final f = File('${dir.path}/${peer.id}_$ver.jpg');
        await f.writeAsBytes(base64Decode(d['photo'] as String), flush: true);
        path = f.path;
      }
      final old = peer.photo;
      peer.photoVer = ver;
      peer.photo = path;
      for (final c in _s.chats) {
        if (c.peerId == peer.id) c.photo = path;
      }
      _s.changed();
      if (old != null && old != path) {
        try {
          await File(old).delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Loads a user's profile (photo etc.) if we don't know them yet.
  Future<void> ensurePeer(String id) async {
    if (_peers.containsKey(id)) return;
    try {
      await _peer(id);
    } catch (_) {}
  }

  /// Chat with any BAATLY user by id (call links, shared contacts).
  Future<Chat?> chatForUser(String id) async {
    try {
      final p = await _peer(id);
      return chatWithUser(p.id, p.name, p.phone, p.key);
    } catch (_) {
      return null;
    }
  }

  /// Puts a call into the chat history ("Voice call · 4 min", "Missed video call").
  /// Same call id twice is ignored.
  Future<void> addCallRecord(String peerId, String callId,
      {required bool video, required bool outgoing, required bool missed, int seconds = 0, DateTime? at, bool countUnread = true, CallAbout? about}) async {
    final chat = await chatForUser(peerId);
    if (chat == null) return;
    final id = 'call-$callId';
    if (chat.messages.any((m) => m.id == id)) return;
    final when = at ?? DateTime.now();
    final m = Message(
      id: id,
      text: video ? 'Video call' : 'Voice call',
      fromMe: outgoing,
      time: when,
      kind: MsgKind.call,
      readSent: true,
      media: {'cid': callId, 'v': video, 'missed': missed, 'dur': seconds, if (about != null) 'ab': about.toJson()},
    );
    var i = chat.messages.length;
    while (i > 0 && chat.messages[i - 1].time.isAfter(when)) {
      i--;
    }
    chat.messages.insert(i, m);
    if (missed && !outgoing && countUnread && _s.activeChatId != chat.id) chat.unread++;
    _s.changed();
    await _saveNow();
  }

  /// Profile photo of a user, if we have it.
  String? photoOf(String id) => _peers[id]?.photo;

  static String initialsOf(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(w[0])).toList();
    if (words.isEmpty) return '#';
    return words.take(2).map((w) => w[0].toUpperCase()).join();
  }

  Chat _chatFor(Peer p) {
    for (final c in _s.chats) {
      if (c.peerId == p.id) return c;
    }
    final c = Chat(
      id: p.id,
      name: p.name,
      initials: initialsOf(p.name),
      colorIndex: p.id.codeUnits.fold<int>(0, (a, b) => a + b) % 7,
      about: p.about,
      peerId: p.id,
      phone: p.phone,
    );
    c.photo = p.photo;
    c.username = p.username;
    c.disappear = _s.defaultTimer;
    _s.chats.add(c);
    return c;
  }

  /// Best display name for a BAATLY user.
  String nameFor(String id, {String? phone, String? profileName}) {
    final ph = phone ?? _peers[id]?.phone;
    final book = ph == null ? null : ContactBook.instance.names[ph];
    if (book != null) return book;
    final p = _peers[id];
    if (p != null && p.name.isNotEmpty) return p.name;
    if ((profileName ?? '').isNotEmpty) return profileName!;
    return _noName(ph ?? '', p?.username ?? '');
  }

  /// In a group: the name they chose to show there, unless I saved them.
  String nameIn(Chat c, String id) {
    final shown = c.faces[id]?['n'] as String?;
    final ph = _peers[id]?.phone;
    if (shown == null || shown.isEmpty || (ph != null && ContactBook.instance.names.containsKey(ph))) return nameFor(id);
    return shown;
  }

  String? photoIn(Chat c, String id) {
    final f = c.faces[id];
    return f == null ? photoOf(id) : f['p'] as String?;
  }

  Future<void> _syncFaces(Chat chat) async {
    for (final e in chat.faces.entries.toList()) {
      final v = (e.value['v'] as num?)?.toInt() ?? 0;
      final have = e.value['p'] as String?;
      if (v == 0 || (have != null && File(have).existsSync())) continue;
      try {
        final d = await Api.instance.request('GET', '/v1/groups/${chat.groupId}/members/${e.key}/photo');
        final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
        await dir.create(recursive: true);
        final f = File('${dir.path}/gf_${chat.groupId}_${e.key}_$v.jpg');
        await f.writeAsBytes(base64Decode(d['photo'] as String), flush: true);
        e.value['p'] = f.path;
        _s.changed();
      } catch (_) {}
    }
  }

  /// Opens (or creates) the chat with any BAATLY user.
  Chat chatWithUser(String id, String name, String phone, String? key) =>
      chatWith(BaatlyContact(id, name, phone, _peers[id]?.about ?? '', key ?? _peers[id]?.key));

  /// Opens (or creates) the chat with a contact picked from the phone book.
  Chat chatWith(BaatlyContact c) {
    final p = _peers[c.userId] ?? Peer(c.userId, c.name, c.phone, c.about, c.key);
    p.name = c.name;
    if (c.key != null) p.key = c.key;
    _peers[c.userId] = p;
    final chat = _chatFor(p);
    chat.name = c.name;
    chat.initials = initialsOf(c.name);
    _s.changed();
    return chat;
  }

  // ------------------------------------------------------------------ incoming
  static const _undecrypted = "🔒 This message couldn't be decrypted. Ask them to send it again.";

  Future<bool> _onMessage(Map<String, dynamic> ev) async {
    final from = ev['from'] as String;
    final msgId = ev['msgId'] as String;
    if (!safeId(msgId)) return true;
    final body = ev['body'] as String;
    Peer peer;
    try {
      peer = await _peer(from);
    } catch (_) {
      return false; // offline: keep it on the server and try again later
    }
    String text;
    int ttl = 0;
    Map<String, dynamic>? md;
    Map<String, dynamic>? control;
    Object? tag;
    DateTime at = DateTime.fromMillisecondsSinceEpoch(ev['at'] as int? ?? DateTime.now().millisecondsSinceEpoch);
    var failed = false;
    var replaced = false;
    try {
      final plain = await _open(body, peer);
      text = plain['t'] as String? ?? '';
      final ts = plain['ts'];
      if (ts is int) at = DateTime.fromMillisecondsSinceEpoch(ts);
      ttl = (plain['ttl'] as int?) ?? 0;
      if (plain['ns'] is int && ev['group'] == null) {
        for (final c in _s.chats) {
          if (c.peerId == from) _noShareFrom(c, plain['ns'] == 1, ev['at'] as int?);
        }
      }
      md = (plain['md'] as Map?)?.cast<String, dynamic>();
      control = controlIn(plain);
      tag = plain['tp'];
    } catch (_) {
      failed = true;
      text = _undecrypted;
    }
    // A retry worked: drop the placeholder shown earlier.
    if (!failed) {
      for (final c in _s.chats) {
        c.messages.removeWhere((m) {
          final stale = m.id == msgId && !m.fromMe && m.text == _undecrypted;
          if (stale) replaced = true;
          return stale;
        });
      }
    }
    // Sent past "only admins can send" by claiming to be a control message.
    if (ev['ctl'] == true && control == null && !failed) return true;
    // Control messages (delete for everyone, view-once opened, poll votes).
    if (control != null) {
      if (control.containsKey('vz')) {
        if (ev['group'] == null) _applyVanish(_chatFor(peer), control['vz'] == true);
        return true;
      }
      if (control.containsKey('nsh')) {
        if (ev['group'] != null) return true;
        final c = _chatFor(peer);
        if (_noShareFrom(c, control['nsh'] == true, ev['at'] as int?)) {
          _s.changed(); // on screen first, then on disk
          await _saveNow();
        }
        return true;
      }
      if (control['tpc'] is Map) {
        final g = ev['group'] as String?;
        final c = g == null ? _chatFor(peer) : await _groupChat(g);
        if (c == null) return false;
        if (g != null && c.sendMessages == 'admins' && !c.admins.contains(from)) return true;
        c.applyTopic((control['tpc'] as Map).cast<String, dynamic>());
        _s.changed();
        await _saveNow();
        return true;
      }
      // When the server got it: a phone that was off still honours it later.
      _onControl(from, control, DateTime.fromMillisecondsSinceEpoch(ev['at'] as int? ?? DateTime.now().millisecondsSinceEpoch));
      return true;
    }
    if (!failed && text.trim().isEmpty && (md == null || md.isEmpty)) return true; // an instruction from a newer BAATLY
    final gid = ev['group'] as String?;
    final Chat chat;
    if (gid != null) {
      final g = await _groupChat(gid);
      if (g == null) return false;
      chat = g;
      chat.typingName = null;
    } else {
      if (!_s.chats.any((c) => c.peerId == from)) {
        // First message: did they find me by my username?
        try {
          final d = await Api.instance.request('GET', '/v1/users/$from');
          peer = await _takePeer(d['user'] as Map<String, dynamic>);
          chat = _chatFor(peer)..request = (d['user'] as Map)['request'] == true;
        } catch (_) {
          return false; // offline: try again later
        }
      } else {
        chat = _chatFor(peer);
      }
      if (md?['od'] != 1) chat.disappear = ttl; // follow the sender's disappearing-messages setting (not a single message's own)
    }
    chat.typing = false;
    if (!chat.messages.any((m) => m.id == msgId)) {
      final kind = kindOf(md?['type'] as String?);
      final m = Message(
        id: msgId,
        text: text,
        fromMe: false,
        time: at,
        kind: kind,
        voiceSeconds: (md?['dur'] as int?) ?? 0,
        media: md,
        expiresAt: ttl > 0 ? DateTime.now().add(Duration(seconds: ttl)) : null,
      )
        ..from = from
        ..topic = chat.takeTopic(tag);
      // Auto-download as set in Storage and data (stickers always: they're tiny).
      if (md != null && md['once'] != true && !chat.request) unawaited(_autoDownload(m));
      chat.messages.add(m);
      chat.messages.sort((a, b) => a.time.compareTo(b.time));
      if (kind == MsgKind.capsule) unawaited(Capsules.keep(chat, m));
      if (chat.archived && !_s.keepArchived) chat.archived = false;
      // Another topic of this chat is on screen: not seen yet.
      final open = _s.activeChatId == chat.id && (chat.openTopic == null ? !chat.inBranch(m) : chat.openTopic == m.topic);
      final before = _readOutside.remove(msgId);
      if (before) m.readSent = true;
      if (!open && !replaced && !before) {
        chat.unread++;
        chat.topicById(m.topic)?.unread++;
      }
      _s.changed();
      // The ticks first: saving takes a moment in a phone with many messages. The server keeps this one until it is saved.
      if (failed) {
        // No receipt: it hasn't been read.
      } else if (before) {
        // They know already.
      } else if (open && _s.readReceipts && !chat.request) {
        m.readSent = true;
        unawaited(_receipt(from, [msgId], 'read', group: gid));
      } else {
        unawaited(_receipt(from, [msgId], 'delivered', group: gid));
      }
      await _saveNow();
      if (!failed) _maybeAutoReply(chat, m, from);
    }
    // Unreadable: leave it on the server and retry on later syncs, for 3 days.
    return !failed || DateTime.now().millisecondsSinceEpoch - (ev['at'] as int? ?? 0) > const Duration(days: 3).inMilliseconds;
  }

  /// Busy mode: answer once per person every 3 hours (never to an auto-reply,
  /// never for old messages fetched after being offline).
  void _maybeAutoReply(Chat chat, Message m, String from) {
    if (!_s.busyNow || chat.request || chat.isNotes || chat.isBroadcast || chat.left) return;
    if (chat.isGroup && !_s.busyGroups) return;
    if (m.kind == MsgKind.system || m.kind == MsgKind.call || m.media?['auto'] == true) return;
    if (DateTime.now().difference(m.time).inMinutes > 15) return;
    final key = chat.isGroup ? chat.id : from;
    final last = _s.busySent[key] ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < 3 * 3600 * 1000) return;
    final text = _s.busyText.trim();
    if (text.isEmpty) return;
    _s.busySent[key] = DateTime.now().millisecondsSinceEpoch;
    _s.toggle(() {});
    send(chat, text, extra: {'auto': true}, topic: m.topic ?? '');
  }

  Future<Map<String, dynamic>> _open(String body, Peer peer) async {
    try {
      if (peer.key == null) throw StateError('no key');
      return await E2E.instance.open(body, peer.key!);
    } catch (_) {
      // Their key may have changed (new phone / reinstall): fetch and retry once.
      final fresh = await _peer(peer.id, refresh: true);
      return E2E.instance.open(body, fresh.key!);
    }
  }

  /// One to one: who saw a message has seen the ones above it in that topic. Mends ticks whose receipt got lost.
  static void sawEarlier(List<Message> all, Set<String> seen) {
    final topics = <String?>{};
    for (final m in all.reversed) {
      if (!m.fromMe || m.kind == MsgKind.system || m.media?['sched'] != null) continue;
      if (seen.contains(m.id)) {
        topics.add(m.topic);
      } else if (topics.contains(m.topic) && (m.status == MsgStatus.sent || m.status == MsgStatus.delivered)) {
        m.status = MsgStatus.read;
      }
    }
  }

  final _early = <String, DateTime>{};
  Timer? _earlyTimer;

  /// A receipt can be faster than the message itself: one written in a notification or a chat bubble
  /// joins the chat only afterwards. Until then the receipt stays on the server, and is asked for again.
  Future<bool> _takeReceipt(Map<String, dynamic> ev) async {
    bool missing() => [for (final x in (ev['msgIds'] as List? ?? [])) x].any((x) => _find('$x') == null);
    if (missing()) await _mergeNotificationReplies();
    _onReceipt(ev);
    if (!missing()) return true;
    final first = _early.putIfAbsent('${ev['id']}', DateTime.now);
    if (DateTime.now().difference(first).inSeconds > 30) return true; // that message was deleted
    if (_earlyTimer?.isActive != true) _earlyTimer = Timer(const Duration(seconds: 4), () => unawaited(sync()));
    return false;
  }

  void _onReceipt(Map<String, dynamic> ev) {
    final from = ev['from'] as String;
    final gid = ev['group'] as String?;
    if (gid != null) {
      final read = ev['status'] == 'read';
      final ids = (ev['msgIds'] as List? ?? []).cast<String>().toSet();
      for (final c in _s.chats) {
        if (c.groupId != gid) continue;
        final others = c.members.where((u) => u != _uid).toSet();
        for (final m in c.messages) {
          if (!m.fromMe || !ids.contains(m.id)) continue;
          final at = (ev['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
          m.deliveredBy.add(from);
          m.receiptAt.putIfAbsent('d:$from', () => at);
          if (read) {
            m.readBy.add(from);
            m.receiptAt.putIfAbsent('r:$from', () => at);
          }
          if (others.isNotEmpty && others.every(m.readBy.contains) && _s.readReceipts) {
            m.status = MsgStatus.read;
          } else if (others.isNotEmpty && others.every(m.deliveredBy.contains) && m.status.index < MsgStatus.delivered.index) {
            m.status = MsgStatus.delivered;
          }
        }
      }
      _s.changed();
      return;
    }
    // With read receipts off you don't see others' blue ticks either.
    final status = ev['status'] == 'read' && _s.readReceipts ? MsgStatus.read : MsgStatus.delivered;
    final ids = (ev['msgIds'] as List? ?? []).cast<String>().toSet();
    for (final c in _s.chats) {
      if (c.peerId != from) continue;
      for (final m in c.messages) {
        if (!m.fromMe || !ids.contains(m.id)) continue;
        final at = (ev['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
        m.receiptAt.putIfAbsent('d', () => at);
        if (status == MsgStatus.read) m.receiptAt.putIfAbsent('r', () => at);
        if (m.status.index < status.index) m.status = status;
      }
      if (status == MsgStatus.read) sawEarlier(c.messages, ids);
    }
    _s.changed();
  }

  /// A contact changed photo/name/about: fetch it now so it shows instantly.
  Future<void> _onProfile(String user) async {
    if (!_peers.containsKey(user) && !_s.chats.any((c) => c.peerId == user)) {
      StatusService.instance.refreshSoon();
      return;
    }
    try {
      final p = await _peer(user, refresh: true);
      for (final c in _s.chats) {
        if (c.peerId == user) c.about = p.about;
      }
      _s.changed();
    } catch (_) {}
  }

  /// Muted chats: the server must know, so it doesn't send notifications.
  void syncMute(Chat c) {
    final until = c.mutedUntil;
    unawaited(Api.instance
        .request('PUT', '/v1/mutes', {'peer': c.peerId ?? c.groupId, 'until': until == null ? null : (until.year >= 9999 ? DateTime(9999).millisecondsSinceEpoch : until.millisecondsSinceEpoch)})
        .then((_) {}, onError: (_) {}));
  }

  void _onPresence(Map<String, dynamic> ev) {
    final user = ev['user'] as String?;
    for (final c in _s.chats) {
      if (c.peerId != user) continue;
      c.presence = _presenceText(ev);
      c.hidesOnline = ev['hidden'] == true;
    }
    _s.changed();
  }

  static String _presenceText(Map<String, dynamic> d) {
    if (d['online'] == true) return 'online';
    if (d['lastSeen'] is int) return 'last seen ${_ago(DateTime.fromMillisecondsSinceEpoch(d['lastSeen'] as int))}';
    return '';
  }

  void _onTyping(Map<String, dynamic> ev) {
    final from = ev['from'] as String;
    final gid = ev['group'] as String?;
    if (gid != null) {
      for (final c in _s.chats) {
        if (c.groupId != gid) continue;
        final name = nameIn(c, from);
        if (ev['typing'] == false) {
          if (c.typingName != name) continue; // someone else is still at it
          c.typing = false;
          c.typingName = null;
          _typingTimers['g:$gid']?.cancel();
          continue;
        }
        c.typing = true;
        c.typingName = name;
        _typingTimers['g:$gid']?.cancel();
        _typingTimers['g:$gid'] = Timer(const Duration(seconds: 6), () {
          c.typing = false;
          c.typingName = null;
          _s.changed();
        });
      }
      _s.changed();
      return;
    }
    for (final c in _s.chats) {
      if (c.peerId != from) continue;
      c.typing = ev['typing'] == true;
      _typingTimers[from]?.cancel();
      if (c.typing) {
        _typingTimers[from] = Timer(const Duration(seconds: 6), () {
          c.typing = false;
          _s.changed();
        });
      }
      _s.changed();
    }
  }

  Future<void> _receipt(String to, List<String> ids, String status, {String? group}) async {
    try {
      // Over the open connection, like a message: a request of its own takes most of a second.
      await _post('/v1/receipts', {'to': to, 'msgIds': ids, 'status': status, if (group != null) 'group': group});
    } catch (e) {
      if (!_forGood(e)) _keepReceipt(to, ids, status, group);
    }
  }

  // ------------------------------------------------------------------ waiting for a connection
  /// The server said no, and will say so again: not worth repeating.
  static bool _forGood(Object e) => e is ApiException && e.status >= 400 && e.status < 500 && !const {401, 408, 425, 429}.contains(e.status);

  /// Ticks to give when we are online again, and changes made meanwhile (edits, votes,
  /// checklists, hisaab...). Both are kept on this phone, so closing BAATLY loses nothing.
  final _receipts = <Map<String, dynamic>>[], _controls = <Map<String, dynamic>>[];

  Future<void> _loadWaiting() async {
    final uid = _uid;
    try {
      final p = await SharedPreferences.getInstance();
      if (_uid != uid) return;
      List<Map<String, dynamic>> saved(String k) => [for (final x in p.getStringList('${k}_$uid') ?? const <String>[]) jsonDecode(x) as Map<String, dynamic>];
      _receipts.insertAll(0, saved('receipts'));
      _controls.insertAll(0, saved('controls'));
    } catch (_) {}
  }

  Future<void> _saveWaiting(String k, List<Map<String, dynamic>> list) async {
    final uid = _uid;
    final out = [for (final x in list) jsonEncode(x)];
    try {
      final p = await SharedPreferences.getInstance();
      await (out.isEmpty ? p.remove('${k}_$uid') : p.setStringList('${k}_$uid', out));
    } catch (_) {}
  }

  void _keepReceipt(String to, List<String> ids, String status, String? group) {
    final same = _receipts.where((x) => x['to'] == to && x['st'] == status && x['g'] == group).firstOrNull;
    if (same != null) {
      same['ids'] = <String>{...(same['ids'] as List).cast<String>(), ...ids}.toList();
    } else {
      _receipts.add({'to': to, 'ids': ids, 'st': status, if (group != null) 'g': group});
    }
    unawaited(_saveWaiting('receipts', _receipts));
  }

  Future<void> _flushReceipts() async {
    if (_receipts.isEmpty) return;
    final list = _receipts.toList();
    _receipts.clear();
    for (final x in list) {
      final ids = (x['ids'] as List).cast<String>();
      // The server takes a limited number at once.
      for (var i = 0; i < ids.length; i += 100) {
        await _receipt(x['to'] as String, ids.sublist(i, min(i + 100, ids.length)), x['st'] as String, group: x['g'] as String?);
      }
    }
    await _saveWaiting('receipts', _receipts);
  }

  /// A change to something already in the chat. In order, and again later if there is no connection.
  Future<void> _tell(Chat chat, Map<String, dynamic> payload, {String? onlyTo}) async {
    if (chat.isNotes) return WebLink.instance.sent(chat, _newId(), payload, silent: true);
    if (!chat.isReal || chat.isBroadcast) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _controls.add({'chat': chat.id, 'id': _newId(), 'at': now, 'p': {...payload, 'ts': now}, if (onlyTo != null) 'to': onlyTo});
    if (_controls.length > 300) _controls.removeAt(0);
    await _saveWaiting('controls', _controls);
    await _flushControls();
  }

  bool _telling = false;
  Future<void> _flushControls() async {
    if (_telling) return;
    _telling = true;
    final uid = _uid;
    try {
      var i = 0;
      while (_uid == uid && i < _controls.length) {
        final x = _controls[i];
        final chat = _s.chats.where((c) => c.id == x['chat']).firstOrNull;
        final old = DateTime.now().millisecondsSinceEpoch - (x['at'] as int) > const Duration(days: 3).inMilliseconds;
        var done = chat == null || chat.left || old;
        if (!done) {
          try {
            done = await _sendPayload(chat, x['id'] as String, (x['p'] as Map).cast<String, dynamic>(), silent: true, onlyTo: x['to'] as String?);
          } catch (e) {
            if (!_forGood(e)) break;
            done = true;
          }
        }
        if (_uid != uid) break;
        done ? _controls.remove(x) : i++; // no key of theirs yet: the others needn't wait for that
      }
    } finally {
      _telling = false;
    }
    if (_uid == uid) await _saveWaiting('controls', _controls);
  }

  // ------------------------------------------------------------------ outgoing
  String _newId() => base64Url.encode(List<int>.generate(12, (_) => _rnd.nextInt(256))).replaceAll('=', '');

  // ------------------------------------------------------------------ topics
  /// Topics can be used here: a real chat I can write in.
  bool canUseTopics(Chat chat) => chat.isReal && !chat.isBroadcast && !chat.request && !chat.left && !isBlocked(chat.peerId) && (!chat.isRealGroup || canSendInGroup(chat));

  /// 'pin' of nothing: phones with an older BAATLY then skip this instead of showing an empty message.
  Future<bool> _tellTopic(Chat chat, Map<String, dynamic> c) => _sendPayload(chat, _newId(), {'pin': '', 'tpc': c}, silent: true);

  void _afterTopic() {
    _s.changed();
    unawaited(_saveNow());
  }

  /// [from]: a branch that grows from that message.
  Topic createTopic(Chat chat, String name, {Message? from, String words = ''}) {
    final used = {for (final t in chat.liveTopics) t.color};
    final color = List.generate(topicColors.length, (i) => i).firstWhere((i) => !used.contains(i), orElse: () => chat.topics.length % topicColors.length);
    // What disappears doesn't stay behind on the branch.
    if (from?.expiresAt != null || chat.vanishKeep != null) words = '';
    final t = Topic(_newId(), name, color,
        at: DateTime.now().millisecondsSinceEpoch,
        from: from == null
            ? null
            : {'m': from.id, 'u': from.fromMe ? _uid ?? '' : from.from ?? chat.peerId ?? '', 't': words.length > Topic.maxWords ? words.substring(0, Topic.maxWords) : words, 'a': from.time.millisecondsSinceEpoch});
    chat.topics.add(t);
    _afterTopic();
    // If this doesn't get through, the first message in it brings it along.
    unawaited(_tellTopic(chat, {'op': 'set', ...t.toJson()}).then((_) {}, onError: (_) {}));
    return t;
  }

  /// False: couldn't tell the other phone, nothing changed.
  Future<bool> _changeTopic(Chat chat, Map<String, dynamic> c) async {
    try {
      if (!await _tellTopic(chat, c)) return false;
    } catch (_) {
      return false;
    }
    chat.applyTopic(c);
    _afterTopic();
    return true;
  }

  Future<bool> renameTopic(Chat chat, Topic t, String name) => _changeTopic(chat, {'op': 'set', ...t.tag, 'n': name, 'a': DateTime.now().millisecondsSinceEpoch});

  Future<bool> deleteTopic(Chat chat, Topic t) => _changeTopic(chat, {'op': 'del', 'i': t.id});

  /// Null: out of any topic.
  Future<bool> moveToTopic(Chat chat, List<Message> messages, Topic? t) => _changeTopic(chat, {'op': 'mv', ...?t?.tag, 'm': [for (final m in messages) m.id]});

  /// Shows one topic of the open chat, or all of it.
  void showTopic(Chat chat, String? id) {
    chat.openTopic = id;
    final t = chat.topicById(id);
    if (t == null) {
      chat.openTopic = null;
      chat.unread = chat.branchUnread;
      for (final x in chat.topics) {
        if (x.from == null) x.unread = 0;
      }
    } else {
      chat.unread = max(0, chat.unread - t.unread);
      t.unread = 0;
    }
    _s.changed();
    markRead(chat);
  }

  /// Which topic a new message goes to: '' = none, null = the one on screen.
  static String? _topicFor(Chat chat, String? topic) => chat.topicById(topic ?? chat.openTopic)?.id;

  /// [vanishIn]: this one message disappears after so many seconds.
  /// Something only this person's phone can read, to go along with a call.
  Future<String?> sealFor(String user, Map<String, dynamic> what) async {
    try {
      final key = ((await _freshKey(user)) ?? await _peer(user)).key;
      return key == null ? null : await E2E.instance.seal(what, key);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> openFrom(String user, String sealed) async {
    try {
      final key = (await _peer(user)).key;
      return key == null ? null : await E2E.instance.open(sealed, key);
    } catch (_) {
      return null;
    }
  }

  /// "I'll call you back today at 8:00 PM": a card in the chat for both, and this phone reminds me.
  Future<void> promiseCall(Chat chat, DateTime at, {required bool video, CallAbout? about, required String said}) async {
    final m = send(chat, said, extra: {'cb': {'at': at.millisecondsSinceEpoch, 'v': video, ...?about?.toJson()}});
    try {
      await setReminder(chat, m, at);
    } catch (_) {
      // No network for a moment: once more, a little later.
      await Future<void>.delayed(const Duration(seconds: 8));
      await setReminder(chat, m, at);
    }
  }

  Message send(Chat chat, String text, {Map<String, dynamic>? lp, Map<String, dynamic>? extra, String? topic, int? vanishIn}) {
    final md = <String, dynamic>{if (lp != null) 'lp': lp, ...?extra, if (vanishIn != null) 'od': 1};
    final ttl = vanishIn ?? chat.disappear;
    final m = Message(
      id: _newId(),
      media: md.isEmpty ? null : md,
      text: text,
      fromMe: true,
      time: DateTime.now(),
      status: MsgStatus.sending,
      expiresAt: ttl > 0 ? DateTime.now().add(Duration(seconds: ttl)) : null,
    )..topic = _topicFor(chat, topic);
    chat.messages.add(m);
    if (chat.archived) chat.archived = false;
    _s.changed();
    unawaited(_deliver(chat, m));
    return m;
  }

  static const _fileKinds = {MsgKind.image, MsgKind.voice, MsgKind.doc, MsgKind.video, MsgKind.capsule};

  /// Locks and uploads a capsule while its card already sits in the chat.
  Future<void> _sealCapsule(Chat chat, Message m) async {
    if (!Capsules.needsSealing(m)) return;
    if (m.busy) throw StateError('already sealing');
    m.busy = true;
    _s.changed();
    try {
      await Capsules.seal(m, onProgress: (p) => m.progress = p);
      unawaited(Capsules.keep(chat, m));
    } finally {
      m.busy = false;
      m.progress = null;
      _s.changed();
      await _saveNow();
    }
  }

  static String _whyNot(String code) => switch (code) {
        'ADMINS_ONLY_MESSAGES' => 'Only admins can send messages to this group.',
        'NOT_IN_GROUP' => "You're no longer in this group.",
        'SLOW_MODE' => 'Slow mode is on in this group. Try again in a little while.',
        'USER_NOT_FOUND' => 'This person is no longer on BAATLY.',
        'MESSAGE_TOO_LARGE' => 'This message is too long to send.',
        _ => "This message couldn't be sent.",
      };

  /// "Not sent. Tap to try again."
  Future<void> retry(Chat chat, Message m) async {
    if (m.error == null || m.busy) return;
    m.error = null;
    _s.changed();
    await _deliver(chat, m);
  }

  void _failed(Message m, String why) {
    if (m.status != MsgStatus.sending) return;
    m.error = why;
    _s.changed();
    unawaited(_saveNow());
  }

  Future<void> _deliver(Chat chat, Message m) async {
    if (chat.request) unawaited(acceptRequest(chat).then((_) {}, onError: (_) {})); // writing back is accepting
    if (chat.isBroadcast) {
      await _deliverBroadcast(chat, m);
      return;
    }
    if (chat.isNotes) {
      m.status = MsgStatus.read;
      Assistant.onNote(chat, m);
      _s.changed();
      if (WebLink.instance.linked && m.kind != MsgKind.capsule) unawaited(_noteToComputer(chat, m));
      if (m.kind == MsgKind.capsule) unawaited(_sealCapsule(chat, m).then((_) {}, onError: (_) {}));
      return;
    }
    m.late = false;
    final wait = Timer(const Duration(seconds: 6), () {
      if (m.status != MsgStatus.sending) return;
      m.late = true;
      _s.changed();
    });
    if (_canHold(m)) {
      (m.media ??= {})['un'] = DateTime.now().millisecondsSinceEpoch + _s.undoSeconds * 1000;
      _s.changed();
    }
    try {
      if (m.kind == MsgKind.capsule) await _sealCapsule(chat, m);
      // One of BAATLY's own stickers is on every phone already: only its name goes, like a text.
      if (m.kind != MsgKind.capsule && _fileKinds.contains(m.kind) && m.media?['id'] == null && StickerPacks.known(m.media?['bs']) == null) {
        await _uploadMedia(m);
      }
      final ttl = m.expiresAt == null ? 0 : m.expiresAt!.difference(m.time).inSeconds;
      final md = {...?m.media}..removeWhere((k, _) => localKeys.contains(k) || Capsules.localKeys.contains(k));
      final payload = {
        't': m.text,
        'ts': m.time.millisecondsSinceEpoch,
        if (ttl > 0) 'ttl': ttl,
        if (chat.topicById(m.topic) != null) 'tp': chat.topicById(m.topic)!.tag,
        if (md.isNotEmpty) 'md': md,
      };
      if (await _hold(chat, m, payload)) return;
      final ok = await _sendPayload(chat, m.id, payload);
      if (!ok) {
        // They have no key yet: their phone may still be setting BAATLY up. Not for ever, though.
        m.late = true;
        _s.changed();
        if (chat.left) {
          _failed(m, _whyNot('NOT_IN_GROUP'));
        } else if (DateTime.now().difference(m.time) > const Duration(days: 1)) {
          _failed(m, "Their phone can't receive messages yet.");
        }
        return;
      }
      if (m.status == MsgStatus.sending) m.status = MsgStatus.sent;
      _s.changed();
    } on FileSystemException {
      _failed(m, 'The file is no longer on this phone.');
    } catch (e) {
      // No connection: stays "sending" (clock icon) and goes out when it's back.
      m.late = true;
      _s.changed();
      if (_forGood(e)) _failed(m, (e as ApiException).message);
    } finally {
      wait.cancel();
    }
  }

  /// Notes about a message for this phone only: they never travel.
  static const localKeys = {'as', 'tk', 'tt', 'dn', 'fd', 'orig', 'tr', 'tx', 'sched', 'paused', 'shown', 'started', 'un', 'uq', 'lv'};

  // ------------------------------------------------------------------ undo time
  /// 'un' in a message: it goes out then, and can be taken back until then. 'uq': the server has it and sends it, even with BAATLY closed.
  static const _holdable = {MsgKind.text, MsgKind.image, MsgKind.voice, MsgKind.video, MsgKind.doc, MsgKind.contact, MsgKind.location, MsgKind.poll, MsgKind.event};
  final Set<String> _held = {}, _undone = {};
  final _posting = <String, Future<void>>{};
  /// In case somebody's key turns out to have changed.
  final _heldSent = <String, (Map<String, dynamic>, Map<String, String?>)>{};

  bool _canHold(Message m) =>
      _s.undoSeconds > 0 &&
      m.media?['un'] == null &&
      !_held.contains(m.id) &&
      m.status == MsgStatus.sending &&
      _holdable.contains(m.kind) &&
      m.media?['stk'] != true &&
      m.media?['auto'] != true &&
      m.media?['live'] != true &&
      DateTime.now().difference(m.time).inSeconds.abs() < 3;

  static int _until(Message m) => (m.media?['un'] as num?)?.toInt() ?? 0;

  /// How long [m] can still be taken back. The last moment is too close to call.
  static Duration undoLeft(Message m) {
    final left = _until(m) - 400 - DateTime.now().millisecondsSinceEpoch;
    return Duration(milliseconds: left.clamp(0, 60000));
  }

  /// Keeps [m] until its undo time is over. True: nothing left to do. False: send it now.
  Future<bool> _hold(Chat chat, Message m, Map<String, dynamic> payload) async {
    if (m.media?['un'] == null) return _undone.contains(m.id);
    if (!_held.add(m.id)) return true;
    int left() => _until(m) - DateTime.now().millisecondsSinceEpoch;
    try {
      if (left() > 900) {
        try {
          if (chat.peerId != null) await _freshKey(chat.peerId!);
          final p = {...payload, 'ts': _until(m)};
          final used = {for (final u in chat.groupId != null ? chat.members.where((u) => u != _uid) : [chat.peerId!]) u: _peers[u]?.key};
          final r = await _seal(chat, m.id, p);
          if (_undone.contains(m.id)) return true;
          if (r != null && left() > 500) {
            final post = Api.instance.request('POST', '/v1/scheduled', {'id': m.id, 'after': left(), 'path': r.$1, 'body': r.$2, 'chat': chat.id});
            _posting[m.id] = post.then((_) {}, onError: (_) {});
            await post;
            if (_undone.contains(m.id)) return true;
            m.media?['uq'] = 1;
            _heldSent[m.id] = (p, used..removeWhere((_, k) => k == null));
            unawaited(_saveNow());
            // It says so when it has gone out; ask if that got lost.
            Timer(Duration(milliseconds: max(0, left()) + 4000), () => unawaited(_syncScheduled()));
            return true;
          }
        } catch (_) {
          // No connection: it waits here instead.
        } finally {
          _posting.remove(m.id);
        }
      }
      if (_undone.contains(m.id)) return true;
      if (left() > 0) await Future<void>.delayed(Duration(milliseconds: left()));
      if (_undone.contains(m.id)) return true;
      m.media?.remove('un');
      if (m.media?.isEmpty == true) m.media = null;
      _s.changed();
      return false;
    } finally {
      _held.remove(m.id);
    }
  }

  /// Takes [m] back before it goes out. False: too late. Throws without a connection.
  Future<bool> undoSend(Chat chat, Message m) async {
    if (m.media?['un'] == null) return false;
    _undone.add(m.id);
    final asked = _posting.containsKey(m.id) || m.media?['uq'] == 1;
    if (m.busy) _cancel.add(m.id);
    try {
      await _posting[m.id];
      final r = await Api.instance.request('DELETE', '/v1/scheduled/${m.id}');
      if (asked && r['existed'] != true) {
        // Either it went out this moment, or the server never got it.
        if (m.media?['uq'] == 1) {
          _undone.remove(m.id);
          unawaited(_syncScheduled());
          return false;
        }
      }
    } catch (_) {
      // Never left this phone: gone is gone. Otherwise nobody knows, so it stays.
      if (asked) {
        _undone.remove(m.id);
        rethrow;
      }
    }
    chat.messages.removeWhere((x) => x.id == m.id);
    _heldSent.remove(m.id);
    _s.changed();
    await _saveNow();
    return true;
  }

  /// Encrypts [payload] for the chat (each group member separately) and sends it.
  Future<bool> _sendPayload(Chat chat, String msgId, Map<String, dynamic> payload, {bool silent = false, String? onlyTo}) async {
    if (chat.isNotes || chat.isBroadcast) return true;
    final to = chat.groupId != null && onlyTo == null ? chat.members.where((u) => u != _uid) : [onlyTo ?? chat.peerId!];
    final used = {for (final u in to) u: _peers[u]?.key};
    final r = await _seal(chat, msgId, payload, silent: silent, onlyTo: onlyTo);
    if (r == null) return false;
    await _post(r.$1, r.$2);
    if (onlyTo == null) WebLink.instance.sent(chat, msgId, payload, silent: silent);
    // No key saved = it was just fetched, nothing to check.
    used.removeWhere((_, k) => k == null);
    unawaited(_fixKey(chat, msgId, payload, used, silent: silent, onlyTo: onlyTo));
    return true;
  }

  /// Builds the encrypted request (path + body) for a payload, without sending it.
  Future<(String, Map<String, dynamic>)?> _seal(Chat chat, String msgId, Map<String, dynamic> payload, {bool silent = false, String? onlyTo}) async {
    // Tells the other phone to keep the text out of its notification.
    if (!silent && chat.vanishKeep != null) payload = {...payload, 'vm': 1};
    // Said again with every message: their phone may be a new one that never heard it.
    if (!silent && chat.groupId == null) payload = {...payload, 'ns': chat.noShareMine ? 1 : 0};
    if (chat.groupId != null && onlyTo == null) {
      if (chat.left) return null;
      final bodies = <String, String>{};
      // All members at once, so a big group doesn't send slowly.
      await Future.wait(chat.members.where((u) => u != _uid).map((u) async {
        try {
          final p = await _peerToSeal(u);
          if (p.key != null) bodies[u] = await E2E.instance.seal(payload, p.key!);
        } catch (_) {}
      }));
      return ('/v1/groups/${chat.groupId}/messages', {'msgId': msgId, 'bodies': bodies, if (silent) 'silent': true, if (silent) 'control': true});
    }
    final to = onlyTo ?? chat.peerId!;
    final peer = await _peerToSeal(to);
    if (peer.key == null) return null; // they haven't opened the new app yet; retried on next sync
    final body = await E2E.instance.seal(payload, peer.key!);
    return ('/v1/messages', {'to': to, 'msgId': msgId, 'body': body, if (silent) 'silent': true});
  }

  // ------------------------------------------------------------------ vanish mode
  /// Turns it on or off for both sides. False: couldn't tell the other phone.
  Future<bool> setVanish(Chat chat, bool on) async {
    if (!await _sendPayload(chat, _newId(), {'vz': on}, silent: true)) return false;
    _applyVanish(chat, on);
    return true;
  }

  /// "Stop sharing" for both sides. Only who turned it on can turn it off. False: couldn't tell the other phone.
  Future<bool> setNoShare(Chat chat, bool on) async {
    // Here at once; back if it can't be sent.
    chat.noShareMine = on;
    _noShareLine(chat, 'You', on, DateTime.now());
    final line = chat.messages.last;
    _s.changed();
    var ok = false;
    try {
      ok = await _sendPayload(chat, _newId(), {'nsh': on}, silent: true);
    } catch (_) {}
    if (!ok) {
      chat.noShareMine = !on;
      chat.messages.remove(line);
      _s.changed();
    }
    await _saveNow();
    return ok;
  }

  /// They turned it on or off. An older word than the last one doesn't count. True: it changed.
  bool _noShareFrom(Chat c, bool on, int? at) {
    final t = at ?? DateTime.now().millisecondsSinceEpoch;
    if (!c.heardNoShare(on, t)) return false;
    _noShareLine(c, c.name, on, DateTime.fromMillisecondsSinceEpoch(t));
    return true;
  }

  /// An instruction between the phones ("delete this", "stop sharing"), not something to read. Null: a message.
  @visibleForTesting
  static Map<String, dynamic>? controlIn(Map<String, dynamic> plain) {
    if (plain['tpc'] is Map) return {'tpc': plain['tpc']};
    Map<String, dynamic>? c;
    for (final k in controlKeys) {
      if (plain.containsKey(k)) c = {k: plain[k], if (plain['ts'] is int) 'ts': plain['ts']}; // done then, maybe sent later
    }
    return c;
  }

  void _noShareLine(Chat chat, String who, bool on, DateTime at) =>
      chat.messages.add(Message(id: 'sys_${_newId()}', text: '$who turned ${on ? 'off' : 'on'} sharing in this chat', fromMe: false, time: at, kind: MsgKind.system));

  void _applyVanish(Chat chat, bool on) {
    if (on) {
      chat.vanishKeep ??= [for (final m in chat.messages) m.id];
    } else {
      final keep = chat.vanishKeep?.toSet();
      if (keep == null) return;
      _s.dissolve(chat, [for (final m in chat.messages) if (!keep.contains(m.id) && m.media?['sched'] == null) m]);
      chat.vanishKeep = null;
    }
    _s.changed();
    unawaited(_saveNow());
  }

  // ------------------------------------------------------------------ scheduled messages
  /// "Send at": encrypted now, kept by the server and sent at [at] (even if this phone is off).
  Future<void> scheduleText(Chat chat, String text, DateTime at, {String? topic}) async {
    final m = Message(id: _newId(), text: text, fromMe: true, time: at, status: MsgStatus.sent, media: {'sched': at.millisecondsSinceEpoch})..topic = _topicFor(chat, topic);
    final ttl = chat.disappear;
    if (chat.peerId != null) await _freshKey(chat.peerId!); // sent later, so it can't be fixed afterwards
    final r = await _seal(chat, m.id, {'t': text, 'ts': at.millisecondsSinceEpoch, if (ttl > 0) 'ttl': ttl, if (m.topic != null) 'tp': chat.topicById(m.topic)!.tag});
    if (r == null) throw ApiException(0, 'NO_KEY', "Couldn't schedule this message");
    await Api.instance.request('POST', '/v1/scheduled', {'id': m.id, 'at': at.millisecondsSinceEpoch, 'path': r.$1, 'body': r.$2, 'chat': chat.id});
    chat.messages.add(m);
    _s.changed();
    await _saveNow();
  }

  /// "Send when online": encrypted now, kept by the server until they open BAATLY.
  Future<void> sendWhenOnline(Chat chat, String text, {Map<String, dynamic>? lp, Map<String, dynamic>? extra, String? topic}) async {
    final md = <String, dynamic>{if (lp != null) 'lp': lp, ...?extra};
    final now = DateTime.now();
    final m = Message(id: _newId(), text: text, fromMe: true, time: now, status: MsgStatus.sent, media: {...md, 'sched': now.millisecondsSinceEpoch, 'wo': true})..topic = _topicFor(chat, topic);
    final ttl = chat.disappear;
    await _freshKey(chat.peerId!); // sent later, so it can't be fixed afterwards
    // No time in it: for them it is from the moment it arrives.
    final r = await _seal(chat, m.id, {'t': text, if (ttl > 0) 'ttl': ttl, if (md.isNotEmpty) 'md': md, if (m.topic != null) 'tp': chat.topicById(m.topic)!.tag});
    if (r == null) throw ApiException(0, 'NO_KEY', "Couldn't send this message");
    chat.messages.add(m);
    _s.changed();
    try {
      await Api.instance.request('POST', '/v1/scheduled', {'id': m.id, 'when': 'online', 'to': chat.peerId, 'path': r.$1, 'body': r.$2, 'chat': chat.id});
    } catch (_) {
      chat.messages.remove(m);
      _s.changed();
      rethrow;
    }
    await _saveNow();
  }

  List<Message> scheduledIn(Chat chat) => [for (final m in chat.messages) if (m.fromMe && m.media?['sched'] != null) m]
    ..sort((a, b) => a.time.compareTo(b.time));

  Future<void> cancelScheduled(Chat chat, Message m) async {
    await Api.instance.request('DELETE', '/v1/scheduled/${m.id}');
    chat.messages.remove(m);
    _s.changed();
    await _saveNow();
  }

  Future<void> sendScheduledNow(Chat chat, Message m) async {
    await Api.instance.request('DELETE', '/v1/scheduled/${m.id}');
    chat.messages.remove(m);
    _s.changed();
    send(chat, m.text, topic: m.topic ?? '', extra: {...?m.media}..removeWhere((k, _) => k == 'sched' || k == 'wo'));
  }

  Future<void> reschedule(Chat chat, Message m, DateTime at) async {
    await Api.instance.request('DELETE', '/v1/scheduled/${m.id}');
    chat.messages.remove(m);
    await scheduleText(chat, m.text, at, topic: m.topic ?? '');
  }

  void _schedSent(String msgId) {
    for (final c in _s.chats) {
      final i = c.messages.indexWhere((m) => m.id == msgId);
      if (i < 0) continue;
      var m = c.messages.removeAt(i);
      final was = m.status;
      if (m.media?['uq'] == 1) {
        final un = _until(m);
        m = Message.fromJson({...m.toJson(), 'at': un, if (m.expiresAt != null) 'x': un + m.expiresAt!.difference(m.time).inMilliseconds});
        final sent = _heldSent.remove(msgId);
        if (sent != null) unawaited(_fixKey(c, msgId, sent.$1, sent.$2));
        if (sent != null) WebLink.instance.sent(c, msgId, sent.$1);
      }
      if (m.media?['wo'] == true) {
        // It is from the moment it went out, for both of us.
        final now = DateTime.now();
        m = Message(id: m.id, text: m.text, fromMe: true, time: now, media: m.media, expiresAt: c.disappear > 0 ? now.add(Duration(seconds: c.disappear)) : null)..topic = m.topic;
      }
      for (final k in const ['sched', 'wo', 'un', 'uq']) {
        m.media?.remove(k);
      }
      if (m.media?.isEmpty == true) m.media = null;
      m.status = was.index > MsgStatus.sent.index ? was : MsgStatus.sent;
      c.messages.add(m);
      c.messages.sort((a, b) => a.time.compareTo(b.time));
      _s.changed();
      unawaited(_saveNow());
    }
  }

  /// After being offline: anything the server no longer holds was sent.
  Future<void> _syncScheduled() async {
    final mine = [for (final c in _s.chats) for (final m in c.messages) if (m.fromMe && (m.media?['sched'] != null || (m.media?['uq'] == 1 && undoLeft(m) == Duration.zero))) m];
    if (mine.isEmpty) return;
    try {
      final d = await Api.instance.request('GET', '/v1/scheduled');
      final pending = {for (final x in (d['items'] as List? ?? [])) (x as Map)['id'] as String};
      for (final m in mine) {
        if (!pending.contains(m.id)) _schedSent(m.id);
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------ broadcast lists
  Chat createBroadcast(String name, List<String> members) {
    final c = Chat(id: 'bc_${_newId()}', name: name, initials: '📢', colorIndex: 0, about: '${members.length} recipients');
    c.members = [...members];
    _s.chats.add(c);
    c.messages.add(Message(
      id: 'sys_bc_${DateTime.now().millisecondsSinceEpoch}',
      text: 'You created a broadcast list with ${members.length} recipients. Messages go to each of them in their own chat.',
      fromMe: false,
      time: DateTime.now(),
      kind: MsgKind.system,
    ));
    _s.changed();
    unawaited(_saveNow());
    return c;
  }

  void setBroadcastMembers(Chat c, List<String> members) {
    c.members = [...members];
    c.about = '${members.length} recipients';
    _s.changed();
    unawaited(_saveNow());
  }

  /// Sends a copy of [m] to every member, each in their own 1:1 chat.
  /// A photo/video is uploaded once and shared by all copies.
  Future<void> _deliverBroadcast(Chat chat, Message m) async {
    try {
      if (_fileKinds.contains(m.kind) && m.media?['id'] == null && StickerPacks.known(m.media?['bs']) == null) await _uploadMedia(m);
    } catch (_) {
      return; // stays "sending"
    }
    var ok = 0;
    for (final u in chat.members) {
      final target = await chatForUser(u);
      if (target == null) continue;
      final copy = Message(
        id: _newId(),
        text: m.text,
        fromMe: true,
        time: DateTime.now(),
        status: MsgStatus.sending,
        kind: m.kind,
        voiceSeconds: m.voiceSeconds,
        mediaPath: m.mediaPath,
        media: m.media == null ? null : Map<String, dynamic>.from(m.media!),
        expiresAt: target.disappear > 0 ? DateTime.now().add(Duration(seconds: target.disappear)) : null,
      );
      target.messages.add(copy);
      await _deliver(target, copy);
      ok++;
    }
    if (ok > 0 && m.status == MsgStatus.sending) m.status = MsgStatus.sent;
    _s.changed();
  }

  // ------------------------------------------------------------------ notes
  /// What I write to myself, for my computer. Its files go to the server first, locked like all others.
  Future<void> _noteToComputer(Chat chat, Message m) async {
    if (_fileKinds.contains(m.kind) && m.mediaPath != null && m.media?['id'] == null && StickerPacks.known(m.media?['bs']) == null) {
      try {
        await _uploadMedia(m);
      } catch (_) {} // the computer shows it without its file
    }
    final md = {...?m.media}..removeWhere((k, _) => localKeys.contains(k));
    WebLink.instance.sent(chat, m.id, {'t': m.text, 'ts': m.time.millisecondsSinceEpoch, if (md.isNotEmpty) 'md': md});
  }

  /// "Name (You)": chat with yourself, shows your own name and photo like WhatsApp.
  void _ensureNotes() {
    if (!_s.chats.any((c) => c.isNotes)) {
      _s.chats.add(Chat(id: 'notes', name: 'You', initials: '✎', colorIndex: 2, pinned: true, about: 'Message yourself', peerId: _uid, phone: _s.phone));
    }
    if (_syncNotesProfile()) _s.changed();
  }

  /// Keeps the notes chat showing my current name and photo. True if something changed.
  bool _syncNotesProfile() {
    Chat? n;
    for (final c in _s.chats) {
      if (c.isNotes) n = c;
    }
    if (n == null) return false;
    final me = _s.name.trim().isEmpty ? 'You' : _s.name.trim();
    final name = me == 'You' ? 'You' : '$me (You)';
    final parts = me.split(' ').where((x) => x.isNotEmpty).toList();
    final ini = parts.isEmpty ? '✎' : (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
    if (n.name == name && n.photo == _s.myPhoto && n.initials == ini && n.about == 'Message yourself') return false;
    n.name = name;
    n.initials = ini;
    n.photo = _s.myPhoto;
    n.about = 'Message yourself';
    return true;
  }

  // ------------------------------------------------------------------ reminders
  /// Message id → reminder time (ms). Only on this phone; the server just rings at that time.
  final Map<String, int> reminders = {};

  Future<void> _loadReminders() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('reminders_$_uid');
      reminders
        ..clear()
        ..addAll({for (final e in ((raw == null ? {} : jsonDecode(raw)) as Map).entries) e.key.toString(): (e.value as num).toInt()});
      final now = DateTime.now().millisecondsSinceEpoch;
      reminders.removeWhere((_, at) => at < now - 86400000);
    } catch (_) {}
  }

  Future<void> _saveReminders() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('reminders_$_uid', jsonEncode(reminders));
  }

  Future<void> setReminder(Chat chat, Message m, DateTime at) async {
    await Api.instance.request('POST', '/v1/reminders', {'id': 'rem-${m.id}', 'at': at.millisecondsSinceEpoch, 'chat': chat.id, 'msgId': m.id});
    reminders[m.id] = at.millisecondsSinceEpoch;
    _s.changed();
    await _saveReminders();
  }

  Future<void> clearReminder(Message m) async {
    m.media?.remove('as');
    reminders.remove(m.id);
    _s.changed();
    try {
      await Api.instance.request('DELETE', '/v1/reminders/rem-${m.id}');
    } catch (_) {}
    await _saveReminders();
  }

  void _onReminder(Map<String, dynamic> ev) {
    final msgId = ev['msgId'] as String? ?? '';
    if (msgId.startsWith('bday:')) {
      final uid = msgId.substring(5);
      unawaited(Notifier.instance.showBirthday(ev['chat'] as String? ?? '', nameFor(uid), uid));
      _s.changed();
      return;
    }
    if (msgId == 'baatu-tasks') {
      final open = Assistant.openTasks;
      if (open.isNotEmpty) unawaited(Notifier.instance.showReminder('notes', 'Baatu', open.map(Assistant.titleOf).join(', '), msgId, title: Assistant.nudgeTitle(open.length)));
      unawaited(Assistant.planNudge());
      return;
    }
    final chat = chatById(ev['chat'] as String? ?? '');
    final m = _find(msgId);
    if (m == null && (chat?.isNotes ?? false)) return; // deleted since
    reminders.remove(msgId);
    unawaited(_saveReminders());
    _s.changed();
    final cb = m?.media?['cb'];
    if (cb is Map && chat?.peerId != null) {
      unawaited(Notifier.instance.showCallBack(chat!.peerId!, chat.id, chat.name, CallAbout.fromJson(cb), cb['v'] == true, msgId));
      return;
    }
    unawaited(Notifier.instance.showReminder(ev['chat'] as String? ?? '', chat?.name ?? 'BAATLY', m == null ? 'Tap to see the message' : chat?.isNotes == true && m.kind == MsgKind.text ? Assistant.titleOf(m) : _plainPreview(m), msgId, title: chat?.isNotes == true ? 'Reminder from Baatu' : null));
  }

  static String _plainPreview(Message m) => switch (m.kind) {
        MsgKind.image => 'Photo${m.text.trim().isEmpty ? '' : ': ${m.text.trim()}'}',
        MsgKind.capsule => 'Your capsule "${m.media?['title'] ?? ''}" can be opened now',
        MsgKind.video => 'Video',
        MsgKind.voice => 'Voice message',
        MsgKind.doc => (m.media?['name'] as String?) ?? 'Document',
        _ => m.text.trim().isEmpty ? 'Message' : m.text.trim(),
      };

  // ------------------------------------------------------------------ control messages
  static MsgKind kindOf(String? type) => switch (type) {
        'image' => MsgKind.image,
        'voice' => MsgKind.voice,
        'doc' => MsgKind.doc,
        'poll' => MsgKind.poll,
        'location' => MsgKind.location,
        'contact' => MsgKind.contact,
        'event' => MsgKind.event,
        'video' => MsgKind.video,
        'checklist' => MsgKind.checklist,
        'ledger' => MsgKind.ledger,
        'capsule' => MsgKind.capsule,
        'screen' => MsgKind.screen,
        _ => MsgKind.text,
      };

  Message? _find(String msgId) {
    for (final c in _s.chats) {
      for (final m in c.messages) {
        if (m.id == msgId) return m;
      }
    }
    return null;
  }

  /// Reactions that couldn't be sent (offline): sent again on the next sync.
  final _unsentReactions = <String>{};

  /// Tells the others about my reaction on [m] (or that I removed it).
  Future<void> sendReaction(Message m) async {
    Chat? chat;
    for (final c in _s.chats) {
      if (c.messages.contains(m)) chat = c;
    }
    if (chat == null || !chat.isReal || chat.isNotes || chat.isBroadcast) return;
    final e = m.reaction ?? '';
    try {
      // 1:1: a new reaction may show a notification, removing one never does.
      final quiet = chat.isGroup || e.isEmpty;
      final sent = await _sendPayload(chat, _newId(), {'rx': {'m': m.id, 'e': e}, 'ts': DateTime.now().millisecondsSinceEpoch}, silent: quiet);
      if (!sent) throw StateError('not sent');
      _unsentReactions.remove(m.id);
    } catch (_) {
      _unsentReactions.add(m.id);
    }
  }

  /// Asked for soon enough after sending. [ts] is when the sender tapped it: if they
  /// were offline just then, it may reach the server up to 3 days later.
  static bool _inTime(Message m, DateTime at, dynamic ts, int minutes) {
    final late = at.difference(m.time);
    if (late.inMinutes < minutes) return true;
    return ts is int && late.inDays < 3 && DateTime.fromMillisecondsSinceEpoch(ts).difference(m.time).inMinutes < minutes;
  }

  /// The chat with message [id], if [from] is in it too.
  Chat? _chatOf(String id, String from) {
    for (final c in _s.chats) {
      if (c.groupId == null ? c.peerId != from : c.members.isNotEmpty && !c.members.contains(from)) continue;
      if (c.messages.any((m) => m.id == id)) return c;
    }
    return null;
  }

  /// Who may pin: both people in a chat; in a group whoever may edit it. The phone of the
  /// sender checks this too, but that one could be running a changed BAATLY.
  static bool mayPin(Chat c, String who) => c.groupId == null || c.editInfo == 'all' || c.admins.contains(who);

  void _onControl(String from, Map<String, dynamic> c, DateTime at) {
    // Only in a chat they are in: knowing a message's number is not enough.
    Message? find(String id) => _chatOf(id, from)?.messages.firstWhere((m) => m.id == id);
    if (c['rx'] is Map) {
      final v = (c['rx'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      final e = v['e'] as String? ?? '';
      if (m != null && !m.deleted) {
        if (e.isEmpty || e.length > 16) {
          m.reactions.remove(from);
        } else {
          m.reactions[from] = e;
        }
      }
    } else if (c['del'] is String) {
      final m = find(c['del'] as String);
      // Only the sender can delete it, and only for a short while.
      if (m != null && !m.fromMe && (m.from == null || m.from == from) && _inTime(m, at, c['ts'], 10)) {
        _wipe(m);
      }
    } else if (c['edit'] is Map) {
      final v = (c['edit'] as Map).cast<String, dynamic>();
      final m = find(v['id'] as String? ?? '');
      // Only the sender can edit, and only for a short while.
      if (m != null && !m.fromMe && !m.deleted && (m.from == null || m.from == from) && _inTime(m, at, c['ts'], 20)) {
        m.text = (v['t'] as String? ?? m.text);
        (m.media ??= <String, dynamic>{})['ed'] = true;
      }
    } else if (c['opened'] is String) {
      final m = find(c['opened'] as String);
      if (m != null && m.fromMe) m.opened = true;
    } else if (c['pin'] is String || c['unpin'] is String) {
      final id = (c['pin'] ?? c['unpin']) as String;
      final ch = _chatOf(id, from);
      if (ch != null && mayPin(ch, from)) ch.pinnedId = c['pin'] is String ? id : null;
    } else if (c['live'] is Map) {
      final v = (c['live'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      if (m != null && m.kind == MsgKind.location && !m.fromMe) {
        if (v['stop'] == true) {
          m.media!['stopped'] = true;
        } else {
          m.media!['lat'] = v['lat'];
          m.media!['lng'] = v['lng'];
          m.media!['upd'] = DateTime.now().millisecondsSinceEpoch;
        }
      }
    } else if (c['ss'] is Map) {
      final v = (c['ss'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      if (m != null && m.kind == MsgKind.screen && !m.fromMe) {
        m.media!['secs'] = v['secs'];
        screenEnded(m.id);
      }
    } else if (c['cl'] is Map) {
      final v = (c['cl'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      if (m != null && m.kind == MsgKind.checklist) _applyChecklist(from, m, v);
    } else if (c['hs'] is Map) {
      final v = (c['hs'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      if (m != null && m.kind == MsgKind.ledger) _applyLedger(from, m, v);
    } else if (c['vote'] is Map) {
      final v = (c['vote'] as Map).cast<String, dynamic>();
      final m = find(v['m'] as String? ?? '');
      if (m != null && m.kind == MsgKind.poll) {
        final votes = ((m.media!['votes'] as Map?) ?? {}).cast<String, dynamic>();
        votes[from] = [for (final x in (v['c'] as List? ?? [])) (x as num).toInt()];
        m.media!['votes'] = votes;
      }
    }
    _s.changed();
  }

  void _wipe(Message m) {
    for (final t in _s.chats.expand((c) => c.topics)) {
      if (t.from?['m'] == m.id) t.from!['t'] = '';
    }
    if (m.have != null) {
      m.have = null;
      unawaited(MediaFiles.partial().then((d) => BigFiles.forget(d, m.id)).then((_) {}, onError: (_) {}));
    }
    Dust.burst(m.id);
    m.deleted = true;
    m.reaction = null;
    m.reactions.clear();
    m.text = '';
    if (m.kind == MsgKind.capsule && m.media != null) unawaited(Capsules.discard(m.media!));
    m.kind = MsgKind.text;
    m.media = null;
    final p = m.mediaPath;
    m.mediaPath = null;
    if (p != null) {
      try {
        File(p).deleteSync();
      } catch (_) {}
    }
  }

  /// Delete for everyone (my messages, recent ones).
  /// Edit a message I sent (allowed for a few minutes, like WhatsApp).
  Future<void> editMessage(Chat chat, Message m, String text) async {
    m.text = text;
    (m.media ??= <String, dynamic>{})['ed'] = true;
    if (chat.isNotes) {
      if (m.media!['tk'] == 1) m.media!['tt'] = text.trim();
      Assistant.onNote(chat, m);
    }
    _s.changed();
    await _tell(chat, {'edit': {'id': m.id, 't': text}});
  }

  Future<void> deleteForEveryone(Chat chat, Message m) async {
    final md = m.media ?? {};
    final files = <String>[
      if (md['id'] is String) md['id'] as String,
      for (final x in (md['files'] as List? ?? [])) '$x',
      // A capsule that is still being uploaded.
      for (final x in (md['src'] as List? ?? [])) if ((x as Map)['id'] is String) x['id'] as String,
    ];
    var capsule = md['cid'] as String?;
    // Forwarded without a new upload: another message of mine still needs these.
    for (final o in _s.chats.expand((c) => c.messages)) {
      if (!o.fromMe || o.deleted || o.media == null || identical(o, m)) continue;
      files.removeWhere((id) => o.media!['id'] == id || (o.media!['files'] as List? ?? const []).contains(id));
      if (o.media!['cid'] == capsule) capsule = null;
    }
    // Still in its undo time: they never have to hear of it.
    if (m.media?['un'] != null) {
      var gone = false;
      try {
        gone = await undoSend(chat, m);
      } catch (_) {}
      if (gone) return;
      m = chat.messages.firstWhere((x) => x.id == m.id, orElse: () => m); // it has just gone out
    }
    if (m.busy) _cancel.add(m.id);
    if (ScreenShare.instance.isMine(m)) unawaited(ScreenShare.instance.stop());
    _wipe(m);
    _s.changed();
    if (!chat.isReal) return;
    unawaited(_recall({
      'msgId': m.id,
      if (chat.groupId != null) 'group': chat.groupId else 'to': chat.isBroadcast ? chat.members : [if (chat.peerId != null) chat.peerId],
      if (files.isNotEmpty) 'media': files,
      if (capsule != null) 'capsule': capsule,
    }));
    await _tellDeleted(chat, m.id, DateTime.now().millisecondsSinceEpoch);
  }

  /// Tells the other phones to delete it. Offline: kept and sent on the next sync.
  Future<void> _tellDeleted(Chat chat, String id, int ts) async {
    try {
      await _sendPayload(chat, _newId(), {'del': id, 'ts': ts}, silent: true);
    } catch (_) {
      await _keepRecall({'del': id, 'chat': chat.id, 'ts': ts});
    }
  }

  /// Removes the message and its files from the server too. Offline: tried again on the next sync.
  Future<void> _recall(Map<String, dynamic> what) async {
    try {
      await Api.instance.request('POST', '/v1/messages/recall', what);
    } on ApiException catch (e) {
      if (e.status == 0 || e.status >= 500 || e.status == 429) await _keepRecall(what);
    } catch (_) {
      await _keepRecall(what);
    }
  }

  Future<void> _keepRecall(Map<String, dynamic> what) async {
    try {
      final p = await SharedPreferences.getInstance();
      final k = 'recall_$_uid';
      await p.setStringList(k, [...(p.getStringList(k) ?? const <String>[]).take(200), jsonEncode(what)]);
    } catch (_) {}
  }

  Future<void> _retryRecalls() async {
    final p = await SharedPreferences.getInstance();
    final k = 'recall_$_uid';
    final list = p.getStringList(k) ?? const <String>[];
    if (list.isEmpty) return;
    await p.remove(k);
    for (final x in list) {
      final what = jsonDecode(x) as Map<String, dynamic>;
      if (what['del'] == null) {
        await _recall(what);
        continue;
      }
      final ts = what['ts'] as int;
      if (DateTime.now().millisecondsSinceEpoch - ts > const Duration(days: 3).inMilliseconds) continue;
      for (final c in _s.chats.where((c) => c.id == what['chat']).toList()) {
        await _tellDeleted(c, what['del'] as String, ts);
      }
    }
  }

  /// View once: after I've seen it, remove the file and tell the sender.
  Future<void> markOpened(Chat chat, Message m) async {
    m.opened = true;
    final p = m.mediaPath;
    m.mediaPath = null;
    if (p != null) {
      try {
        await File(p).delete();
      } catch (_) {}
    }
    m.media?.remove('thumb');
    _s.changed();
    final sender = m.from ?? chat.peerId;
    if (sender == null) return;
    await _tell(chat, {'opened': m.id}, onlyTo: sender);
  }

  // ------------------------------------------------------------------ shared checklist + hisaab
  /// Checklist: op 'tick' | 'untick' | 'add' (+ text) | 'rm'.
  void checklistOp(Chat chat, Message m, String op, String itemId, {String text = ''}) {
    final v = {'m': m.id, 'op': op, 'i': itemId, if (text.isNotEmpty) 't': text};
    _applyChecklist(_uid ?? 'me', m, v);
    _s.changed();
    unawaited(_tell(chat, {'cl': v}));
  }

  void _applyChecklist(String from, Message m, Map<String, dynamic> v) {
    final md = m.media ??= <String, dynamic>{};
    final items = [for (final x in (md['items'] as List? ?? [])) (x as Map).cast<String, dynamic>()];
    final id = v['i'] as String? ?? '';
    final op = v['op'] as String? ?? '';
    final i = items.indexWhere((x) => x['id'] == id);
    if (op == 'add' && i < 0 && id.isNotEmpty && items.length < 100) {
      final t = (v['t'] as String? ?? '').trim();
      if (t.isNotEmpty) items.add({'id': id, 't': t.length > 200 ? t.substring(0, 200) : t, 'by': from});
    } else if (i >= 0 && op == 'tick') {
      items[i]['done'] = from;
    } else if (i >= 0 && op == 'untick') {
      items[i].remove('done');
    } else if (i >= 0 && op == 'rm' && (items[i]['by'] == from || m.fromMe || m.from == from)) {
      items.removeAt(i);
    }
    md['items'] = items;
  }

  /// Hisaab: op 'add' (expense map) | 'del' (expense id).
  void ledgerOp(Chat chat, Message m, String op, Map<String, dynamic> e) {
    final v = {'m': m.id, 'op': op, 'e': e};
    _applyLedger(_uid ?? 'me', m, v);
    _s.changed();
    unawaited(_tell(chat, {'hs': v}));
  }

  void _applyLedger(String from, Message m, Map<String, dynamic> v) {
    final md = m.media ??= <String, dynamic>{};
    final exp = [for (final x in (md['exp'] as List? ?? [])) (x as Map).cast<String, dynamic>()];
    final e = ((v['e'] as Map?) ?? {}).cast<String, dynamic>();
    final id = e['id'] as String? ?? '';
    final op = v['op'] as String? ?? '';
    final i = exp.indexWhere((x) => x['id'] == id);
    if (op == 'add' && i < 0 && id.isNotEmpty && exp.length < 500) {
      final a = (e['a'] as num?)?.toInt() ?? 0;
      final split = [for (final x in (e['s'] as List? ?? [])) x.toString()];
      if (a > 0 && split.isNotEmpty && e['p'] is String) {
        exp.add({
          'id': id,
          'd': '${e['d'] ?? ''}',
          'a': a,
          'p': e['p'],
          's': split,
          if (e['st'] == true) 'st': true,
          'at': (e['at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
          'by': from,
        });
      }
    } else if (op == 'del' && i >= 0 && (exp[i]['by'] == from || exp[i]['p'] == from)) {
      exp.removeAt(i);
    }
    md['exp'] = exp;
  }

  String newItemId() => _newId();

  /// Vote in a poll (replaces my previous vote).
  Future<void> vote(Chat chat, Message m, List<int> choices) async {
    final votes = ((m.media!['votes'] as Map?) ?? {}).cast<String, dynamic>();
    votes[_uid ?? 'me'] = choices;
    m.media!['votes'] = votes;
    _s.changed();
    await _tell(chat, {'vote': {'m': m.id, 'c': choices}});
  }

  /// Location / contact / event / poll: no file, just details.
  void sendCard(Chat chat, MsgKind kind, Map<String, dynamic> md, {String text = '', bool forwarded = false}) {
    if (forwarded) md['fw'] = true;
    // The other phone goes by this; without it the card arrives as a blank message.
    if (kind != MsgKind.text) md['type'] ??= kind.name;
    if (kind == MsgKind.capsule && forwarded) {
      if (md['src'] != null) return; // not locked yet: nothing to pass on
      md.removeWhere((k, _) => Capsules.localKeys.contains(k));
    }
    final m = Message(
      id: _newId(),
      text: text,
      fromMe: true,
      time: DateTime.now(),
      status: chat.isReal ? MsgStatus.sending : MsgStatus.read,
      kind: kind,
      media: md,
      expiresAt: chat.disappear > 0 ? DateTime.now().add(Duration(seconds: chat.disappear)) : null,
    )..topic = _topicFor(chat, null);
    chat.messages.add(m);
    if (chat.archived) chat.archived = false;
    _s.changed();
    if (chat.isReal) unawaited(_deliver(chat, m));
    if (kind == MsgKind.capsule && forwarded) unawaited(Capsules.keep(chat, m));
  }

  String? get myId => _uid;

  /// Someone's encryption key, if this phone knows it.
  String? keyOf(String user) => _peers[user]?.key;

  // ------------------------------------------------------------------ screen share
  /// My sharing is over: the card says so on both phones.
  Future<void> endScreen(Chat chat, Message m) async {
    if (m.media == null) return; // deleted meanwhile
    final secs = DateTime.now().difference(m.time).inSeconds;
    m.media!['stopped'] = true;
    m.media!['secs'] = secs;
    _s.changed();
    unawaited(_saveNow());
    try {
      await _sendPayload(chat, _newId(), {'ss': {'m': m.id, 'secs': secs}}, silent: true);
    } catch (_) {}
  }

  /// Their sharing is over.
  void screenEnded(String id) {
    final m = _find(id);
    if (m == null || m.kind != MsgKind.screen || m.media?['stopped'] == true) {
      ScreenShare.instance.ended(id);
      return;
    }
    m.media!['stopped'] = true;
    ScreenShare.instance.ended(id);
    _s.changed();
    saveSoon();
  }

  /// BAATLY was closed while sharing: nothing is live any more.
  void _closeOldScreens() {
    for (final c in _s.chats) {
      for (final m in c.messages) {
        if (m.fromMe && m.kind == MsgKind.screen && m.media?['stopped'] != true && !ScreenShare.instance.isMine(m)) unawaited(endScreen(c, m));
      }
    }
  }

  // ------------------------------------------------------------------ live location
  final Map<String, StreamSubscription<Position>> _live = {};

  /// Starts live location: posts the card, then keeps sending position updates
  /// (a "BAATLY is sharing your location" notification keeps it running).
  void shareLive(Chat chat, Map<String, dynamic> md) {
    sendCard(chat, MsgKind.location, md);
    _startLive(chat, chat.messages.last);
  }

  void _startLive(Chat chat, Message m) {
    final until = DateTime.fromMillisecondsSinceEpoch((m.media?['until'] as int?) ?? 0);
    if (!until.isAfter(DateTime.now()) || _live.containsKey(m.id)) return;
    DateTime last = DateTime(0);
    final settings = AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
      intervalDuration: const Duration(seconds: 20),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Sharing live location',
        notificationText: 'BAATLY is sharing your live location',
        enableWakeLock: true,
      ),
    );
    _live[m.id] = Geolocator.getPositionStream(locationSettings: settings).listen((p) {
      if (!until.isAfter(DateTime.now()) || m.media?['stopped'] == true) {
        unawaited(stopLive(chat, m));
        return;
      }
      m.media!['lat'] = p.latitude;
      m.media!['lng'] = p.longitude;
      m.media!['upd'] = DateTime.now().millisecondsSinceEpoch;
      _s.changed();
      if (DateTime.now().difference(last).inSeconds < 15) return;
      last = DateTime.now();
      unawaited(_sendPayload(chat, _newId(), {'live': {'m': m.id, 'lat': p.latitude, 'lng': p.longitude}}, silent: true).then((_) {}, onError: (_) {}));
    }, onError: (_) {});
  }

  Future<void> stopLive(Chat chat, Message m) async {
    await _live.remove(m.id)?.cancel();
    m.media?['stopped'] = true;
    _s.changed();
    try {
      await _sendPayload(chat, _newId(), {'live': {'m': m.id, 'stop': true}}, silent: true);
    } catch (_) {}
  }

  /// After a restart, keep sharing anything still live.
  void _resumeLive() {
    for (final c in _s.chats) {
      for (final m in c.messages) {
        if (m.fromMe && m.kind == MsgKind.location && m.media?['live'] == true && m.media?['stopped'] != true) _startLive(c, m);
      }
    }
  }

  // ------------------------------------------------------------------ groups
  Chat _upsertGroup(Map<String, dynamic> g) {
    final gid = g['id'] as String;
    Chat? chat;
    for (final c in _s.chats) {
      if (c.groupId == gid) chat = c;
    }
    final name = g['name'] as String? ?? 'Group';
    chat ??= () {
      final c = Chat(
        id: 'g_$gid',
        name: name,
        initials: initialsOf(name),
        colorIndex: gid.codeUnits.fold<int>(0, (a, b) => a + b) % 7,
        isGroup: true,
        groupId: gid,
      );
      c.disappear = _s.defaultTimer;
      _s.chats.add(c);
      return c;
    }();
    chat.name = name;
    chat.initials = initialsOf(name);
    final members = <String>[];
    final admins = <String>{};
    final tags = <String, (String, int)>{};
    final faces = <String, Map<String, dynamic>>{};
    for (final x in (g['members'] as List? ?? [])) {
      final m = (x as Map).cast<String, dynamic>();
      final id = m['id'] as String;
      members.add(id);
      if (m['role'] == 'admin') admins.add(id);
      if ('${m['tag'] ?? ''}'.isNotEmpty) tags[id] = ('${m['tag']}', (m['tag_color'] as num?)?.toInt() ?? 0);
      if (id == _uid) continue;
      final phone = _numberOf(_peers[id], m['phone'] as String? ?? '');
      final p = _peers[id] ?? Peer(id, nameFor(id, phone: phone, profileName: m['name'] as String?), phone, '', null);
      if (m['x25519'] != null) p.key = m['x25519'] as String;
      p.phone = phone;
      p.username = m['username'] as String? ?? '';
      if ((m['name'] as String? ?? '').isNotEmpty) p.profile = m['name'] as String;
      _applyProfileName(p);
      if (m['as'] is Map) {
        final as = m['as'] as Map;
        final v = (as['photo_ver'] as num?)?.toInt() ?? 0;
        final old = chat.faces[id];
        faces[id] = {'n': as['name'], 'v': v, if (v > 0 && old?['v'] == v && old?['p'] != null) 'p': old!['p']};
      }
      _peers[id] = p;
    }
    chat.members = members;
    chat.admins = admins;
    chat.tags = tags;
    chat.faces = faces;
    if (faces.isNotEmpty) unawaited(_syncFaces(chat));
    final pv = (g['photo_ver'] as int?) ?? 0;
    if (pv > 0 && (pv != chat.photoVer || chat.photo == null || !File(chat.photo!).existsSync())) unawaited(_syncGroupPhoto(chat, pv));
    if (pv == 0 && chat.photo != null) {
      chat.photo = null;
      chat.photoVer = 0;
    }
    chat.description = g['about'] as String? ?? chat.description;
    chat.editInfo = g['edit_info'] as String? ?? chat.editInfo;
    chat.sendMessages = g['send_messages'] as String? ?? chat.sendMessages;
    chat.slow = (g['slow'] as num?)?.toInt() ?? chat.slow;
    chat.left = _uid != null && !members.contains(_uid);
    chat.about = memberLine(chat);
    return chat;
  }

  /// "You, Riya, Aman" for the header.
  String memberLine(Chat c) {
    final names = <String>[];
    for (final u in c.members) {
      names.add(u == _uid ? 'You' : nameIn(c, u));
    }
    names.sort((a, b) => a == 'You' ? 1 : b == 'You' ? -1 : a.compareTo(b));
    return names.join(', ');
  }

  Future<Chat?> _groupChat(String gid, {bool refresh = false}) async {
    for (final c in _s.chats) {
      if (c.groupId == gid && !refresh && c.members.isNotEmpty) return c;
    }
    try {
      final d = await Api.instance.request('GET', '/v1/groups/$gid');
      return _upsertGroup((d['group'] as Map).cast<String, dynamic>());
    } on ApiException catch (e) {
      if (e.code == 'NOT_IN_GROUP') {
        for (final c in _s.chats) {
          if (c.groupId == gid) {
            c.left = true;
            return c;
          }
        }
      }
      return null;
    }
  }

  /// All my groups (e.g. after logging in on a new phone).
  Future<void> loadGroups() async {
    try {
      final d = await Api.instance.request('GET', '/v1/groups');
      for (final g in (d['groups'] as List? ?? [])) {
        _upsertGroup((g as Map).cast<String, dynamic>());
      }
      _s.changed();
    } catch (_) {}
  }

  String _who(String id) => id == _uid ? 'You' : nameFor(id);

  Future<bool> _onGroupEvent(Map<String, dynamic> ev) async {
    final gid = ev['group'] as String;
    final actor = ev['actor'] as String? ?? '';
    final targets = [for (final x in (ev['targets'] as List? ?? [])) x.toString()];
    Chat? chat = await _groupChat(gid, refresh: true);
    if (chat == null) {
      // Removed before we ever saw it.
      return true;
    }
    final names = targets.map(_who).join(', ');
    final text = switch (ev['action']) {
      'created' => '${_who(actor)} created group "${ev['name'] ?? chat.name}"',
      'added' => '${_who(actor)} added $names',
      'joined' => '$names joined using an invite link',
      'removed' => '${_who(actor)} removed $names',
      'left' => '$names left',
      'number' => actor == _uid ? null : '${_who(actor)} changed their phone number',
      'renamed' => '${_who(actor)} changed the group name to "${ev['name']}"',
      'about' => '${_who(actor)} changed the group description',
      'photo' => "${_who(actor)} changed this group's icon",
      'admin' => '$names ${targets.contains(_uid) ? 'are' : 'is'} now an admin',
      'unadmin' => '$names ${targets.contains(_uid) ? 'are' : 'is'} no longer an admin',
      'photo_removed' => "${_who(actor)} deleted this group's icon",
      'edit_info' => ev['value'] == 'admins'
          ? "${_who(actor)} changed this group's settings to allow only admins to edit this group's info"
          : "${_who(actor)} changed this group's settings to allow all members to edit this group's info",
      'send_messages' => ev['value'] == 'admins'
          ? "${_who(actor)} changed this group's settings to allow only admins to send messages to this group"
          : "${_who(actor)} changed this group's settings to allow all members to send messages to this group",
      'slow' => ((ev['value'] as num?) ?? 0) > 0 ? '${_who(actor)} turned on slow mode: ${slowLabel((ev['value'] as num).toInt())}' : '${_who(actor)} turned off slow mode',
      _ => null,
    };
    if (text != null) {
      chat.messages.add(Message(
        id: 'sys_${ev['id'] ?? _newId()}',
        text: text,
        fromMe: false,
        time: DateTime.fromMillisecondsSinceEpoch(ev['at'] as int? ?? DateTime.now().millisecondsSinceEpoch),
        kind: MsgKind.system,
      ));
    }
    if (const {'added', 'joined'}.contains(ev['action']) && targets.contains(_uid)) {
      chat.welcomeDue = true;
      unawaited(_fetchWelcomes());
    }
    _s.changed();
    await _saveNow();
    return true;
  }

  // ------------------------------------------------------------------ BAATLY Web
  /// id -> name (and colour) of everyone the browser may have to name.
  Map<String, dynamic> peopleForWeb() => {for (final p in _peers.values) p.id: nameFor(p.id)};

  /// I did something in the browser.
  Future<bool> _onSelf(Map<String, dynamic> ev) async {
    final Map<String, dynamic> x;
    try {
      x = await E2E.instance.open(ev['body'] as String, E2E.instance.publicKey);
    } catch (_) {
      return true; // from before this phone had this key
    }
    if (x['k'] == 'read') {
      final c = _s.chats.where((c) => c.id == x['c']).firstOrNull;
      if (c == null) return true;
      // The browser has told them already.
      for (final m in c.messages) {
        if (!m.fromMe && !c.inBranch(m)) m.readSent = true;
      }
      c.unread = c.branchUnread;
      for (final t in c.topics) {
        if (t.from == null) t.unread = 0;
      }
      unawaited(Notifier.instance.clear(c.groupId ?? c.peerId ?? c.id));
      _s.changed();
      await _saveNow();
      return true;
    }
    if (x['k'] == 'do') {
      await WebLink.instance.does(x);
      return true;
    }
    if (x['k'] != 'out' || !safeId('${x['id']}')) return true;
    final Chat? chat;
    if (x['g'] is String) {
      chat = await _groupChat(x['g'] as String);
    } else if (x['u'] == _uid) {
      _ensureNotes();
      chat = _s.chats.where((c) => c.isNotes).firstOrNull;
    } else {
      try {
        chat = _chatFor(await _peer('${x['u']}'));
      } catch (_) {
        return false; // offline: later
      }
    }
    if (chat == null) return false;
    final p = (x['p'] as Map).cast<String, dynamic>();
    if (x['s'] == 1) {
      _ownControl(chat, p);
    } else if (!chat.messages.any((m) => m.id == x['id'])) {
      final md = (p['md'] as Map?)?.cast<String, dynamic>(), ttl = (p['ttl'] as num?)?.toInt() ?? 0;
      final at = DateTime.fromMillisecondsSinceEpoch((p['ts'] as num?)?.toInt() ?? ev['at'] as int);
      chat.messages.add(Message(
        id: x['id'] as String,
        text: p['t'] as String? ?? '',
        fromMe: true,
        time: at,
        status: MsgStatus.sent,
        kind: kindOf(md?['type'] as String?),
        voiceSeconds: (md?['dur'] as num?)?.toInt() ?? 0,
        media: md,
        expiresAt: ttl > 0 ? at.add(Duration(seconds: ttl)) : null,
      )..topic = chat.takeTopic(p['tp']));
      chat.messages.sort((a, b) => a.time.compareTo(b.time));
      if (chat.isNotes) {
        final m = chat.messages.firstWhere((m) => m.id == x['id']);
        m.status = MsgStatus.read;
        Assistant.onNote(chat, m);
      } else {
        // Its ticks may have been faster.
        unawaited(sync());
      }
    }
    _s.changed();
    await _saveNow();
    return true;
  }

  /// An edit, a reaction or a delete of mine, made in the browser and already sent from there.
  void _ownControl(Chat chat, Map<String, dynamic> c) {
    Message? find(Object? id) => chat.messages.where((m) => m.id == id).firstOrNull;
    if (c['rx'] is Map) {
      final m = find((c['rx'] as Map)['m']), e = '${(c['rx'] as Map)['e'] ?? ''}';
      if (m != null && !m.deleted && e.length <= 16) m.reaction = e.isEmpty ? null : e;
    } else if (c['del'] is String) {
      final m = find(c['del']);
      if (m != null && m.fromMe && !m.deleted) _wipe(m);
    } else if (c['edit'] is Map) {
      final v = c['edit'] as Map, m = find(v['id']);
      if (m != null && m.fromMe && !m.deleted) {
        m.text = '${v['t'] ?? m.text}';
        (m.media ??= <String, dynamic>{})['ed'] = true;
      }
    }
  }

  // ------------------------------------------------------------------ change number
  /// The code was typed: from now on the account has the new number.
  Future<void> changeNumber(String requestId, String code, NumberNews who) async {
    final tell = switch (who) {
      NumberNews.nobody => <String>{},
      NumberNews.contacts => {for (final p in _peers.values) if (ContactBook.instance.names.containsKey(p.phone)) p.id},
      NumberNews.chats => {for (final c in _s.chats) if (c.peerId != null && !c.isNotes && !c.request && c.messages.any((m) => m.kind != MsgKind.system)) c.peerId!},
    };
    final d = await Api.instance.request('POST', '/v1/me/number', {'requestId': requestId, 'code': code, 'tell': tell.toList()});
    _s.toggle(() => _s.phone = d['phone'] as String); // saved too
    // The server knows me by the old number on this connection.
    _closeSocket();
    unawaited(_connect());
  }

  /// "Shivani started a voice chat": only a line in the chat, no phone rings.
  Future<bool> _onVoiceStarted(Map<String, dynamic> ev) async {
    final chat = chatById('${ev['chat'] ?? ''}');
    if (chat == null) return true;
    final from = '${ev['from'] ?? ''}';
    chat.messages.add(Message(
      id: 'sys_${ev['id'] ?? _newId()}',
      text: '${from == _uid ? 'You' : nameIn(chat, from)} started a voice chat',
      fromMe: from == _uid,
      time: DateTime.fromMillisecondsSinceEpoch(ev['at'] as int? ?? DateTime.now().millisecondsSinceEpoch),
      kind: MsgKind.system,
    ));
    _s.changed();
    await _saveNow();
    return true;
  }

  Future<bool> _onNumber(Map<String, dynamic> ev) async {
    final id = ev['user'] as String? ?? '', phone = ev['phone'] as String? ?? '';
    final chat = _s.chats.where((c) => c.peerId == id && !c.isNotes).firstOrNull;
    if (chat == null) return true;
    chat.messages.add(Message(
      id: 'sys_${ev['id'] ?? _newId()}',
      text: phone.isEmpty ? '${chat.name} changed their phone number' : '${chat.name} has a new number',
      fromMe: false,
      time: DateTime.fromMillisecondsSinceEpoch(ev['at'] as int? ?? DateTime.now().millisecondsSinceEpoch),
      kind: MsgKind.system,
      media: {'nn': phone},
    ));
    _s.changed();
    await _saveNow();
    unawaited(_peer(id, refresh: true).then((_) {}, onError: (_) {}));
    return true;
  }

  // ------------------------------------------------------------------ welcome message
  /// What the admins say to somebody new. Only my phone gets it, once.
  Future<void> _fetchWelcomes() async {
    for (final c in _s.chats.where((c) => c.welcomeDue && c.groupId != null).toList()) {
      try {
        final d = await Api.instance.request('GET', '/v1/groups/${c.groupId}/welcome');
        if (!c.welcomeDue) continue; // another call was faster
        final text = '${d['message'] ?? ''}'.trim();
        if (d['due'] == true && text.isNotEmpty) {
          c.messages.removeWhere((m) => m.id == 'wel_${c.groupId}');
          c.messages.add(Message(
            id: 'wel_${c.groupId}',
            text: 'Welcome to ${c.name}',
            fromMe: false,
            time: DateTime.now(),
            kind: MsgKind.system,
            media: {'wl': 1, 't': text, if (d['about'] == true) 'a': 1},
          ));
        }
        c.welcomeDue = false;
        _s.changed();
        await _saveNow();
        if (d['due'] == true) await Api.instance.request('DELETE', '/v1/groups/${c.groupId}/welcome');
      } on ApiException catch (e) {
        if (_forGood(e)) c.welcomeDue = false;
      } catch (_) {}
    }
  }

  /// For admins: what new members see now.
  Future<({bool on, String text, bool about})> welcomeOf(Chat chat) async {
    final d = await Api.instance.request('GET', '/v1/groups/${chat.groupId}/welcome');
    return (on: d['on'] == true, text: '${d['message'] ?? ''}', about: d['about'] != false);
  }

  Future<void> setWelcome(Chat chat, {required bool on, required String text, required bool about}) =>
      Api.instance.request('PUT', '/v1/groups/${chat.groupId}/welcome', {'on': on, 'text': text, 'about': about});

  Future<Chat> createGroup(String name, List<String> memberIds) async {
    final d = await Api.instance.request('POST', '/v1/groups', {'name': name, 'members': memberIds});
    final chat = _upsertGroup((d['group'] as Map).cast<String, dynamic>());
    _s.changed();
    return chat;
  }

  Future<void> addMembers(Chat chat, List<String> ids) async {
    final d = await Api.instance.request('POST', '/v1/groups/${chat.groupId}/members', {'add': ids});
    _upsertGroup((d['group'] as Map).cast<String, dynamic>());
    _s.changed();
  }

  /// An admin gives a member a tag ('' takes it away).
  Future<void> setTag(Chat chat, String id, String tag, int color) async {
    final had = chat.tags[id];
    tag.isEmpty ? chat.tags.remove(id) : chat.tags[id] = (tag, color);
    _s.changed();
    try {
      await Api.instance.request('PUT', '/v1/groups/${chat.groupId}/members/$id/tag', {'tag': tag, 'color': color});
    } catch (_) {
      had == null ? chat.tags.remove(id) : chat.tags[id] = had;
      _s.changed();
      rethrow;
    }
  }

  static List<Map<String, dynamic>> _linkList(Map<String, dynamic> d) => [for (final x in (d['links'] as List? ?? [])) (x as Map).cast<String, dynamic>()];

  /// The group's invite links. [off]: first turns that one off (or, once it is, takes it off the list).
  Future<List<Map<String, dynamic>>> groupLinks(Chat chat, {String? off}) async =>
      _linkList(await Api.instance.request(off == null ? 'GET' : 'DELETE', '/v1/groups/${chat.groupId}/links${off == null ? '' : '/$off'}'));

  Future<List<Map<String, dynamic>>> newGroupLink(Chat chat, {required int seconds, required int max}) async =>
      _linkList(await Api.instance.request('POST', '/v1/groups/${chat.groupId}/links', {'seconds': seconds, 'max': max}));

  /// What group an invite link is for.
  Future<Map<String, dynamic>> groupBehind(String code) async {
    final d = await Api.instance.request('GET', '/v1/join/$code');
    final g = (d['group'] as Map).cast<String, dynamic>();
    if (g['photo'] is String) {
      try {
        final f = File('${(await getTemporaryDirectory()).path}/join_$code.jpg');
        await f.writeAsBytes(base64Decode(g['photo'] as String), flush: true);
        g['path'] = f.path;
      } catch (_) {} // without the photo then
    }
    return g;
  }

  Future<Chat> joinByLink(String code) async {
    final d = await Api.instance.request('POST', '/v1/join/$code', {});
    final chat = _upsertGroup((d['group'] as Map).cast<String, dynamic>())..welcomeDue = true;
    _s.changed();
    await _saveNow();
    unawaited(_fetchWelcomes());
    return chat;
  }

  // Group changes show instantly; the server call runs after (and undoes on error).
  Future<void> removeMember(Chat chat, String id) async {
    final before = [...chat.members];
    chat.members.remove(id);
    chat.admins.remove(id);
    chat.about = memberLine(chat);
    _s.changed();
    try {
      await Api.instance.request('DELETE', '/v1/groups/${chat.groupId}/members/$id');
    } catch (e) {
      chat.members = before;
      chat.about = memberLine(chat);
      _s.changed();
      rethrow;
    }
  }

  Future<void> setAdmin(Chat chat, String id, bool admin) async {
    admin ? chat.admins.add(id) : chat.admins.remove(id);
    _s.changed();
    try {
      await Api.instance.request(admin ? 'POST' : 'DELETE', '/v1/groups/${chat.groupId}/admins/$id');
    } catch (e) {
      admin ? chat.admins.remove(id) : chat.admins.add(id);
      _s.changed();
      rethrow;
    }
  }

  Future<void> renameGroup(Chat chat, String name) async {
    final d = await Api.instance.request('PATCH', '/v1/groups/${chat.groupId}', {'name': name});
    _upsertGroup((d['group'] as Map).cast<String, dynamic>());
    _s.changed();
  }

  Future<void> setGroupPhoto(Chat chat, String path) async {
    final bytes = await File(path).readAsBytes();
    // Show it right away; upload in the same step.
    final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
    await dir.create(recursive: true);
    final local = File('${dir.path}/g_${chat.groupId}_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await local.writeAsBytes(bytes, flush: true);
    final old = chat.photo;
    chat.photo = local.path;
    _s.changed();
    try {
      final d = await Api.instance.request('PUT', '/v1/groups/${chat.groupId}/photo', {'photo': base64Encode(await MediaFiles.photoBytes(local.path))});
      chat.photoVer = (d['ver'] as int?) ?? chat.photoVer + 1;
      if (old != null && old != local.path) {
        try {
          await File(old).delete();
        } catch (_) {}
      }
    } catch (e) {
      chat.photo = old;
      _s.changed();
      rethrow;
    }
  }

  Future<void> removeGroupPhoto(Chat chat) async {
    await Api.instance.request('DELETE', '/v1/groups/${chat.groupId}/photo');
    chat.photo = null;
    chat.photoVer = 0;
    _s.changed();
  }

  Future<void> setGroupDescription(Chat chat, String text) async {
    final d = await Api.instance.request('PATCH', '/v1/groups/${chat.groupId}', {'about': text});
    _upsertGroup((d['group'] as Map).cast<String, dynamic>());
    _s.changed();
  }

  Future<void> setGroupSettings(Chat chat, {String? editInfo, String? sendMessages, int? slow}) async {
    final oldE = chat.editInfo, oldS = chat.sendMessages, oldW = chat.slow;
    if (slow != null) chat.slow = slow;
    if (editInfo != null) chat.editInfo = editInfo;
    if (sendMessages != null) chat.sendMessages = sendMessages;
    _s.changed();
    try {
      await Api.instance.request('PATCH', '/v1/groups/${chat.groupId}/settings', {
        if (editInfo != null) 'editInfo': editInfo,
        if (sendMessages != null) 'sendMessages': sendMessages,
        if (slow != null) 'slow': slow,
      });
    } catch (e) {
      chat.editInfo = oldE;
      chat.sendMessages = oldS;
      chat.slow = oldW;
      _s.changed();
      rethrow;
    }
  }

  /// Can I change this group's name / icon / description / pins?
  bool canEditGroup(Chat chat) => !chat.left && (chat.editInfo == 'all' || chat.admins.contains(_uid));
  /// Slow mode: when I may send here again. Null: now.
  DateTime? slowUntil(Chat chat) {
    if (chat.slow <= 0 || !chat.isRealGroup || chat.admins.contains(_uid)) return null;
    for (final m in chat.messages.reversed) {
      if (!m.fromMe || m.kind == MsgKind.system || m.kind == MsgKind.call || m.media?['sched'] != null || m.error != null) continue;
      final at = m.time.add(Duration(seconds: chat.slow));
      return at.isAfter(DateTime.now()) ? at : null;
    }
    return null;
  }

  bool canSendInGroup(Chat chat) => !chat.left && (chat.sendMessages == 'all' || chat.admins.contains(_uid));

  /// Pin / unpin a message for everyone in the chat.
  Future<void> pin(Chat chat, Message? m) async {
    final old = chat.pinnedId;
    chat.pinnedId = m?.id;
    _s.changed();
    await _tell(chat, m == null ? {'unpin': old ?? ''} : {'pin': m.id});
  }

  Future<void> _syncGroupPhoto(Chat chat, int ver) async {
    try {
      final d = await Api.instance.request('GET', '/v1/groups/${chat.groupId}/photo');
      final v = (d['ver'] as int?) ?? 1;
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/photos');
      await dir.create(recursive: true);
      final f = File('${dir.path}/g_${chat.groupId}_$v.jpg');
      await f.writeAsBytes(base64Decode(d['photo'] as String), flush: true);
      final old = chat.photo;
      chat.photo = f.path;
      chat.photoVer = v;
      _s.changed();
      if (old != null && old != f.path) {
        try {
          await File(old).delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> leaveGroup(Chat chat) async {
    await Api.instance.request('DELETE', '/v1/groups/${chat.groupId}/members/$_uid');
    chat.left = true;
    _s.changed();
  }

  // ------------------------------------------------------------------ media
  /// Sends a photo / voice note / document. The file is encrypted on this
  /// phone with a fresh key; the key goes inside the E2E message.
  void sendMedia(Chat chat,
      {required String path,
      required MsgKind kind,
      String caption = '',
      String? name,
      int seconds = 0,
      bool once = false,
      bool forwarded = false,
      Map<String, dynamic>? extra}) {
    final fileName = name ?? path.split('/').last;
    final m = Message(
      id: _newId(),
      text: caption,
      fromMe: true,
      time: DateTime.now(),
      status: MsgStatus.sending,
      kind: kind,
      voiceSeconds: seconds,
      mediaPath: path,
      media: {
        'type': switch (kind) { MsgKind.image => 'image', MsgKind.voice => 'voice', MsgKind.video => 'video', _ => 'doc' },
        'name': fileName,
        'mime': MediaFiles.mime(fileName),
        if (seconds > 0) 'dur': seconds,
        if (once) 'once': true,
        if (forwarded) 'fw': true,
        ...?extra,
      },
      expiresAt: chat.disappear > 0 ? DateTime.now().add(Duration(seconds: chat.disappear)) : null,
    )..topic = _topicFor(chat, null);
    chat.messages.add(m);
    if (chat.archived) chat.archived = false;
    _s.changed();
    unawaited(_deliver(chat, m));
  }

  /// Uploads the photo of a channel post; its details, for the followers to open it, end up in [m].
  Future<void> uploadForChannel(Message m) => _uploadMedia(m);

  // ------------------------------------------------------------------ cancel / resume file transfers
  final Set<String> _cancel = {};

  /// ✕ on a file that's sending or downloading.
  void cancelTransfer(Message m) {
    if (!m.busy) return;
    _cancel.add(m.id);
    m.stopped = true;
    if (m.resumable) m.have = m.progress;
    if (m.fromMe && m.media?['id'] == null) (m.media ??= {})['paused'] = true;
    _s.changed();
  }

  /// ↑ on a file whose sending was cancelled: send it again.
  void resumeUpload(Message m) {
    m.media?.remove('paused');
    _cancel.remove(m.id);
    for (final c in _s.chats) {
      if (c.messages.contains(m)) {
        unawaited(_deliver(c, m));
        break;
      }
    }
    _s.changed();
  }

  // ---- the same big file again: it is on the server already, so it goes at once
  static const _reuse = Duration(days: 20); // the server keeps files 30 days; leave them time to download it

  static Future<String> _fingerprint(String path) => Isolate.run(() async => (await sha256.bind(File(path).openRead()).first).toString());

  Future<List<Map<String, dynamic>>> _sentFiles() async {
    final p = await SharedPreferences.getInstance();
    final oldest = DateTime.now().subtract(_reuse).millisecondsSinceEpoch;
    return [for (final x in p.getStringList('sent_files_$_uid') ?? const <String>[]) jsonDecode(x) as Map<String, dynamic>]..removeWhere((x) => (x['at'] as int) < oldest);
  }

  Future<Map<String, dynamic>?> _sentBefore(File f) async {
    try {
      final size = await f.length();
      final same = [for (final x in await _sentFiles()) if ((x['md'] as Map)['size'] == size) x];
      if (same.isEmpty) return null;
      final print = await _fingerprint(f.path);
      final x = same.where((x) => x['h'] == print).firstOrNull;
      if (x == null) return null;
      final md = (x['md'] as Map).cast<String, dynamic>();
      await Api.instance.getRange(md['id'] as String, 0, 1); // still there? (deleted for everyone, perhaps)
      return md;
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberSent(File f, Map<String, dynamic> md) async {
    try {
      final print = await _fingerprint(f.path);
      final list = (await _sentFiles())
        ..removeWhere((x) => x['h'] == print)
        ..add({'h': print, 'md': md, 'at': DateTime.now().millisecondsSinceEpoch});
      final p = await SharedPreferences.getInstance();
      await p.setStringList('sent_files_$_uid', [for (final x in list.length > 50 ? list.sublist(list.length - 50) : list) jsonEncode(x)]);
    } catch (_) {}
  }

  Future<void> _uploadMedia(Message m) async {
    m.busy = true;
    _s.changed();
    try {
      final file = File(m.mediaPath!);
      final big = m.big = await file.length() > BigFiles.threshold;
      if (m.kind == MsgKind.image && m.media!['once'] != true && m.media!['stk'] != true) {
        final t = await MediaFiles.thumb(file.path);
        if (t != null) {
          m.media!['thumb'] = t.$1;
          m.media!['w'] = t.$2;
          m.media!['h'] = t.$3;
        }
      }
      m.progress = big ? m.have ?? 0 : 0;
      if (big) {
        // Up to 2 GB: encrypted and sent in pieces, never all in memory.
        final before = await _sentBefore(file);
        if (before != null) {
          m.media!.addAll(before);
        } else {
          final prefs = await SharedPreferences.getInstance();
          final k = 'upload_${m.id}';
          final old = prefs.getString(k);
          final r = await BigFiles.upload(
            file.path,
            onProgress: (p) => m.progress = p,
            cancelled: () => _cancel.contains(m.id),
            saved: old == null ? null : jsonDecode(old) as Map<String, dynamic>,
            keep: (s) => unawaited(s == null ? prefs.remove(k) : prefs.setString(k, jsonEncode(s))),
          );
          m.media!.addAll(r);
          unawaited(_rememberSent(file, r));
        }
        m.have = null;
      } else {
        final small = m.kind == MsgKind.image && m.media!['stk'] != true && m.media!['gif'] != true ? await MediaFiles.webp(file.path) : null;
        if (small != null) {
          final name = '${m.media!['name'] ?? 'photo'}';
          final dot = name.lastIndexOf('.');
          m.media!['name'] = '${dot > 0 ? name.substring(0, dot) : name}.webp';
          m.media!['mime'] = 'image/webp';
        }
        final bytes = small ?? await file.readAsBytes();
        final (key, blob) = await E2E.lockInBackground(bytes);
        final id = await Api.instance.upload(blob, onProgress: (p) => m.progress = p, cancelled: () => _cancel.contains(m.id));
        m.media!['id'] = id;
        m.media!['k'] = base64Encode(key);
        m.media!['size'] = bytes.length;
      }
    } finally {
      m.busy = false;
      m.progress = null;
      _cancel.remove(m.id);
      _s.changed();
    }
  }

  Future<void> _autoDownload(Message m) async {
    final md = m.media!;
    final size = (md['size'] as int?) ?? 0;
    if (md['stk'] == true) {
      final own = StickerPacks.known(md['bs']);
      if (own != null) {
        // It came with the app. A file of it, for saving, forwarding and the chat bubble.
        try {
          m.mediaPath = await StickerPacks.instance.fileOf(Stk('a:$own', ''));
          _s.changed();
        } catch (_) {}
        return;
      }
      await downloadMedia(m);
      return;
    }
    final rule = switch (m.kind) {
      MsgKind.image => _s.autoPhotos,
      MsgKind.voice => md['audio'] == true ? _s.autoDocs : _s.autoAudio,
      MsgKind.video => _s.autoVideos,
      MsgKind.doc => _s.autoDocs,
      _ => 0,
    };
    if (rule == 0 || size > 100 * 1024 * 1024) return;
    if (rule == 1) {
      try {
        final c = await Connectivity().checkConnectivity();
        if (!c.contains(ConnectivityResult.wifi) && !c.contains(ConnectivityResult.ethernet)) return;
      } catch (_) {
        return;
      }
    }
    await downloadMedia(m);
  }

  /// A received file on this phone. Bigger ones wait for their turn, see [Downloads].
  Future<String?> downloadMedia(Message m) async {
    if (m.mediaPath != null && File(m.mediaPath!).existsSync()) return m.mediaPath;
    final size = (m.media?['size'] as num?)?.toInt() ?? 0;
    if (m.fromMe || m.media?['id'] == null || m.media?['once'] == true || size < Downloads.small || !_s.chats.any((c) => c.messages.contains(m))) return fetchMedia(m);
    return Downloads.instance.add(m);
  }

  /// What had arrived of [m] is no longer wanted.
  Future<void> forgetHalf(Message m) async {
    m.have = null;
    m.stopped = false;
    _s.changed();
    if (!safeId(m.id)) return;
    final ext = MediaFiles.ext('${m.media?['name'] ?? 'file'}');
    try {
      await BigFiles.forget(await MediaFiles.partial(), '${m.id}${ext.isEmpty ? '' : '.$ext'}');
    } catch (_) {}
  }

  /// Downloads + decrypts a received file to this phone, now.
  Future<String?> fetchMedia(Message m) async {
    final md = m.media;
    if (m.mediaPath != null && File(m.mediaPath!).existsSync()) return m.mediaPath;
    if (md == null || md['id'] == null || m.busy || !safeId(m.id)) return null;
    _cancel.remove(m.id);
    m.stopped = false;
    m.busy = true;
    _s.changed();
    try {
      m.progress = m.have ?? 0;
      final name = (md['name'] as String?) ?? 'file';
      final ext = MediaFiles.ext(name);
      final f = File('${(await MediaFiles.dir()).path}/${m.id}${ext.isEmpty ? '' : '.$ext'}');
      if (md['cv'] == 2) {
        var noted = 0.0;
        await BigFiles.download(md, f, await MediaFiles.partial(), onProgress: (p) {
          m.progress = p;
          // Known after a restart too, should Android stop us on the way.
          if (p - noted < 0.05) return;
          m.have = noted = p;
          _scheduleSave();
        }, cancelled: () => _cancel.contains(m.id));
        m.have = null;
      } else {
        final blob = await Api.instance.download(md['id'] as String, onProgress: (p) => m.progress = p, cancelled: () => _cancel.contains(m.id));
        final clear = await E2E.unlockInBackground(blob, base64Decode(md['k'] as String));
        await f.writeAsBytes(clear, flush: true);
      }
      m.mediaPath = f.path;
      return f.path;
    } catch (_) {
      // Paused, or the connection is gone: what is here stays, and the next tap goes on from it.
      m.have = md['cv'] == 2 ? m.progress : null;
      return null;
    } finally {
      m.busy = false;
      m.progress = null;
      _cancel.remove(m.id);
      _s.changed();
    }
  }

  /// Forward a text message (shows "Forwarded").
  void forwardText(Chat chat, String text) {
    if (!chat.isReal) {
      AppState.instance.send(chat, text);
      return;
    }
    final m = Message(
      id: _newId(),
      text: text,
      fromMe: true,
      time: DateTime.now(),
      status: MsgStatus.sending,
      media: {'type': 'text', 'fw': true},
      expiresAt: chat.disappear > 0 ? DateTime.now().add(Duration(seconds: chat.disappear)) : null,
    )..topic = _topicFor(chat, null);
    chat.messages.add(m);
    _s.changed();
    unawaited(_deliver(chat, m));
  }

  /// Called with every letter the user types. They stop seeing "typing…" 1.5 seconds after the last one.
  void typing(Chat chat) {
    if (!chat.isReal || chat.left || chat.isNotes || chat.isBroadcast) return;
    if (_typingIn != chat) stopTyping();
    _typingIdle?.cancel();
    _typingIdle = Timer(typingPause, stopTyping);
    final now = DateTime.now();
    if (_typingIn == chat && now.difference(_lastTypingSent).inSeconds < 4) return;
    _typingIn = chat;
    _lastTypingSent = now;
    _tellTyping(chat, true);
  }

  static const typingPause = Duration(milliseconds: 1500);

  /// Sent, erased, left the chat, or just a pause.
  void stopTyping() {
    _typingIdle?.cancel();
    final chat = _typingIn;
    _typingIn = null;
    if (chat != null) _tellTyping(chat, false);
  }

  /// One after another, so that a stop never overtakes its start.
  void _tellTyping(Chat chat, bool on) {
    _typingLine = _typingLine.then((_) async {
      if (_uid == null) return;
      try {
        await (chat.groupId != null
                ? Api.instance.request('POST', '/v1/groups/${chat.groupId}/typing', {'typing': on})
                : Api.instance.request('POST', '/v1/typing', {'to': chat.peerId, 'typing': on}))
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    });
  }

  // ------------------------------------------------------------------ open chat
  void openChat(Chat chat) {
    if (!chat.isReal || chat.isNotes || chat.isBroadcast) return;
    unawaited(Notifier.instance.clear(chat.groupId ?? chat.peerId!));
    if (chat.openTopic == null) chat.unread = chat.branchUnread;
    markRead(chat);
    if (chat.groupId != null) {
      unawaited(_groupChat(chat.groupId!, refresh: true).then((_) => _s.changed()));
      return;
    }
    unawaited(_refresh(chat));
    _presenceTimer?.cancel();
    // Re-subscribe every minute; changes themselves arrive instantly over the socket.
    _presenceTimer = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_presence(chat)));
  }

  void closeChat(Chat chat) {
    stopTyping();
    if (chat.openTopic == null) {
      for (final t in chat.topics) {
        if (t.from == null) t.unread = 0;
      }
    }
    chat.openTopic = null;
    _presenceTimer?.cancel();
  }

  void markRead(Chat chat) {
    if (!_s.readReceipts || chat.isBroadcast || chat.isNotes || chat.request) return;
    final unread = [for (final m in chat.messages) if (!m.fromMe && !m.readSent && (chat.openTopic == null ? !chat.inBranch(m) : m.topic == chat.openTopic) && m.kind != MsgKind.system && m.kind != MsgKind.call) m];
    if (unread.isEmpty) return;
    for (final m in unread) {
      m.readSent = true;
    }
    _s.changed();
    if (chat.groupId != null) {
      final bySender = <String, List<String>>{};
      for (final m in unread) {
        if (m.from != null) bySender.putIfAbsent(m.from!, () => []).add(m.id);
      }
      bySender.forEach((to, ids) => unawaited(_receipt(to, ids, 'read', group: chat.groupId)));
    } else {
      unawaited(_receipt(chat.peerId!, [for (final m in unread) m.id], 'read'));
    }
  }

  Future<void> _refresh(Chat chat) async {
    await _presence(chat);
    try {
      final p = await _peer(chat.peerId!, refresh: true);
      chat.about = p.about;
      _s.changed();
    } catch (_) {}
  }

  Future<void> _presence(Chat chat) async {
    try {
      final d = await Api.instance.request('POST', '/v1/users/${chat.peerId}/presence');
      chat.presence = _presenceText(d);
      chat.hidesOnline = d['hidden'] == true;
      _s.changed();
    } catch (_) {}
  }

  static String _ago(DateTime t) {
    final now = DateTime.now();
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final time = '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    if (day == today) return 'today at $time';
    if (today.difference(day).inDays == 1) return 'yesterday at $time';
    return '${t.day}/${t.month} at $time';
  }
}
