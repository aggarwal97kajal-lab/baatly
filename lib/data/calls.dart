import 'screen_service.dart';
import 'screen_share.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'dart:typed_data';
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../nav.dart';
import '../screens/call/call_screen.dart';
import 'api.dart';
import 'call_about.dart';
import 'call_keeper.dart';
import 'group_calls.dart';
import 'app_state.dart';
import 'messenger.dart';
import 'models.dart';
import 'notifier.dart';

enum CallState { calling, ringing, incoming, connecting, connected, ended }

/// One voice/video call. Media goes phone-to-phone (WebRTC, DTLS-SRTP).
class CallSession extends ChangeNotifier {
  /// Routes from the other side, kept until their answer is applied.
  final earlyRoutes = <RTCIceCandidate>[];
  bool remoteSet = false;

  final String id;
  final String peerId;
  final String peerName;
  final bool outgoing;
  bool video;
  CallState state;
  String endReason = '';
  String? remoteOffer;
  /// Why they call, or why I do.
  CallAbout? about;

  RTCPeerConnection? pc;
  MediaStream? local;
  final localView = RTCVideoRenderer();
  final remoteView = RTCVideoRenderer();
  bool muted = false;
  bool speaker = false;
  bool cameraOff = false;
  bool remoteVideo = false;
  DateTime? connectedAt;
  Timer? _ringTimer, _tick;
  bool screenOpen = false;
  /// Emoji on the way up: who sent it, which.
  final reactions = StreamController<(String, String)>.broadcast();
  final DateTime started = DateTime.now();
  /// Minimised to a bar (call keeps going while you use the app).
  bool minimised = false;
  /// Sharing my screen instead of the camera.
  bool sharing = false;
  /// Started from "Share screen" in a chat: the caller's screen comes on as soon as it connects.
  bool share = false;
  /// The other side's picture is their screen (shown whole, not cropped).
  bool remoteScreen = false;
  MediaStream? screen;
  /// Video call and I left BAATLY: no picture and no sound either way until I'm back.
  bool held = false;
  /// The same, on their phone.
  bool peerHeld = false;
  /// The connection broke at this moment and we are trying to get it back.
  DateTime? lost;
  Timer? _mend;
  int _offerNo = 0;

  /// There is a picture to stop: my camera or theirs is on.
  bool get hasPicture => (local?.getVideoTracks().isNotEmpty == true && !cameraOff) || remoteVideo;

  CallSession({required this.id, required this.peerId, required this.peerName, required this.outgoing, required this.video, required this.state});

  String get stateText => switch (state) {
        CallState.calling => 'Calling…',
        CallState.ringing => 'Ringing…',
        CallState.incoming => share ? 'Wants to show you their screen' : video ? 'Incoming video call' : 'Incoming voice call',
        CallState.connecting => 'Connecting…',
        CallState.connected => lost != null ? 'Reconnecting…' : held || peerHeld ? 'On hold' : _dur(),
        CallState.ended => endReason.isEmpty ? 'Call ended' : endReason,
      };

  String _dur() {
    final s = connectedAt == null ? 0 : DateTime.now().difference(connectedAt!).inSeconds;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void changed() => notifyListeners();
}

class CallService {
  CallService._();
  static final CallService instance = CallService._();

  CallSession? _current;
  CallSession? get current => _current;
  set current(CallSession? s) {
    _current = s;
    active.value = s;
  }

  /// The call in progress (for the "tap to return to call" bar).
  final active = ValueNotifier<CallSession?>(null);
  final _rnd = Random.secure();

  String _newId() => base64Url.encode(List<int>.generate(12, (_) => _rnd.nextInt(256))).replaceAll('=', '');

  List<dynamic>? _iceCache;
  DateTime _iceAt = DateTime(0);

  Future<List<dynamic>> iceServers() => _ice();

  Future<List<dynamic>> _ice() async {
    if (_iceCache != null && DateTime.now().difference(_iceAt) < const Duration(hours: 1)) return _iceCache!;
    try {
      final d = await Api.instance.request('GET', '/v1/calls/ice');
      final list = d['iceServers'] as List? ?? [];
      if (list.isNotEmpty) {
        _iceCache = list;
        _iceAt = DateTime.now();
      }
      return list;
    } catch (_) {
      return [
        {'urls': ['stun:stun.l.google.com:19302']}
      ];
    }
  }

  Future<void> _setupMedia(CallSession s) async {
    await s.localView.initialize();
    await s.remoteView.initialize();
    Future<MediaStream> media(bool video) => navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': video ? {'facingMode': 'user', 'width': 640, 'height': 480} : false,
        });
    try {
      s.local = await media(s.video);
    } catch (_) {
      if (!s.video) rethrow;
      // Camera busy or refused: join with sound only rather than losing the call.
      s.local = await media(false);
      s.cameraOff = true;
    }
    s.localView.srcObject = s.local;
    if (current == s) unawaited(CallKeeper.start(s.peerName, video: s.video));
    s.pc = await createPeerConnection({'iceServers': await _ice(), 'sdpSemantics': 'unified-plan'});
    for (final t in s.local!.getTracks()) {
      await s.pc!.addTrack(t, s.local!);
    }
    s.pc!.onTrack = (e) {
      if (e.streams.isNotEmpty) {
        if (e.track.kind == 'video') {
          // The audio track may have bound this same stream already; setting it
          // again is ignored, so clear first or the picture stays blank.
          s.remoteView.srcObject = null;
          s.remoteVideo = true;
        }
        s.remoteView.srcObject = e.streams.first;
        s.changed();
      }
    };
    s.pc!.onConnectionState = (st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected && s.state != CallState.connected) {
        s.state = CallState.connected;
        s.connectedAt = DateTime.now();
        s._tick?.cancel();
        s._tick = Timer.periodic(const Duration(seconds: 1), (_) => s.changed());
        s.changed();
        if (s.share && s.outgoing) unawaited(_autoShare(s));
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _mended(s);
      } else if (s.state == CallState.connected &&
          (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed || st == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected)) {
        _broken(s);
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(hangUp(reason: "Couldn't connect"));
      }
    };
    speaker(s, s.video);
  }

  // ---------------------------------------------------------------- lost connection
  static const _giveUp = Duration(seconds: 40);

  /// Wi-Fi to mobile data, a lift, a tunnel: find a new way to the other phone instead of ending the call.
  /// Only the one who called asks for it, so the two phones never ask at the same time.
  void _broken(CallSession s) {
    if (s.lost != null || current != s) return;
    s.lost = DateTime.now();
    s.changed();
    var turn = 0;
    s._mend = Timer.periodic(const Duration(seconds: 2), (_) {
      if (current != s || s.state != CallState.connected || s.lost == null) {
        s._mend?.cancel();
        return;
      }
      if (DateTime.now().difference(s.lost!) > _giveUp) {
        s._mend?.cancel();
        unawaited(hangUp(reason: 'Connection lost'));
        return;
      }
      // After 2 seconds (it often comes back by itself), then every 6.
      if (s.outgoing && turn++ % 3 == 0) unawaited(_newRoute(s));
    });
  }

  void _mended(CallSession s) {
    if (s.lost == null) return;
    s.lost = null;
    s._mend?.cancel();
    // They may have missed it while the connection was gone.
    unawaited(_signal(s, 'hold', s.held ? 'on' : 'off'));
    s.changed();
  }

  Future<void> _newRoute(CallSession s) async {
    try {
      await s.pc!.restartIce();
      await _reoffer(s);
    } catch (_) {}
  }

  /// A new offer in a running call. Numbered, so a late answer to an earlier one is not used.
  Future<void> _reoffer(CallSession s) async {
    final n = ++s._offerNo;
    final offer = await s.pc!.createOffer();
    await s.pc!.setLocalDescription(offer);
    final d = jsonDecode(await _gathered(s.pc!)) as Map<String, dynamic>;
    if (current != s || n != s._offerNo) return;
    await _signal(s, 'reoffer', jsonEncode({...d, 'n': n}));
  }

  // -------------------------------------------------------------------- hold
  /// BAATLY left the screen, or came back to it. A video call waits meanwhile, unless
  /// I'm showing my screen: then being in another app is the point of it.
  void onScreen(bool on) {
    final s = current;
    if (s == null || s.state != CallState.connected) return;
    if (!on && (s.held || s.sharing || s.share || !s.hasPicture)) return;
    if (on && !s.held) return;
    s.held = !on;
    _applyTracks(s);
    s.changed();
    unawaited(_signal(s, 'hold', on ? 'off' : 'on'));
  }

  void _applyTracks(CallSession s) {
    try {
      for (final t in s.local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = !s.muted && !s.held;
      }
      for (final t in s.local?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = !s.cameraOff && !s.held;
      }
      for (final t in s.remoteView.srcObject?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = !s.held;
      }
    } catch (_) {}
  }

  /// Waits for ICE candidates so one offer/answer is enough (no trickle).
  Future<String> _gathered(RTCPeerConnection pc) async {
    final done = Completer<void>();
    pc.onIceGatheringState = (st) {
      if (st == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    };
    // Don't sit out the full 3 s: a relay route is enough, a direct one gets 1 s more.
    Timer? soon;
    pc.onIceCandidate = (c) {
      final line = c.candidate ?? '';
      final relay = line.contains(' typ relay');
      if (!relay && (soon != null || !line.contains(' typ srflx'))) return;
      soon?.cancel();
      soon = Timer(Duration(milliseconds: relay ? 150 : 1000), () {
        if (!done.isCompleted) done.complete();
      });
    };
    await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    soon?.cancel();
    final d = await pc.getLocalDescription();
    return jsonEncode({'sdp': d!.sdp, 'type': d.type});
  }

  AudioPlayer? _tone;
  int _toneTurn = 0; // bumped by every stop

  /// The "tring... tring" the caller hears: 400+450 Hz, made here so no sound file is needed.
  Future<void> _ringback() async {
    final turn = _toneTurn;
    try {
      const rate = 8000, n = rate * 3;
      final d = ByteData(44 + n * 2);
      void tag(int o, String s) {
        for (var i = 0; i < s.length; i++) {
          d.setUint8(o + i, s.codeUnitAt(i));
        }
      }
      tag(0, 'RIFF'); d.setUint32(4, 36 + n * 2, Endian.little); tag(8, 'WAVEfmt ');
      d.setUint32(16, 16, Endian.little); d.setUint16(20, 1, Endian.little); d.setUint16(22, 1, Endian.little);
      d.setUint32(24, rate, Endian.little); d.setUint32(28, rate * 2, Endian.little);
      d.setUint16(32, 2, Endian.little); d.setUint16(34, 16, Endian.little); tag(36, 'data'); d.setUint32(40, n * 2, Endian.little);
      for (var i = 0; i < rate; i++) {
        d.setInt16(44 + i * 2, ((sin(2 * pi * 400 * i / rate) + sin(2 * pi * 450 * i / rate)) * 5000).round(), Endian.little);
      }
      final file = File('${Directory.systemTemp.path}/ringback.wav');
      await file.writeAsBytes(d.buffer.asUint8List());
      if (turn != _toneTurn) return;
      // WebRTC owns the audio session during a call: don't take it over, and
      // play on the call's own stream (earpiece/speaker), not as media.
      final p = _tone = AudioPlayer(handleAudioSessionActivation: false);
      await p.setAndroidAudioAttributes(const AndroidAudioAttributes(
        usage: AndroidAudioUsage.voiceCommunicationSignalling,
        contentType: AndroidAudioContentType.sonification,
      ));
      await p.setFilePath(file.path);
      await p.setLoopMode(LoopMode.one);
      if (turn == _toneTurn) unawaited(p.play());
    } catch (_) {}
  }

  void _stopTone() {
    _toneTurn++;
    _tone?.dispose();
    _tone = null;
  }

  Future<void> _signal(CallSession s, String action, [String? data]) async {
    try {
      await Api.instance.request('POST', '/v1/calls/${s.id}/signal', {'action': action, if (data != null) 'data': data});
    } catch (_) {}
  }

  Future<void> _autoShare(CallSession s) async {
    if (await startScreenShare()) {
      // Get the call screen out of the way: it's the phone they want to show.
      if (current == s) minimise();
    } else if (current == s) {
      await hangUp(reason: 'Screen sharing was not started');
    }
  }

  // ------------------------------------------------------------------ outgoing
  Future<void> start(Chat chat, {required bool video, bool share = false, CallAbout? about}) async {
    final peer = chat.peerId;
    if (peer == null || current != null || GroupCallService.instance.current != null) return;
    await GroupCallService.instance.leaveRoom();
    if (current != null) return;
    final s = CallSession(id: _newId(), peerId: peer, peerName: chat.name, outgoing: true, video: video, state: CallState.calling)
      ..share = share
      ..about = about;
    current = s;
    _open(s);
    final note = about == null ? null : Messenger.instance.sealFor(peer, {'ca': about.toJson()});
    try {
      await _setupMedia(s);
      final offer = await s.pc!.createOffer();
      await s.pc!.setLocalDescription(offer);
      var sdp = await _gathered(s.pc!);
      if (current != s) return;
      if (share) sdp = jsonEncode({...jsonDecode(sdp) as Map<String, dynamic>, 'share': true});
      final sealed = await note?.timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (current != s) return;
      await Api.instance.request('POST', '/v1/calls', {if (sealed != null) 'note': sealed, 'to': peer, 'callId': s.id, 'video': video, 'offer': sdp, if (share) 'share': true});
      if (current == s && (s.state == CallState.calling || s.state == CallState.ringing)) unawaited(_ringback());
      s._ringTimer = Timer(const Duration(seconds: 45), () {
        if (s.state == CallState.calling || s.state == CallState.ringing) unawaited(hangUp(reason: 'No answer'));
      });
    } catch (e) {
      await hangUp(reason: e is ApiException ? e.message : "Couldn't start the call", silent: true);
    }
  }

  // ------------------------------------------------------------------ incoming
  /// Live events from the server (via the messenger socket).
  void onEvent(Map<String, dynamic> ev) {
    final action = ev['action'] as String?;
    final callId = ev['callId'] as String?;
    if (action == 'offer') {
      if (current?.id == callId) return; // already open from its notification
      if (current != null || GroupCallService.instance.current != null) {
        unawaited(Api.instance.request('POST', '/v1/calls/$callId/signal', {'action': 'busy'}).then((_) {}, onError: (_) {}));
        return;
      }
      _incoming(callId!, ev['from'] as String, ev['video'] == true, ev['offer'] as String, ev['note'] as String?);
      return;
    }
    // My computer took this call, or is done with one.
    if (action == 'over') return _syncSoon();
    if (action == 'taken') {
      if (ev['by'] == 'phone') return;
      if (callId != null) unawaited(takenElsewhere(callId, answered: ev['how'] == 'answer'));
      return;
    }
    final s = current;
    if (s == null || s.id != callId) {
      if (action == 'end' || action == 'reject' || action == 'busy') _syncSoon();
      return;
    }
    switch (action) {
      case 'ringing':
        if (s.state == CallState.calling) s.state = CallState.ringing;
        s.changed();
      case 'answer':
        _stopTone();
        s._ringTimer?.cancel();
        s.state = CallState.connecting;
        s.changed();
        final d = jsonDecode(ev['data'] as String) as Map<String, dynamic>;
        unawaited(s.pc?.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, d['type'] as String)).then((_) {
          s.remoteSet = true;
          for (final c in s.earlyRoutes) {
            unawaited(s.pc?.addCandidate(c));
          }
          s.earlyRoutes.clear();
        }));
      case 'ice':
        final j = jsonDecode(ev['data'] as String) as Map<String, dynamic>;
        final c = RTCIceCandidate(j['candidate'] as String?, j['sdpMid'] as String?, j['sdpMLineIndex'] as int?);
        // A route can overtake the answer itself: hold it until that is in.
        if (s.remoteSet) {
          unawaited(s.pc?.addCandidate(c));
        } else {
          s.earlyRoutes.add(c);
        }
      case 'reoffer':
        unawaited(_onReoffer(s, ev['data'] as String));
      case 'hold':
        s.peerHeld = ev['data'] == 'on';
        s.changed();
      case 'reanswer':
        final d = jsonDecode(ev['data'] as String) as Map<String, dynamic>;
        if (d['n'] is int && d['n'] != s._offerNo) return; // to an earlier offer
        unawaited(s.pc?.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, d['type'] as String)));
      case 'react':
        final e = '${ev['data'] ?? ''}';
        if (e.isNotEmpty && e.length <= 16) s.reactions.add((s.peerId, e));
      case 'cam':
        s.remoteVideo = ev['data'] != 'off';
        s.remoteScreen = ev['data'] == 'screen';
        if (s.remoteVideo) s.video = true;
        s.changed();
      case 'reject':
        unawaited(hangUp(
            reason: switch (ev['data']) {
              'later' => 'Will call you later',
              'reply' => 'Is writing to you',
              'sched' => 'Is choosing a time to call you back',
              _ => 'Declined',
            },
            remote: true));
      case 'busy':
        unawaited(hangUp(reason: 'On another call', remote: true));
      case 'end':
        unawaited(hangUp(reason: s.state == CallState.incoming ? 'Missed call' : 'Call ended', remote: true));
    }
  }

  Timer? _soon;
  /// A call I had on my computer belongs in the list here too.
  void _syncSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 2), () => unawaited(syncRecent()));
  }

  static const onComputer = 'Answered on your computer';

  /// It rings here no longer: my computer has it.
  Future<void> takenElsewhere(String callId, {required bool answered}) async {
    if (current == null || current!.id != callId) return _stopRing();
    if (current!.state != CallState.incoming && current!.state != CallState.connecting) return;
    await hangUp(reason: answered ? onComputer : 'Declined', remote: true, elsewhere: true);
    _syncSoon();
  }

  final _opening = <String, Future<void>>{};

  /// Opened from the incoming-call notification, or answered on it.
  Future<void> openIncoming(String callId) async {
    if (callId.startsWith('grp-')) return GroupCallService.instance.openIncoming(callId);
    // Opening the notification and tapping Answer can both land here within a
    // second: share one lookup, or a second call screen covers the answered one.
    await (_opening[callId] ??= _lookUp(callId).whenComplete(() {
      _opening.remove(callId);
    }));
    if (current?.id == callId && Notifier.instance.answerCall == callId) {
      Notifier.instance.answerCall = null;
      await accept();
    }
  }

  Future<void> _lookUp(String callId) async {
    // The network is often not back yet when the phone has just woken up.
    for (var i = 0; i < 5 && current == null; i++) {
      try {
        final d = await Api.instance.request('GET', '/v1/calls/$callId');
        final c = (d['call'] as Map).cast<String, dynamic>();
        if (c['status'] == 'ringing' && c['offer'] != null) {
          _incoming(callId, c['caller'] as String, c['video'] == true, c['offer'] as String, c['note'] as String?);
        }
        return;
      } on ApiException catch (e) {
        if (e.status == 404) return;
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }

  void _incoming(String id, String from, bool video, String offer, [String? note]) {
    if (current != null) return;
    final name = Messenger.instance.nameFor(from);
    final s = CallSession(id: id, peerId: from, peerName: name, outgoing: false, video: video, state: CallState.incoming)..remoteOffer = offer;
    try {
      s.share = (jsonDecode(offer) as Map)['share'] == true;
    } catch (_) {}
    current = s;
    unawaited(_signal(s, 'ringing'));
    final answerNow = Notifier.instance.answerCall == id;
    if (answerNow) {
      Notifier.instance.answerCall = null;
    } else {
      unawaited(Notifier.instance.ring(id, name, video, share: s.share, note: note, from: from));
    }
    if (note != null) {
      unawaited(Messenger.instance.openFrom(from, note).then((j) {
        s.about = CallAbout.fromJson(j?['ca']);
        s.changed();
      }));
    }
    s._ringTimer = Timer(const Duration(seconds: 45), () {
      if (s.state == CallState.incoming) unawaited(hangUp(reason: 'Missed call', silent: true));
    });
    _open(s);
    if (answerNow) unawaited(accept());
  }

  Future<void> accept() async {
    final s = current;
    if (s == null || s.state != CallState.incoming) return;
    _stopRing();
    s._ringTimer?.cancel();
    s.state = CallState.connecting;
    s.changed();
    await GroupCallService.instance.leaveRoom();
    try {
      // Answered on the notification: Android gives no camera or mic until the app is on screen.
      for (var i = 0; i < 40; i++) {
        final st = WidgetsBinding.instance.lifecycleState;
        if (st == null || st == AppLifecycleState.resumed) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (current != s || s.state != CallState.connecting) return;
      await _setupMedia(s);
      final o = jsonDecode(s.remoteOffer!) as Map<String, dynamic>;
      await s.pc!.setRemoteDescription(RTCSessionDescription(o['sdp'] as String, o['type'] as String));
      final answer = await s.pc!.createAnswer();
      // Don't wait for the routes: send the answer now, each route as it appears.
      final early = <RTCIceCandidate>[];
      var answered = false;
      Future<void> route(RTCIceCandidate c) => _signal(s, 'ice', jsonEncode({'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex}));
      s.pc!.onIceCandidate = (c) {
        answered ? unawaited(route(c)) : early.add(c);
      };
      await s.pc!.setLocalDescription(answer);
      try {
        await Api.instance.request('POST', '/v1/calls/${s.id}/signal', {'action': 'answer', 'data': jsonEncode({'sdp': answer.sdp, 'type': answer.type})});
      } on ApiException catch (e) {
        // Answered on my computer in the same moment, or they gave up.
        if (e.status == 409) {
          return e.code == 'TAKEN' ? await takenElsewhere(s.id, answered: true) : await hangUp(reason: 'Call ended', remote: true);
        }
      }
      answered = true;
      for (final c in early) {
        unawaited(route(c));
      }
    } catch (_) {
      await hangUp(reason: "Couldn't connect");
    }
  }

  /// [then]: 'later', 'reply' or 'sched', what I do instead. The screen goes at once then.
  Future<void> decline({String? then}) async {
    final s = current;
    if (s == null) return;
    if (then != null) {
      unawaited(_signal(s, 'reject', then));
      return hangUp(reason: 'Declined', remote: true, quick: true);
    }
    await _signal(s, 'reject');
    await hangUp(reason: 'Declined', remote: true);
  }

  // ------------------------------------------------------------------ controls
  void toggleMute() {
    final s = current;
    if (s == null) return;
    s.muted = !s.muted;
    _applyTracks(s);
    s.changed();
  }

  void react(String emoji) {
    final s = current;
    if (s == null || s.state != CallState.connected) return;
    s.reactions.add(('me', emoji));
    unawaited(_signal(s, 'react', emoji));
  }

  void speaker(CallSession s, bool on) {
    s.speaker = on;
    try {
      Helper.setSpeakerphoneOn(on);
    } catch (_) {}
    s.changed();
  }

  void toggleCamera() => unawaited(toggleVideo());

  /// Video button: turn my camera on (adds video to a voice call) or off.
  Future<void> toggleVideo() async {
    final s = current;
    if (s == null || s.pc == null || s.local == null) return;
    final tracks = s.local!.getVideoTracks();
    if (tracks.isNotEmpty) {
      s.cameraOff = !s.cameraOff;
      _applyTracks(s);
      s.changed();
      unawaited(_signal(s, 'cam', s.cameraOff ? 'off' : 'on'));
      return;
    }
    try {
      final cam = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {'facingMode': 'user', 'width': 640, 'height': 480},
      });
      final t = cam.getVideoTracks().first;
      await s.local!.addTrack(t);
      await s.pc!.addTrack(t, s.local!);
      s.localView.srcObject = s.local;
      s.video = true;
      s.cameraOff = false;
      if (!s.speaker) speaker(s, true);
      unawaited(CallKeeper.start(s.peerName, video: true)); // the camera too, from now on
      s.changed();
      await _reoffer(s);
      unawaited(_signal(s, 'cam', 'on'));
    } catch (_) {}
  }

  // ------------------------------------------------------------ screen share
  /// "Share screen": Android asks for permission, a "sharing your screen"
  /// notification keeps it running, and my video becomes the screen.
  Future<bool> startScreenShare() async {
    final s = current;
    if (s == null || s.pc == null || s.local == null || s.sharing || ScreenShare.instance.sharing || s.state != CallState.connected) return false;
    try {
      final disp = await ScreenService.capture(onStopped: () => unawaited(stopScreenShare()));
      if (disp == null) return false;
      final track = disp.getVideoTracks().first;
      s.screen = disp;
      RTCRtpSender? vs;
      for (final sd in await s.pc!.getSenders()) {
        if (sd.track?.kind == 'video') vs = sd;
      }
      if (vs != null) {
        await vs.replaceTrack(track);
      } else {
        await s.pc!.addTrack(track, s.local!);
        await _reoffer(s);
      }
      track.onEnded = () => unawaited(stopScreenShare());
      s.sharing = true;
      s.changed();
      unawaited(_signal(s, 'cam', 'screen'));
      return true;
    } catch (_) {
      await ScreenService.stop();
      return false;
    }
  }

  Future<void> stopScreenShare() async {
    final s = current;
    if (s == null || !s.sharing) return;
    s.sharing = false;
    try {
      final cam = s.local?.getVideoTracks() ?? <MediaStreamTrack>[];
      for (final sd in await s.pc!.getSenders()) {
        if (sd.track?.kind == 'video') {
          await sd.replaceTrack(cam.isNotEmpty && !s.cameraOff ? cam.first : null);
        }
      }
      unawaited(_signal(s, 'cam', cam.isEmpty || s.cameraOff ? 'off' : 'on'));
    } catch (_) {}
    try {
      for (final t in s.screen?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await s.screen?.dispose();
    } catch (_) {}
    s.screen = null;
    await ScreenService.stop();
    s.changed();
  }

  Future<void> _onReoffer(CallSession s, String data) async {
    try {
      final o = jsonDecode(data) as Map<String, dynamic>;
      await s.pc!.setRemoteDescription(RTCSessionDescription(o['sdp'] as String, o['type'] as String));
      final answer = await s.pc!.createAnswer();
      await s.pc!.setLocalDescription(answer);
      final d = jsonDecode(await _gathered(s.pc!)) as Map<String, dynamic>;
      await _signal(s, 'reanswer', jsonEncode({...d, if (o['n'] != null) 'n': o['n']}));
    } catch (_) {}
  }

  /// Minimise: keep talking while using the rest of the app.
  void minimise() {
    final s = current;
    if (s == null || !s.screenOpen) return;
    s.screenOpen = false;
    s.minimised = true;
    navigatorKey.currentState?.pop();
    s.changed();
  }

  void restore() {
    final s = current;
    if (s == null || s.screenOpen) return;
    s.minimised = false;
    _open(s);
  }

  Future<void> switchCamera() async {
    final t = current?.local?.getVideoTracks();
    if (t == null || t.isEmpty) return;
    try {
      await Helper.switchCamera(t.first);
    } catch (_) {}
  }

  void _stopRing() {
    unawaited(Notifier.instance.stopRing());
  }

  /// Ends the call (tells the other side unless they ended it).
  Future<void> hangUp({String reason = '', bool remote = false, bool silent = false, bool quick = false, bool elsewhere = false}) async {
    final s = current;
    if (s == null || s.state == CallState.ended) return;
    final wasConnected = s.state == CallState.connected;
    _stopTone();
    final wasIncoming = s.state == CallState.incoming;
    final dur = s.connectedAt == null ? 0 : DateTime.now().difference(s.connectedAt!).inSeconds;
    s.state = CallState.ended;
    s.endReason = reason;
    s.changed();
    _stopRing();
    unawaited(CallKeeper.stop());
    s._ringTimer?.cancel();
    s._tick?.cancel();
    s._mend?.cancel();
    if (!remote) unawaited(_signal(s, 'end'));
    if (s.sharing) {
      s.sharing = false;
      try {
        for (final t in s.screen?.getTracks() ?? <MediaStreamTrack>[]) {
          await t.stop();
        }
        await s.screen?.dispose();
      } catch (_) {}
      s.screen = null;
      await ScreenService.stop();
    }
    try {
      for (final t in s.local?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await s.local?.dispose();
      await s.pc?.close();
      s.localView.srcObject = null;
      s.remoteView.srcObject = null;
    } catch (_) {}
    try {
      Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    final missedIn = !s.outgoing && !wasConnected && (wasIncoming || reason == 'Missed call') && reason != 'Declined';
    // On my computer: it comes into the list when that call is over.
    if (!elsewhere) {
      _log(s, missed: missedIn, seconds: dur);
      unawaited(Messenger.instance.addCallRecord(s.peerId, s.id,
          video: s.video, outgoing: s.outgoing, missed: s.outgoing ? !wasConnected : (missedIn || !wasConnected), seconds: dur, at: s.started, about: s.about));
    }
    if (missedIn && !elsewhere) unawaited(Notifier.instance.showMissedCall(s.id, s.peerId, s.peerName, s.video, about: s.about));
    if (!quick) await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (current == s) current = null;
    final nav = navigatorKey.currentState;
    if (nav != null && nav.canPop() && s.screenOpen) nav.pop();
    s.screenOpen = false;
    try {
      await s.localView.dispose();
      await s.remoteView.dispose();
    } catch (_) {}
    if (silent && reason.isNotEmpty && navigatorKey.currentContext != null) {
      ScaffoldMessenger.of(navigatorKey.currentContext!).showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  void _open(CallSession s) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    s.screenOpen = true;
    nav.push(MaterialPageRoute(builder: (_) => CallScreen(session: s)));
  }

  // ------------------------------------------------------------------ call log
  Future<void> loadLog() async {
    final uid = Api.instance.userId;
    if (uid == null) return;
    try {
      final p = await SharedPreferences.getInstance();
      final list = [for (final e in (p.getStringList('calls_$uid') ?? const <String>[])) CallLog.fromJson(jsonDecode(e) as Map<String, dynamic>)];
      final s = AppState.instance;
      s.calls
        ..clear()
        ..addAll(list);
      s.changed();
    } catch (_) {}
  }

  static String _whenText(DateTime at, bool missed, int seconds) {
    final now = DateTime.now();
    final h = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final time = '$h:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final d = day == today ? 'Today' : (day == today.subtract(const Duration(days: 1)) ? 'Yesterday' : '${at.day} ${months[at.month - 1]}');
    final dur = seconds > 0 ? ' · ${seconds ~/ 60 > 0 ? '${seconds ~/ 60} min' : '$seconds sec'}' : '';
    return '${missed ? 'Missed · ' : ''}$d, $time$dur';
  }

  void _log(CallSession c, {required bool missed, required int seconds}) =>
      _addLog(c.peerId, c.peerName, c.id, video: c.video, outgoing: c.outgoing, missed: missed, seconds: seconds, at: c.started);

  void _addLog(String peerId, String name, String callId,
      {required bool video, required bool outgoing, required bool missed, required int seconds, required DateTime at}) {
    final s = AppState.instance;
    if (s.calls.any((e) => e.callId == callId)) return;
    final entry = CallLog(
      name,
      Messenger.initialsOf(name),
      peerId.codeUnits.fold<int>(0, (a, b) => a + b) % 7,
      missed ? CallKind.missed : (outgoing ? CallKind.outgoing : CallKind.incoming),
      video,
      _whenText(at, missed, seconds),
      peerId: peerId,
      at: at,
      callId: callId,
    );
    var i = 0;
    while (i < s.calls.length && (s.calls[i].at ?? DateTime(2000)).isAfter(at)) {
      i++;
    }
    s.calls.insert(i, entry);
    s.changed();
    final uid = Api.instance.userId;
    if (uid == null) return;
    unawaited(SharedPreferences.getInstance().then((p) => p.setStringList('calls_$uid', [for (final e in s.calls.take(100)) jsonEncode(e.toJson())])));
  }

  /// Calls that happened while this phone was off / app closed: fill the call log,
  /// chat history and show missed-call notifications.
  bool _syncing = false;
  Future<void> syncRecent() async {
    final uid = Api.instance.userId;
    if (uid == null || _syncing) return;
    _syncing = true;
    try {
      final p = await SharedPreferences.getInstance();
      final key = 'calls_sync_$uid';
      final last = p.getInt(key) ?? DateTime.now().subtract(const Duration(minutes: 10)).millisecondsSinceEpoch;
      final d = await Api.instance.request('GET', '/v1/calls/recent?since=${last - 120000}');
      var newest = last;
      for (final raw in (d['calls'] as List? ?? []).reversed) {
        final c = (raw as Map).cast<String, dynamic>();
        final id = c['id'] as String;
        if (current?.id == id) continue;
        final created = (c['created_at'] as num).toInt();
        if (created > newest) newest = created;
        final outgoing = c['caller'] == uid;
        final peer = (outgoing ? c['callee'] : c['caller']) as String;
        final status = c['status'] as String? ?? '';
        final video = c['video'] == true;
        final ans = (c['answered_at'] as num?)?.toInt();
        final end = (c['ended_at'] as num?)?.toInt();
        final seconds = status == 'ended' && ans != null && end != null ? ((end - ans) ~/ 1000) : 0;
        final missed = status != 'ended';
        final at = DateTime.fromMillisecondsSinceEpoch(created);
        final name = Messenger.instance.nameFor(peer);
        final alreadyLogged = AppState.instance.calls.any((e) => e.callId == id);
        _addLog(peer, name, id, video: video, outgoing: outgoing, missed: !outgoing && status == 'missed', seconds: seconds, at: at);
        // What I sealed myself only the other phone can read.
        final note = outgoing ? null : c['note'] as String?;
        final about = note == null ? null : CallAbout.fromJson((await Messenger.instance.openFrom(peer, note))?['ca']);
        await Messenger.instance.addCallRecord(peer, id, video: video, outgoing: outgoing, missed: missed, seconds: seconds, at: at, about: about);
        if (!alreadyLogged && !outgoing && status == 'missed') {
          await Notifier.instance.showMissedCall(id, peer, name, video, about: about);
        }
      }
      await p.setInt(key, newest);
    } catch (_) {
    } finally {
      _syncing = false;
    }
  }
}
