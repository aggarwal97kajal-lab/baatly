import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'messenger.dart';
import 'models.dart';

/// A file on its way, or waiting for its turn.
class Download {
  final Message m;
  bool paused, wifiOnly, failed = false;
  /// Its place is wanted by a file that goes first: it goes on by itself afterwards.
  bool gaveWay = false;
  bool running = false;
  double speed = 0; // bytes a second
  double? _was;
  final _done = Completer<String?>();
  Download(this.m, {this.paused = false, this.wifiOnly = false});

  int get size => (m.media?['size'] as num?)?.toInt() ?? 0;
  double get part => m.progress ?? m.have ?? 0;
}

/// Bigger files download two at a time, in an order I can change. Small ones don't wait here.
class Downloads extends ChangeNotifier {
  Downloads._(this._fetch) : keep = true;
  static final instance = Downloads._((m) => Messenger.instance.fetchMedia(m));
  @visibleForTesting
  Downloads.test(this._fetch) : keep = false;

  final Future<String?> Function(Message) _fetch;
  final bool keep;

  static const lanes = 2, small = 4 * 1024 * 1024;

  final List<Download> list = [];
  /// Finished since BAATLY was opened.
  final List<Message> done = [];
  Download? _first;
  Download? get first => _first;
  bool wifi = true, online = true;
  String? _of;
  Timer? _tick;
  StreamSubscription<List<ConnectivityResult>>? _net;

  static bool _has(Message m) => m.mediaPath != null && File(m.mediaPath!).existsSync();
  Download? of(Message m) {
    for (final d in list) {
      if (d.m.id == m.id) return d;
    }
    return null;
  }

  /// Downloads [m] when its turn comes. The path, or null when it was paused or failed.
  Future<String?> add(Message m) {
    var d = of(m);
    if (d == null) {
      list.add(d = Download(m));
    } else if (d.paused || d.failed) {
      final fresh = Download(m, wifiOnly: d.wifiOnly);
      list[list.indexOf(d)] = fresh; // who asked before has had their answer
      if (_first == d) _first = fresh;
      d = fresh;
    }
    _go();
    return d._done.future;
  }

  void pause(Message m) {
    final d = of(m);
    if (d == null || d.paused) return;
    d.paused = true;
    d.gaveWay = false;
    if (_first == d) _first = null;
    if (d.running) {
      Messenger.instance.cancelTransfer(m);
    } else if (!d._done.isCompleted) {
      d._done.complete(null);
    }
    _go();
  }

  void resume(Message m) => unawaited(add(m));

  void pauseAll() {
    for (final d in list.toList()) {
      pause(d.m);
    }
  }

  void resumeAll() {
    for (final d in list.toList()) {
      if (d.paused || d.failed) resume(d.m);
    }
  }

  /// This one now; the others go on when it is here.
  void putFirst(Message m) {
    var d = of(m);
    if (d == null) return;
    if (d.paused || d.failed) {
      unawaited(add(m));
      d = of(m)!;
    }
    d.wifiOnly = d.wifiOnly && wifi;
    _first = d;
    list
      ..remove(d)
      ..insert(0, d);
    for (final x in list) {
      // What can't go on where it was is nearly here anyway: it finishes.
      if (x != d && x.running && x.m.resumable && !x.paused) {
        x.gaveWay = true;
        Messenger.instance.cancelTransfer(x.m);
      }
    }
    _go();
  }

  void setWifiOnly(Message m, bool on) {
    final d = of(m);
    if (d == null) return;
    d.wifiOnly = on;
    if (on && !wifi && d.running) {
      d.gaveWay = true;
      Messenger.instance.cancelTransfer(m);
    }
    _go();
  }

  /// Off the list, with what had arrived of it.
  void remove(Message m) {
    final d = of(m);
    if (d == null) return;
    final was = d.running;
    pause(m);
    list.remove(d);
    // Once it has really stopped: until then it is still writing.
    unawaited((was ? d._done.future : Future.value()).then((_) => Messenger.instance.forgetHalf(m)));
    _go();
  }

  /// Why a file isn't moving. Null: it is, or it is its turn any moment.
  String? why(Download d) {
    if (d.paused) return 'Paused';
    if (d.failed) return 'Stopped. Tap to try again';
    if (d.running) return null;
    if (!online) return 'Waiting for internet';
    if (d.wifiOnly && !wifi) return 'Waiting for Wi-Fi';
    final f = _first;
    if (f != null && f != d) return 'Waiting for ${f.m.media?['name'] ?? 'the first file'}';
    return 'Waiting';
  }

  String whyOf(Message m) {
    final d = of(m);
    return d == null ? 'Waiting' : why(d) ?? 'Waiting';
  }

  void _go() {
    if (_first != null && !list.contains(_first)) _first = null;
    final f = _first;
    // Its turn, unless it can't go on now anyway.
    final alone = f != null && !(f.wifiOnly && !wifi);
    var n = list.where((d) => d.running).length;
    for (final d in list) {
      final may = !d.running && !d.paused && !d.failed && online && !(d.wifiOnly && !wifi) && (!alone || d == f);
      if (may && (n < lanes || d == f)) {
        n++;
        unawaited(_run(d));
      }
      d.m.waiting = !d.running && !d.paused && !d.failed;
    }
    _tick ??= keep && list.any((d) => d.running) ? Timer.periodic(const Duration(seconds: 1), (_) => _measure()) : null;
    notifyListeners();
    if (keep) {
      AppState.instance.changed();
      unawaited(_save());
    }
  }

  Future<void> _run(Download d) async {
    d.running = true;
    d.gaveWay = false;
    d._was = null;
    String? path;
    // Paused and resumed at once: the old transfer has to let go of the file first.
    for (var i = 0; d.m.busy && i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    d.m.stopped = false;
    try {
      if (!d.paused && list.contains(d)) path = await _fetch(d.m);
    } catch (_) {}
    d.running = false;
    d.speed = 0;
    if (path != null) {
      list.remove(d);
      done.insert(0, d.m);
      if (_first == d) _first = null;
      if (!d._done.isCompleted) d._done.complete(path);
    } else if (d.gaveWay) {
      d.m.stopped = false; // goes on by itself
    } else if (list.contains(d)) {
      if (d.m.stopped) {
        d.paused = true;
      } else if (online) {
        d.failed = true;
      }
      if (d.paused || d.failed) {
        if (_first == d) _first = null;
        if (!d._done.isCompleted) d._done.complete(null);
      }
    } else if (!d._done.isCompleted) {
      d._done.complete(null); // taken off the list
    }
    _go();
  }

  /// Another account, or signed out.
  void stop() {
    final was = list.toList();
    _of = null; // what is saved stays as it is
    list.clear();
    done.clear();
    _first = null;
    _tick?.cancel();
    _tick = null;
    for (final d in was) {
      d.m.waiting = false;
      if (d.running) Messenger.instance.cancelTransfer(d.m);
    }
    notifyListeners();
  }

  void _measure() {
    var any = false;
    for (final d in list) {
      if (!d.running) continue;
      any = true;
      final p = d.m.progress ?? 0, was = d._was;
      d._was = p;
      if (was != null) d.speed = d.speed == 0 ? (p - was) * d.size : d.speed * 0.6 + (p - was) * d.size * 0.4;
    }
    if (!any) {
      _tick?.cancel();
      _tick = null;
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------ over a restart
  String get _key => 'downloads_${Messenger.instance.myId}';
  String _saved = '';

  Future<void> _save() async {
    final s = jsonEncode([for (final d in list) {'m': d.m.id, if (d.paused || d.failed) 'p': 1, if (d.wifiOnly) 'w': 1, if (d == _first) 'f': 1}]);
    if (s == _saved || _of == null) return;
    _saved = s;
    try {
      await (await SharedPreferences.getInstance()).setString(_key, s);
    } catch (_) {}
  }

  /// What was on its way when BAATLY was closed goes on.
  Future<void> restore() async {
    _net ??= Connectivity().onConnectivityChanged.listen(_network);
    try {
      _network(await Connectivity().checkConnectivity());
    } catch (_) {}
    final me = Messenger.instance.myId;
    if (me == null || _of == me) {
      _go();
      return;
    }
    list.clear();
    done.clear();
    _first = null;
    _of = me;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      final was = {for (final x in (raw == null ? const [] : jsonDecode(raw) as List)) (x as Map)['m'] as String: x};
      final by = <String, Message>{};
      for (final c in AppState.instance.chats) {
        for (final m in c.messages) {
          if (m.fromMe || m.deleted || m.media?['id'] == null || _has(m)) continue;
          if (was.containsKey(m.id) || m.have != null) by[m.id] = m;
        }
      }
      for (final id in {...was.keys, ...by.keys}) {
        final m = by[id], w = was[id];
        if (m == null || of(m) != null) continue;
        final d = Download(m, paused: w == null || w['p'] == 1, wifiOnly: w?['w'] == 1);
        list.add(d);
        if (w?['f'] == 1) _first = d;
      }
    } catch (_) {}
    _go();
  }

  void _network(List<ConnectivityResult> r) {
    final o = !r.contains(ConnectivityResult.none), w = r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);
    if (o == online && w == wifi) return;
    final back = o && !online;
    online = o;
    wifi = w;
    for (final d in list) {
      if (d.wifiOnly && !w && d.running && d.m.resumable) {
        d.gaveWay = true;
        Messenger.instance.cancelTransfer(d.m);
      }
      if (back) d.failed = false;
    }
    _go();
  }
}
