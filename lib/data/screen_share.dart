import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'api.dart';
import 'calls.dart';
import 'group_calls.dart';
import 'messenger.dart';
import 'models.dart';

/// Shows my screen to the other person in a chat, without a call. A "live" card
/// goes into the chat; they tap Watch and see the screen (picture only, phone
/// to phone and encrypted like calls). Nobody's phone rings.
class ScreenShare extends ChangeNotifier {
  ScreenShare._();
  static final instance = ScreenShare._();

  /// Nobody watching for this long: sharing stops by itself.
  static const idleLimit = Duration(minutes: 10);

  static Future<int> _signal(String to, String id, String action, [String? data]) async {
    final d = await Api.instance.request('POST', '/v1/share/signal', {'to': to, 'id': id, 'action': action, if (data != null) 'data': data});
    return (d['live'] as num?)?.toInt() ?? 0;
  }

  static void _tell(String to, String id, String action, [String? data]) => unawaited(_signal(to, id, action, data).then((_) {}, onError: (_) {}));

  static String _route(RTCIceCandidate c) => jsonEncode({'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});

  // ------------------------------------------------------------------ my screen
  Chat? _chat;
  Message? _card;
  MediaStream? _screen;
  _Link? _out;
  Timer? _idle;
  bool watched = false;
  bool _starting = false;

  bool get sharing => _screen != null;
  String get sharingWith => _chat?.name ?? '';
  bool isMine(Message m) => sharing && _card?.id == m.id;

  /// Starts sharing with [chat]. Returns what went wrong, or null (also when Android's own question was declined).
  Future<String?> start(Chat chat) async {
    if (_starting) return null;
    if (sharing) return 'You are already sharing your screen with $sharingWith';
    if (CallService.instance.current != null || GroupCallService.instance.current != null) return 'You are on a call. Use Share screen in the call instead.';
    _starting = true;
    try {
      if (!await Helper.requestCapturePermission()) return null;
      await CallService.instance.startShareService();
      final disp = await navigator.mediaDevices.getDisplayMedia({'video': true, 'audio': false});
      _screen = disp;
      _chat = chat;
      watched = false;
      // Android's own "stop sharing" also ends it.
      disp.getVideoTracks().first.onEnded = () => unawaited(stop());
      Messenger.instance.sendCard(chat, MsgKind.screen, {'type': 'screen'});
      _card = chat.messages.last;
      _waitForViewer();
      notifyListeners();
      return null;
    } catch (_) {
      await CallService.instance.endShareService();
      return "Couldn't start sharing your screen";
    } finally {
      _starting = false;
    }
  }

  void _waitForViewer() {
    _idle?.cancel();
    _idle = Timer(idleLimit, () => unawaited(stop()));
  }

  Future<void> stop() async {
    final chat = _chat, card = _card, screen = _screen;
    if (chat == null || card == null || screen == null) return;
    _screen = null;
    _chat = null;
    _card = null;
    watched = false;
    _idle?.cancel();
    notifyListeners();
    if (chat.peerId != null) _tell(chat.peerId!, card.id, 'end');
    unawaited(Messenger.instance.endScreen(chat, card));
    await _out?.close();
    _out = null;
    try {
      for (final t in screen.getTracks()) {
        await t.stop();
      }
      await screen.dispose();
    } catch (_) {}
    await CallService.instance.endShareService();
  }

  Future<void> _offer(String to, String id) async {
    final screen = _screen;
    if (screen == null) return;
    await _out?.close();
    final link = _out = _Link();
    try {
      final pc = link.pc = await createPeerConnection({'iceServers': await CallService.instance.iceServers(), 'sdpSemantics': 'unified-plan'});
      pc.onIceCandidate = (c) => _tell(to, id, 'ice', _route(c));
      pc.onConnectionState = (st) {
        if (_out != link) return;
        if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          watched = true;
          _idle?.cancel();
          notifyListeners();
        } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed || st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          _viewerGone();
        }
      };
      await pc.addTrack(screen.getVideoTracks().first, screen);
      final o = await pc.createOffer();
      await pc.setLocalDescription(o);
      await _signal(to, id, 'offer', jsonEncode({'sdp': o.sdp, 'type': o.type}));
    } catch (_) {
      if (_out == link) _viewerGone();
    }
  }

  void _viewerGone() {
    unawaited(_out?.close());
    _out = null;
    if (!sharing) return;
    watched = false;
    _waitForViewer();
    notifyListeners();
  }

  // ------------------------------------------------------------------ their screen
  Message? watching;
  String _from = '';
  String watchingName = '';
  RTCVideoRenderer? view;
  _Link? _in;
  Timer? _timeout;
  bool connected = false;
  /// Small floating window instead of the full page.
  bool mini = false;
  /// Set when it stopped or never started: shown on the page.
  String problem = '';
  bool _retried = false;

  Future<void> watch(Chat chat, Message m) async {
    final from = chat.peerId;
    if (from == null || watching?.id == m.id) return;
    await leave();
    watching = m;
    _from = from;
    watchingName = chat.name;
    problem = '';
    mini = false;
    _retried = false;
    notifyListeners();
    final r = RTCVideoRenderer();
    await r.initialize();
    if (watching?.id != m.id) {
      await r.dispose();
      return;
    }
    view = r;
    await _ask();
  }

  Future<void> _ask() async {
    final m = watching;
    if (m == null) return;
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 15), () => _fail("Couldn't connect to $watchingName's screen"));
    try {
      final live = await _signal(_from, m.id, 'want');
      if (live == 0 && watching?.id == m.id && !connected) _fail("$watchingName's phone can't be reached right now");
    } catch (_) {
      if (watching?.id == m.id) _fail('Check your internet and try again');
    }
  }

  void _fail(String why) {
    if (watching == null) return;
    if (mini) {
      unawaited(leave()); // the small window just goes away
      return;
    }
    _timeout?.cancel();
    problem = why;
    connected = false;
    mini = false;
    notifyListeners();
  }

  Future<void> _answer(String id, String data) async {
    await _in?.close();
    final link = _in = _Link();
    final to = _from;
    try {
      final pc = link.pc = await createPeerConnection({'iceServers': await CallService.instance.iceServers(), 'sdpSemantics': 'unified-plan'});
      pc.onIceCandidate = (c) => _tell(to, id, 'ice', _route(c));
      pc.onTrack = (e) {
        if (_in != link || e.streams.isEmpty) return;
        view?.srcObject = e.streams.first;
        notifyListeners();
      };
      pc.onConnectionState = (st) {
        if (_in != link) return;
        if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _timeout?.cancel();
          connected = true;
          _retried = false;
          problem = '';
          notifyListeners();
        } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          connected = false;
          if (_retried) {
            _fail('The connection was lost');
          } else {
            // Changed network, say: ask for a fresh connection once.
            _retried = true;
            notifyListeners();
            unawaited(_ask());
          }
        }
      };
      final o = jsonDecode(data) as Map<String, dynamic>;
      await pc.setRemoteDescription(RTCSessionDescription(o['sdp'] as String, o['type'] as String));
      await link.ready();
      final a = await pc.createAnswer();
      await pc.setLocalDescription(a);
      await _signal(to, id, 'answer', jsonEncode({'sdp': a.sdp, 'type': a.type}));
    } catch (_) {
      if (_in == link) _fail("Couldn't connect to $watchingName's screen");
    }
  }

  void setMini(bool on) {
    mini = on;
    notifyListeners();
  }

  /// Stop watching.
  Future<void> leave() async {
    final m = watching;
    if (m == null) return;
    watching = null;
    connected = false;
    mini = false;
    problem = '';
    _timeout?.cancel();
    final v = view;
    view = null;
    notifyListeners();
    _tell(_from, m.id, 'leave');
    await _in?.close();
    _in = null;
    try {
      v?.srcObject = null;
      await v?.dispose();
    } catch (_) {}
  }

  /// The card says it's over (also reaches phones that were off).
  void ended(String id) {
    if (watching?.id == id) _fail('$watchingName stopped sharing');
  }

  // ------------------------------------------------------------------ signals
  void onEvent(Map<String, dynamic> ev) {
    final id = ev['id'] as String? ?? '';
    final from = ev['from'] as String? ?? '';
    final action = ev['action'] as String?;
    final data = ev['data'] as String?;
    if (action == 'want') {
      if (sharing && _card?.id == id && _chat?.peerId == from) {
        unawaited(_offer(from, id));
      } else {
        _tell(from, id, 'end'); // an old card
      }
      return;
    }
    final mine = sharing && _card?.id == id && _chat?.peerId == from;
    final theirs = watching?.id == id && _from == from;
    if (!mine && !theirs) return;
    switch (action) {
      case 'offer' when theirs && data != null:
        unawaited(_answer(id, data));
      case 'answer' when mine && data != null:
        final link = _out;
        final d = jsonDecode(data) as Map<String, dynamic>;
        unawaited(link?.pc?.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, d['type'] as String)).then((_) => link.ready()).then((_) {}, onError: (_) {}));
      case 'ice' when data != null:
        final j = jsonDecode(data) as Map<String, dynamic>;
        unawaited((mine ? _out : _in)?.add(RTCIceCandidate(j['candidate'] as String?, j['sdpMid'] as String?, j['sdpMLineIndex'] as int?)));
      case 'leave' when mine:
        _viewerGone();
      case 'end' when theirs:
        Messenger.instance.screenEnded(id);
    }
  }
}

/// One connection; routes that arrive before the other side's details wait here.
class _Link {
  RTCPeerConnection? pc;
  bool _ready = false;
  final _early = <RTCIceCandidate>[];

  Future<void> add(RTCIceCandidate c) async {
    if (!_ready) {
      _early.add(c);
      return;
    }
    try {
      await pc?.addCandidate(c);
    } catch (_) {}
  }

  Future<void> ready() async {
    _ready = true;
    for (final c in _early.toList()) {
      await add(c);
    }
    _early.clear();
  }

  Future<void> close() async {
    final p = pc;
    pc = null;
    try {
      await p?.close();
    } catch (_) {}
  }
}
