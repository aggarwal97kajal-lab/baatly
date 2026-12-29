import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'app_state.dart';
import 'contacts.dart';
import 'e2e.dart';
import 'messenger.dart';
import 'models.dart';
import 'status_service.dart';
import '../theme/palettes.dart';

/// One computer that is linked: a browser, or the desktop app.
class LinkedComputer {
  /// Its login on the server. Empty: linked before there could be two.
  final String id;
  final String device;
  final bool desktop;
  final List<int> key;
  /// Pieces of history sent, of how many, and up to when.
  int next, total;
  final int until;
  LinkedComputer(this.id, this.device, this.desktop, this.key, {this.next = 0, this.total = 0, required this.until});

  bool get done => total > 0 && next >= total;
  double? get syncing => next > 0 && next < total ? next / total : null;

  Map<String, dynamic> toJson() => {'id': id, 'd': device, if (desktop) 'w': 1, 'k': base64Encode(key), 'n': next, 'of': total, 'at': until};
  static LinkedComputer fromJson(Map<String, dynamic> j) => LinkedComputer(j['id'] as String? ?? '', j['d'] as String? ?? '', j['w'] == 1, base64Decode(j['k'] as String),
      next: (j['n'] as num?)?.toInt() ?? 0, total: (j['of'] as num?)?.toInt() ?? 0, until: (j['at'] as num?)?.toInt() ?? 0);
}

/// BAATLY Web, this phone's side: hands the browser what it needs to be me, brings it the chats
/// that are here, and tells it what I do on the phone from then on. The server only ever sees
/// encrypted boxes.
class WebLink extends ChangeNotifier {
  WebLink._();
  static final instance = WebLink._();

  static const site = 'web.baatly.workers.dev';
  /// How much older history the browser gets. The rest is on the phone.
  static const maxHistory = 15000, perChunk = 500, first = 30;

  final computers = <LinkedComputer>[];
  bool get linked => computers.isNotEmpty;
  /// The one linked last.
  String get device => computers.isEmpty ? '' : computers.last.device;
  /// 0..1 while older messages are on their way to that computer, null when nothing is.
  double? syncing(String id) => (computers.where((c) => c.id == id).firstOrNull ?? (computers.length == 1 && computers.first.id.isEmpty ? computers.first : null))?.syncing;

  String? _of;
  String _k(String what) => 'web_${what}_$_of';

  static final _x = X25519();
  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  static List<int> _unb64(String s) => base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

  Future<void> start(String uid) async {
    if (_of != uid) {
      _of = uid;
      _storySig = '';
      computers.clear();
      _metas.clear();
      _unreadWas.clear();
      _idsWas.clear();
      _late.clear();
    }
    final p = await SharedPreferences.getInstance();
    if (_of != uid || linked) return unawaited(_goOn());
    final raw = p.getString(_k('link'));
    if (raw == null) return;
    try {
      final j = jsonDecode(raw);
      computers.addAll([for (final x in (j is List ? j : [j])) LinkedComputer.fromJson((x as Map).cast<String, dynamic>())]);
    } catch (_) {
      return;
    }
    _listen();
    notifyListeners();
    unawaited(_goOn());
  }

  void stop() {
    AppState.instance.removeListener(_soon);
    _of = null;
    computers.clear();
    notifyListeners();
  }

  Future<void> _save() async {
    if (_of == null) return;
    final p = await SharedPreferences.getInstance();
    if (!linked) {
      await p.remove(_k('link'));
    } else {
      await p.setString(_k('link'), jsonEncode([for (final c in computers) c.toJson()]));
    }
  }

  // ------------------------------------------------------------------ linking
  /// What the code on the computer says: (link id, its one-time key). Null: some other code.
  static (String, String)? parseQr(String? raw) {
    final m = RegExp(r'^baatly-web:1:([\w-]{8,40}):([\w-]{43})$').firstMatch(raw ?? '');
    return m == null ? null : (m[1]!, m[2]!);
  }

  /// Shared by both sides and nobody else: the box can only be opened by the browser with [pub].
  @visibleForTesting
  static Future<SecretKey> boxKey(KeyPair mine, List<int> theirs, List<int> eph, List<int> pub) async {
    final dh = await _x.sharedSecretKey(keyPair: mine, remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519));
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(secretKey: SecretKey(await dh.extractBytes()), nonce: [...eph, ...pub], info: utf8.encode('baatly-web-v1'));
  }

  /// Proves that [pub] belongs to the browser that shows [code].
  @visibleForTesting
  static Future<String> tagOf(String code, String pub) async {
    final k = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 200000, bits: 256).deriveKey(secretKey: SecretKey(utf8.encode(code)), nonce: utf8.encode('baatly-web:$pub'));
    final mac = await Hmac.sha256().calculateMac(utf8.encode(pub), secretKey: k);
    return _b64(mac.bytes);
  }

  Completer<void>? _claimed;

  /// Links the browser. Done when it has really logged in.
  Future<void> approve(String id, String pub) async {
    final uid = _of, seed = uid == null ? null : await E2E.instance.exportSeed(uid);
    if (uid == null || seed == null) throw ApiException(-1, 'NOT_READY', 'Open your chats once, then try again.');
    final r = Random.secure();
    final key = List<int>.generate(32, (_) => r.nextInt(256));
    final eph = await _x.newKeyPair();
    final ephPub = (await eph.extractPublicKey()).bytes, to = _unb64(pub);
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode({'v': 1, 'uid': uid, 'seed': seed, 'sk': base64Encode(key), 'name': AppState.instance.name})),
      secretKey: await boxKey(eph, to, ephPub, to),
    );
    final claimed = _claimed = Completer<void>();
    final d = await Api.instance.request('POST', '/v1/web/approve', {'id': id, 'eph': _b64(ephPub), 'box': _b64([...box.nonce, ...box.cipherText, ...box.mac.bytes])});
    _pending = (key, '${d['device'] ?? ''}');
    await claimed.future.timeout(const Duration(seconds: 40), onTimeout: () => throw ApiException(-1, 'NO_BROWSER', "Your computer didn't answer. Check its internet and try again."));
  }

  (List<int>, String)? _pending;

  /// The browser is in: it gets the chats now.
  void onLinked(Map<String, dynamic> ev) {
    final p = _pending;
    if (p == null) return;
    _pending = null;
    _look(); // what the other one doesn't know yet
    final desktop = ev['spot'] == 'desktop';
    // It takes the place of the one before it of the same kind.
    _storySig = '';
    computers
      ..removeWhere((c) => c.desktop == desktop)
      ..add(LinkedComputer(ev['session'] as String? ?? '', p.$2, desktop, p.$1, until: DateTime.now().millisecondsSinceEpoch));
    if (computers.length == 1) {
      _metas.clear();
      _unreadWas.clear();
      _idsWas.clear();
      _late.clear();
    }
    _listen();
    unawaited(_save());
    notifyListeners();
    if (_claimed?.isCompleted == false) _claimed!.complete();
    unawaited(_goOn());
  }

  /// [id]: that computer. Without: all of them.
  void onGone([String? id]) {
    final n = computers.length;
    if (id == null) {
      computers.clear();
    } else {
      computers.removeWhere((c) => c.id == id || (c.id.isEmpty && n == 1));
    }
    if (computers.length == n) return;
    if (!linked) AppState.instance.removeListener(_soon);
    unawaited(_save());
    notifyListeners();
  }

  /// Linking by number: finds the browser that shows [code].
  Future<void> byCode(String code) async {
    final d = await Api.instance.request('GET', '/v1/web/links');
    for (final x in (d['links'] as List? ?? [])) {
      final l = (x as Map).cast<String, dynamic>();
      final pub = '${l['pub']}';
      if (await tagOf(code, pub) == l['tag']) return approve('${l['id']}', pub);
    }
    throw ApiException(-1, 'WRONG_CODE', "That code isn't right, or it is too old. Check your computer.");
  }

  // ------------------------------------------------------------------ history
  static const _mdHere = {...Messenger.localKeys, 'wo'};

  /// Not for the browser: chats behind a lock, and those that leave nothing behind.
  static bool hidden(Chat c) => c.locked || c.vanishKeep != null || c.request;
  /// Sharing is stopped: a computer can't promise that, so its messages stay on the phone.
  static bool _closed(Chat c) => hidden(c) || c.noShare;
  static bool _goes(Chat c) => c.isReal && !c.isBroadcast && !c.leaving;

  static Map<String, dynamic>? wire(Message m) {
    if (m.leaving || m.media?['un'] != null || m.media?['sched'] != null || m.status == MsgStatus.sending && m.fromMe) return null;
    final j = m.toJson()..removeWhere((k, _) => const {'mp', 'er', 'hv', 'rs', 'ra', 'db'}.contains(k));
    if (m.media != null) {
      // Seen once, on the phone.
      j['md'] = m.media!['once'] == true ? {'type': m.media!['type'], 'once': true} : ({...m.media!}..removeWhere((k, _) => _mdHere.contains(k)));
    }
    return j;
  }

  static Map<String, dynamic> meta(Chat c) {
    if (hidden(c)) return {'id': c.id, 'hide': 1, if (c.peerId != null) 'peer': c.peerId, if (c.groupId != null) 'gid': c.groupId};
    final j = c.toJson();
    return {
      for (final k in const ['id', 'name', 'initials', 'color', 'about', 'peer', 'gid', 'group', 'mem', 'adm', 'left', 'pv', 'sm', 'pin', 'pinned', 'archived', 'dis', 'mute', 'tps', 'fav', 'ns1', 'ns2', 'ls', 'tp', 'un', 'phone', 'desc', 'ei'])
        if (j[k] != null) k: j[k],
      if (Messenger.instance.isBlocked(c.peerId)) 'blk': 1,
    };
  }

  bool _busy = false;

  /// Everything as it was when the browser was linked: first every chat with its newest messages, then
  /// the older ones, newest first. Stopped on the way (BAATLY closed), it goes on from there.
  Future<void> _goOn() async {
    final to = computers.reversed.where((c) => !c.done).firstOrNull; // the newest first: someone is waiting there
    if (_busy || to == null) return;
    _busy = true;
    final uid = _of;
    var again = false;
    bool here() => _of == uid && computers.contains(to);
    try {
      final chats = [for (final c in AppState.instance.chats) if (_goes(c)) c]..sort((a, b) => b.sortTime.compareTo(a.sortTime));
      final open = [for (final c in chats) if (!_closed(c)) c];
      final older = <(Chat, Message)>[];
      final newest = <Chat, List<Message>>{};
      for (final c in open) {
        final l = [for (final m in c.messages) if (m.time.millisecondsSinceEpoch <= to.until) m];
        final cut = max(0, l.length - first);
        newest[c] = l.sublist(cut);
        older.addAll([for (final m in l.take(cut)) (c, m)]);
      }
      older.sort((a, b) => b.$2.time.compareTo(a.$2.time));
      if (older.length > maxHistory) older.removeRange(maxHistory, older.length);
      to.total = 1 + (older.length + perChunk - 1) ~/ perChunk;
      while (here() && to.next < to.total) {
        final Map<String, dynamic> piece;
        if (to.next == 0) {
          if (computers.length > 1) _look(); // the other computer first
          piece = {
            'v': 1,
            'me': {'id': uid, 'name': AppState.instance.name},
            'rr': AppState.instance.readReceipts,
            'chats': [for (final c in chats) {...meta(c), if (!hidden(c)) 'unread': c.unread, if (!_closed(c)) 'msgs': [for (final m in newest[c]!) ?wire(m)]}],
            'people': Messenger.instance.peopleForWeb(),
          };
          for (final c in chats) {
            _metas[c.id] = jsonEncode(meta(c));
            _unreadWas[c.id] = c.unread;
            _idsWas[c.id] = {for (final m in c.messages) m.id};
          }
        } else {
          final by = <String, List<Map<String, dynamic>>>{};
          for (final (c, m) in older.skip((to.next - 1) * perChunk).take(perChunk)) {
            final w = wire(m);
            if (w != null) by.putIfAbsent(c.id, () => []).add(w);
          }
          piece = {'m': by};
        }
        final blob = await E2E.lockWith(await compute(_pack, piece), to.key);
        final web = await Api.instance.putBytes('/v1/web/sync/${to.next}?of=${to.total}${to.id.isEmpty ? '' : '&to=${to.id}'}', blob);
        if (web['web'] != true) {
          onGone(to.id);
          break;
        }
        to.next++;
        await _save();
        notifyListeners();
      }
      again = true;
    } catch (_) {
      // Offline: goes on when there is a connection again.
    } finally {
      _busy = false;
    }
    // Another computer, or this one was linked anew meanwhile.
    if (again && _of == uid && computers.any((c) => !c.done)) unawaited(_goOn());
  }

  static List<int> _pack(Map<String, dynamic> j) => gzip.encode(utf8.encode(jsonEncode(j)));

  // ------------------------------------------------------------------ what I do here
  final _late = <Map<String, dynamic>>[];
  bool _telling = false;

  void _tell(Map<String, dynamic> what) {
    if (!linked) return;
    _late.add(what);
    if (_late.length > 500) _late.removeAt(0);
    unawaited(_flush());
  }

  Future<void> _flush() async {
    if (_telling) return;
    _telling = true;
    try {
      while (linked && _late.isNotEmpty) {
        final x = _late.first;
        final body = await E2E.instance.seal(x, E2E.instance.publicKey);
        // Too big for a note (a photo's preview, mostly): it still shows in the chat, without it.
        final d = body.length > 120000 ? null : await Api.instance.request('POST', '/v1/self', {'body': body});
        if (d != null && d['web'] == false) return onGone();
        _late.remove(x);
      }
    } catch (_) {
      // Offline: with the next one, or when the connection is back.
    } finally {
      _telling = false;
    }
  }

  /// What the server says is still logged in: anything else ended while this phone wasn't looking.
  void only(Set<String> ids) {
    if (ids.isEmpty) return onGone();
    for (final c in [...computers]) {
      if (c.id.isNotEmpty && !ids.contains(c.id)) onGone(c.id);
    }
  }

  /// The connection is back.
  void online() {
    if (!linked) return;
    unawaited(_flush());
    unawaited(_goOn());
    unawaited(_savePeople());
  }

  /// I sent something from this phone ([silent]: an edit, a reaction, a delete…).
  void sent(Chat c, String id, Map<String, dynamic> payload, {bool silent = false}) {
    // Where I am right now changes every few seconds, and is on the phone.
    if (!linked || !_goes(c) || _closed(c) || payload.containsKey('live') || payload.containsKey('nsh') || payload.containsKey('vz')) return;
    final md = payload['md'];
    if (md is Map && md['once'] == true) {
      payload = {...payload, 'md': {'type': md['type'], 'once': true}};
    }
    _tell({'k': 'out', 'id': id, if (c.groupId != null) 'g': c.groupId else 'u': c.isNotes ? _of : c.peerId, 'p': payload, if (silent) 's': 1});
  }

  /// A star given or taken here.
  void starred(Message m) => _tell({'k': 'star', 'm': [m.id], 'on': m.starred});

  // ------------------------------------------------------------------ new contacts
  bool _savingPeople = false;

  /// People I added on a computer go into the phone book. Without the permission they wait until
  /// BAATLY is open here, so that Android can ask.
  Future<void> _savePeople([Map<String, dynamic>? one]) async {
    final p = await SharedPreferences.getInstance(), k = _k('people');
    if (one != null) await p.setStringList(k, [...?p.getStringList(k), jsonEncode(one)]);
    if (_savingPeople) return;
    _savingPeople = true;
    try {
      for (var l = p.getStringList(k) ?? const <String>[]; l.isNotEmpty; l = p.getStringList(k) ?? const []) {
        final x = (jsonDecode(l.first) as Map).cast<String, dynamic>();
        final ok = await ContactBook.instance.save('${x['name']}', '${x['phone']}', askFor: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
        if (ok == null) return _tell({'k': 'saved', 'n': x['name'], 'wait': 1});
        await p.setStringList(k, (p.getStringList(k) ?? const []).skip(1).toList());
        _tell({'k': 'saved', 'n': x['name'], 'ok': ok});
      }
    } finally {
      _savingPeople = false;
    }
  }

  /// What I did with a chat, or in the settings, on a computer. Nothing here asks again: it did there.
  Future<void> does(Map<String, dynamic> x) async {
    final s = AppState.instance, ms = Messenger.instance, v = x['v'];
    switch (x['a']) {
      case 'me':
        if (v is! Map) return;
        s.toggle(() {
          final n = '${v['name'] ?? ''}'.trim();
          if (n.isNotEmpty) s.name = n;
          if (v['about'] is String) s.about = v['about'] as String;
        });
      case 'rr':
        s.toggle(() => s.readReceipts = v == true);
      case 'priv':
        if (v is Map) s.applyPrivacyJson({...s.privacyJson(), ...v.cast<String, dynamic>()});
      case 'contact':
        if (v is! Map) return;
        final n = '${v['name'] ?? ''}'.trim(), e = ContactBook.toE164('${v['phone'] ?? ''}');
        if (n.isNotEmpty && n.length <= 80 && e != null) unawaited(_savePeople({'name': n, 'phone': e}).then((_) {}, onError: (_) {}));
        return;
      case 'blk':
        final id = '${x['u'] ?? ''}';
        if (id.isNotEmpty) s.toggle(() => v == true ? ms.blockedIds.add(id) : ms.blockedIds.remove(id));
    }
    final c = s.chats.where((c) => c.id == x['c'] && c.isReal).firstOrNull;
    if (c == null) return;
    final ids = {for (final id in (x['m'] as List? ?? const [])) '$id'};
    switch (x['a']) {
      case 'mute':
        final t = (v as num?)?.toInt() ?? 0;
        s.muteChat(c, t == 0 ? null : t < 0 ? DateTime(9999) : DateTime.fromMillisecondsSinceEpoch(t));
      case 'fav':
        s.toggle(() => c.favourite = v == true);
      case 'top':
        s.toggle(() => c.pinned = v == true);
      case 'arch':
        s.toggle(() => c.archived = v == true);
      case 'lock':
        if (v == true) s.toggle(() => c.locked = true);
      case 'dis':
        final t = (v as num?)?.toInt() ?? 0;
        if (const {0, 86400, 604800, 7776000}.contains(t)) s.toggle(() => c.disappear = t);
      case 'theme':
        s.toggle(() => c.themePalette = v is int && v >= 0 && v < palettes.length ? v : null);
      case 'list':
        final n = '${x['n'] ?? ''}'.trim();
        if (n.isEmpty || n.length > 40) return;
        s.saveList(null, n, {for (final o in s.chats) if (o.id != c.id && o.lists.contains(n)) o.id, if (v == true) c.id});
      case 'unread':
        s.toggle(() => c.unread = max(1, c.unread));
      case 'star':
        s.toggle(() {
          for (final m in c.messages) {
            if (ids.contains(m.id)) m.starred = v == true;
          }
        });
      case 'rm':
        s.dissolve(c, [for (final m in c.messages) if (ids.contains(m.id)) m]);
      case 'clear':
        s.toggle(() => c.messages.clear());
      case 'del':
        if (!c.isRealGroup || c.left) s.deleteChat(c);
    }
    await ms.flushLocal();
  }

  final _metas = <String, String>{}, _unreadWas = <String, int>{}, _idsWas = <String, Set<String>>{};
  bool? _receipts;
  Timer? _timer;
  void _listen() {
    AppState.instance
      ..removeListener(_soon)
      ..addListener(_soon);
  }

  String _storySig = '';
  bool _asking = false;

  /// Who may see my stories, so that I can post from the computer: only to exactly these people.
  Future<void> _stories() async {
    final s = AppState.instance;
    final sig = jsonEncode([s.statusAudience, s.statusExcept.toList(), s.statusOnly.toList(), s.closeFriends.toList(), s.statusAllowSharing, s.hiddenStatus.toList(), Messenger.instance.blockedIds.length, ContactBook.instance.names.length, computers.length]);
    if (sig == _storySig || _asking) return;
    _asking = true;
    try {
      final ids = await StatusService.instance.audienceIds();
      if (ids == null) return;
      _storySig = sig;
      _tell({'k': 'aud', 'ids': ids.take(4000).toList(), 'share': s.statusAllowSharing, 'hid': s.hiddenStatus.toList()});
    } finally {
      _asking = false;
    }
  }

  void _soon() => _timer ??= Timer(const Duration(seconds: 1), _look);

  /// Something changed on the phone: what of it does the browser show?
  void _look() {
    _timer = null;
    if (computers.every((c) => c.next == 0)) return;
    unawaited(_stories());
    final news = <Map<String, dynamic>>[];
    for (final c in AppState.instance.chats) {
      if (!_goes(c)) continue;
      final m = meta(c), s = jsonEncode(m);
      if (_metas[c.id] != s) {
        _metas[c.id] = s;
        news.add(m);
      }
      final was = _unreadWas[c.id] ?? 0;
      _unreadWas[c.id] = c.unread;
      if (was > 0 && c.unread == 0 && !hidden(c)) _tell({'k': 'read', 'c': c.id});
      // Deleted for me, or the whole chat cleared: gone from the computer too.
      final before = _idsWas[c.id];
      if (before == null || before.length != c.messages.length) {
        final now = _idsWas[c.id] = {for (final m in c.messages) m.id};
        final out = before == null ? const <String>[] : [for (final id in before) if (!now.contains(id)) id];
        if (out.isNotEmpty && !_closed(c)) _tell({'k': 'rm', 'c': c.id, if (now.isEmpty) 'all': 1 else 'm': out.take(2000).toList()});
      }
    }
    final rr = AppState.instance.readReceipts;
    if (_receipts != null && _receipts != rr) _tell({'k': 'set', 'rr': rr});
    _receipts = rr;
    final here = {for (final c in AppState.instance.chats) c.id};
    final gone = [for (final id in _metas.keys) if (!here.contains(id)) id];
    for (final id in gone) {
      _metas.remove(id);
      _idsWas.remove(id);
      _unreadWas.remove(id);
    }
    if (news.isNotEmpty || gone.isNotEmpty) _tell({'k': 'chats', 'c': news, if (gone.isNotEmpty) 'gone': gone});
  }
}
