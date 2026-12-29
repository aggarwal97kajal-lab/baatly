import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../nav.dart';
import '../screens/call/group_call_screen.dart';
import 'api.dart';
import 'call_keeper.dart';
import 'app_state.dart';
import 'calls.dart';
import 'messenger.dart';
import 'models.dart';
import 'notifier.dart';
import 'voice_rooms.dart';

enum GroupCallState { incoming, joining, waiting, live, ended }

/// One person on the other end of a group call.
class GroupPeer {
  final String id;
  RTCPeerConnection? pc;
  late final view = RTCVideoRenderer();
  bool viewReady = false;
  bool hasVideo = false;
  bool connected = false;
  bool held = false;
  /// What they say about themselves.
  bool muted = false, cameraOff = false;
  /// When we last began connecting to them.
  DateTime tried = DateTime.now();
  /// The server didn't name them last time we asked who is here.
  bool missing = false;
  GroupPeer(this.id);
}

/// A group voice/video call. Every phone talks to every other phone directly
/// (WebRTC, DTLS-SRTP encrypted end to end), the server only passes signals.
class GroupCallSession extends ChangeNotifier {
  final String id;
  final String groupId;
  final String groupName;
  final bool outgoing;
  bool video;
  GroupCallState state;
  String endReason = '';
  String? ringFrom;

  MediaStream? local;
  late final localView = RTCVideoRenderer();
  final peers = <String, GroupPeer>{};
  bool muted = false, speaker = false, cameraOff = false;
  DateTime? liveAt;
  bool everLive = false;
  Timer? _ringTimer, _tick, _beat;
  bool screenOpen = false;
  /// I left BAATLY during a video call: no picture and no sound either way until I'm back.
  bool held = false;

  /// A voice chat: nobody's phone rang, and it stays open while I'm alone in it. No screen of its own.
  final bool voice;
  /// The chat it belongs to: group id, or the other person's id.
  final String chatKey;
  /// Who is speaking now. 'me': I am.
  Set<String> speaking = const {};
  /// Whose phones ring for this call, since when.
  final asked = <String, DateTime>{};
  Iterable<String> get ringing => asked.entries.where((e) => !peers.containsKey(e.key) && DateTime.now().difference(e.value) < const Duration(seconds: 45)).map((e) => e.key);
  /// Emoji on the way up: who sent it ('me': I did), which.
  final reactions = StreamController<(String, String)>.broadcast();
  Timer? _levels;
  DateTime alone = DateTime.now();

  GroupCallSession({this.voice = false, this.chatKey = '', required this.id, required this.groupId, required this.groupName, required this.outgoing, required this.video, required this.state});

  String get stateText => switch (state) {
        GroupCallState.incoming => video ? 'Incoming group video call' : 'Incoming group voice call',
        GroupCallState.joining => 'Connecting…',
        GroupCallState.waiting => 'Ringing…',
        GroupCallState.live => held ? 'On hold' : _dur(),
        GroupCallState.ended => endReason.isEmpty ? 'Call ended' : endReason,
      };

  String _dur() {
    final s = liveAt == null ? 0 : DateTime.now().difference(liveAt!).inSeconds;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void changed() => notifyListeners();
}

class GroupCallService {
  GroupCallService._();
  static final instance = GroupCallService._();

  GroupCallSession? current;

  /// The voice chat I'm in. Next to [current], so a real call can still ring.
  GroupCallSession? get room => roomNow.value;
  final roomNow = ValueNotifier<GroupCallSession?>(null);

  bool _on(GroupCallSession s) => current == s || room == s;
  final _rnd = Random.secure();
  List<dynamic>? _iceCache;
  DateTime _iceAt = DateTime(0);

  bool get busy => current != null || CallService.instance.current != null;

  String _newId() => 'grp-${base64Url.encode(List<int>.generate(12, (_) => _rnd.nextInt(256))).replaceAll('=', '')}';

  Future<List<dynamic>> _ice() async {
    // The relay's password doesn't last for ever.
    if (_iceCache != null && DateTime.now().difference(_iceAt) < const Duration(minutes: 30)) return _iceCache!;
    try {
      final d = await Api.instance.request('GET', '/v1/calls/ice');
      _iceAt = DateTime.now();
      return _iceCache = d['iceServers'] as List? ?? [];
    } catch (_) {
      if (_iceCache != null) return _iceCache!;
      return [
        {'urls': ['stun:stun.l.google.com:19302']}
      ];
    }
  }

  // ------------------------------------------------------------------ start / join
  Future<void> start(Chat chat, {required bool video}) async {
    final gid = chat.groupId;
    if (gid == null || busy) return;
    await leaveRoom();
    if (busy) return;
    final s = GroupCallSession(id: _newId(), groupId: gid, groupName: chat.name, outgoing: true, video: video, state: GroupCallState.joining);
    final others = [for (final u in chat.members) if (u != Api.instance.userId) u];
    if (others.length < 4) _ask(s, others);
    current = s;
    _open(s);
    try {
      final d = await Api.instance.request('POST', '/v1/gcalls', {'groupId': gid, 'callId': s.id, 'video': video});
      if (current != s) return;
      if (d['existing'] == true) {
        // A call is already running in this group: join that one instead.
        final joined = GroupCallSession(id: d['callId'] as String, groupId: gid, groupName: chat.name, outgoing: false, video: d['video'] == true, state: GroupCallState.joining)
          ..screenOpen = true;
        current = joined;
        s.screenOpen = false;
        _replaceScreen(joined);
        await _join(joined);
      } else {
        await _join(s);
      }
    } catch (e) {
      await leave(reason: e is ApiException ? e.message : "Couldn't start the call", toast: true);
    }
  }

  /// "Add person" on a 1:1 call: turns it into a small call with the chosen people.
  /// [upgrade] is the 1:1 call being replaced; that person's phone joins by itself.
  Future<void> startAdhoc({required List<String> people, required String name, required bool video, String? upgrade, String? upgradePeer}) async {
    final id = _newId();
    try {
      await Api.instance.request('POST', '/v1/gcalls/adhoc', {
        'people': people,
        'callId': id,
        'video': video,
        if (upgrade != null) 'upgrade': upgrade,
        if (upgradePeer != null) 'upgradePeer': upgradePeer,
      });
    } catch (e) {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't add people")));
      return;
    }
    await leaveRoom();
    if (upgrade != null) await CallService.instance.hangUp(reason: '', silent: true);
    final s = GroupCallSession(id: id, groupId: 'adhoc:$id', groupName: name, outgoing: true, video: video, state: GroupCallState.joining);
    _ask(s, people);
    current = s;
    _open(s);
    try {
      await _join(s);
    } catch (e) {
      await leave(reason: e is ApiException ? e.message : "Couldn't start the call", toast: true);
    }
  }

  void _ask(GroupCallSession s, List<String> people) {
    for (final u in people) {
      s.asked[u] = DateTime.now();
    }
  }

  /// Brings more people into the call I'm in. Everything else goes on.
  Future<void> add(List<String> people) async {
    final s = current;
    if (s == null || people.isEmpty) return;
    try {
      final d = await Api.instance.request('POST', '/v1/gcalls/${s.id}/add', {'people': people});
      _ask(s, [for (final u in (d['people'] as List? ?? const [])) '$u']);
      s.changed();
    } catch (e) {
      _say(e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't add people");
    }
  }

  void react(String emoji) {
    final s = current;
    if (s == null || s.state != GroupCallState.live) return;
    s.reactions.add(('me', emoji));
    for (final p in s.peers.values) {
      if (p.connected) unawaited(_signal(s, p.id, 'react', emoji));
    }
  }

  /// Whether I can be heard and seen, for the tiles of the others.
  void _tellState(GroupCallSession s, [String? to]) {
    if (s.voice) return;
    final data = jsonEncode({'m': s.muted, 'c': s.cameraOff || !s.video});
    for (final u in to != null ? [to] : s.peers.keys.toList()) {
      unawaited(_signal(s, u, 'state', data));
    }
  }

  Future<void> _join(GroupCallSession s) async {
    if (!s.voice) await s.localView.initialize();
    s.local = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': s.video ? {'facingMode': 'user', 'width': 480, 'height': 360} : false,
    });
    if (s.voice) {
      if (!_on(s)) return _silence(s); // left before the microphone was there
      unawaited(CallKeeper.start(s.groupName, video: false, voice: true));
      s.speaker = true;
      try {
        unawaited(Helper.setSpeakerphoneOnButPreferBluetooth());
      } catch (_) {}
    } else {
      s.localView.srcObject = s.local;
      if (current == s) unawaited(CallKeeper.start(s.groupName, video: s.video));
      _setSpeaker(s, s.video);
    }
    final d = await Api.instance.request('POST', '/v1/gcalls/${s.id}/join', {'alive': true});
    if (!_on(s)) {
      if (s.voice) unawaited(Api.instance.request('POST', '/v1/gcalls/${s.id}/leave').then((_) {}, onError: (_) {}));
      return;
    }
    s._beat = Timer.periodic(const Duration(seconds: 25), (_) => unawaited(_alive(s)));
    final people = [for (final p in (d['people'] as List? ?? [])) p as String];
    if (s.voice) {
      s.alone = DateTime.now();
      _goLive(s);
      s._levels = Timer.periodic(const Duration(milliseconds: 600), (_) => unawaited(_listen(s)));
    } else if (people.isEmpty) {
      s.state = GroupCallState.waiting;
      s._ringTimer = Timer(const Duration(seconds: 50), () {
        if (s.state == GroupCallState.waiting && s.peers.isEmpty) unawaited(leave(reason: 'No answer'));
      });
    } else {
      s.state = GroupCallState.live;
      _goLive(s);
    }
    s.changed();
    // The newcomer calls everyone already in the call (so offers never clash).
    for (final u in people) {
      unawaited(_offerTo(s, u));
    }
  }

  /// Tells the server this phone is still in the call, and hears who else is.
  Future<void> _alive(GroupCallSession s) async {
    if (!_on(s)) return;
    Map<String, dynamic>? d;
    try {
      d = await Api.instance.request('POST', '/v1/gcalls/${s.id}/alive');
    } catch (_) {}
    if (!_on(s)) return;
    if (d != null) {
      if (d['ended'] == true) {
        if (s.voice) return leaveRoom(reason: 'The voice chat ended');
        await leave(reason: 'Call ended', remote: true);
        return;
      }
      final here = {for (final p in (d['people'] as List? ?? [])) '$p'};
      for (final p in s.peers.values.toList()) {
        final gone = !p.connected && !here.contains(p.id);
        // Twice in a row: they may have joined while we were asking.
        if (gone && p.missing) await _drop(s, p.id);
        p.missing = gone;
      }
      if (s.voice) {
        // Someone I never heard about: they came in while my network was away.
        for (final u in here) {
          s.peers.putIfAbsent(u, () => GroupPeer(u));
        }
        if (here.isNotEmpty) s.alone = DateTime.now();
        // Forgotten: don't keep the microphone on all night.
        if (DateTime.now().difference(s.alone) > const Duration(minutes: 20)) return leaveRoom(reason: 'You left the voice chat: nobody else was there');
      }
    }
    if (!_on(s)) return;
    // Lost on the way (Wi-Fi to mobile data): connect again. One of the two does it, so offers never clash.
    final me = Api.instance.userId ?? '';
    for (final p in s.peers.values.toList()) {
      if (!p.connected && me.compareTo(p.id) < 0 && DateTime.now().difference(p.tried) > const Duration(seconds: 12)) unawaited(_offerTo(s, p.id));
    }
  }

  /// See [CallService.onScreen].
  void onScreen(bool on) {
    final s = current;
    if (s == null || s.state != GroupCallState.live || s.held == !on) return;
    if (!on && (!s.video || (s.cameraOff && !s.peers.values.any((p) => p.hasVideo && p.connected)))) return;
    s.held = !on;
    _applyTracks(s);
    s.changed();
    for (final u in s.peers.keys) {
      unawaited(_signal(s, u, 'hold', on ? 'off' : 'on'));
    }
  }

  void _applyTracks(GroupCallSession s) {
    try {
      for (final t in s.local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = !s.muted && !s.held;
      }
      for (final t in s.local?.getVideoTracks() ?? <MediaStreamTrack>[]) {
        t.enabled = !s.cameraOff && !s.held;
      }
      for (final p in s.peers.values) {
        for (final t in p.view.srcObject?.getAudioTracks() ?? <MediaStreamTrack>[]) {
          t.enabled = !s.held;
        }
      }
    } catch (_) {}
  }

  void _goLive(GroupCallSession s) {
    s._ringTimer?.cancel();
    if (s.liveAt == null) {
      s.liveAt = DateTime.now();
      s.everLive = true;
      s._tick?.cancel();
      s._tick = Timer.periodic(const Duration(seconds: 1), (_) => s.changed());
      if (!s.voice) s._levels = Timer.periodic(const Duration(milliseconds: 800), (_) => unawaited(_listen(s)));
    }
    s.state = GroupCallState.live;
  }

  Future<GroupPeer> _peer(GroupCallSession s, String u) async {
    final existing = s.peers[u];
    final p = existing ?? GroupPeer(u);
    s.peers[u] = p;
    p.tried = DateTime.now();
    final old = p.pc;
    p.pc = null; // what the old connection still says no longer counts
    p.connected = false;
    try {
      await old?.close();
    } catch (_) {}
    if (!p.viewReady && !s.voice) {
      await p.view.initialize();
      p.viewReady = true;
    }
    final pc = await createPeerConnection({'iceServers': await _ice(), 'sdpSemantics': 'unified-plan'});
    p.pc = pc;
    for (final t in s.local?.getTracks() ?? <MediaStreamTrack>[]) {
      await pc.addTrack(t, s.local!);
    }
    pc.onTrack = (e) {
      if (e.streams.isNotEmpty) {
        if (!s.voice) p.view.srcObject = e.streams.first; // sound plays without a view
        if (e.track.kind == 'video') p.hasVideo = true;
        if (s.held) _applyTracks(s);
        s.changed();
      }
    };
    pc.onConnectionState = (st) {
      if (p.pc != pc) return;
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        p.connected = true;
        p.missing = false;
        _goLive(s);
        if (s.held) unawaited(_signal(s, u, 'hold', 'on'));
        _tellState(s, u);
        s.changed();
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed || st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        p.connected = false;
        s.changed();
        // Don't wait for the next round.
        if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) unawaited(_alive(s));
      }
    };
    s.changed();
    return p;
  }

  Future<String> _gathered(RTCPeerConnection pc) async {
    final done = Completer<void>();
    pc.onIceGatheringState = (st) {
      if (st == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    };
    await done.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    final d = await pc.getLocalDescription();
    return jsonEncode({'sdp': d!.sdp, 'type': d.type});
  }

  Future<void> _signal(GroupCallSession s, String to, String kind, String data) async {
    try {
      await Api.instance.request('POST', '/v1/gcalls/${s.id}/signal', {'to': to, 'kind': kind, 'data': data});
    } catch (_) {}
  }

  Future<void> _offerTo(GroupCallSession s, String u) async {
    try {
      final p = await _peer(s, u);
      final offer = await p.pc!.createOffer();
      await p.pc!.setLocalDescription(offer);
      final sdp = await _gathered(p.pc!);
      if (!_on(s)) return;
      await _signal(s, u, 'offer', sdp);
    } catch (_) {}
  }

  // ------------------------------------------------------------------ events
  void onEvent(Map<String, dynamic> ev) {
    final action = ev['action'] as String?;
    final callId = ev['callId'] as String?;
    final from = ev['from'] as String? ?? '';
    if (action == 'ring') {
      final gid = ev['groupId'] as String? ?? '';
      final chat = Messenger.instance.chatById(gid);
      final name = chat?.name ?? (gid.startsWith('adhoc:') ? '${ev['name'] ?? Messenger.instance.nameFor(from)} + others' : 'Group call');
      final upgrade = ev['upgrade'] as String? ?? '';
      final one = CallService.instance.current;
      // That call is on my computer: it goes on there.
      if (upgrade.isNotEmpty && one?.id != upgrade) return;
      if (upgrade.isNotEmpty && one != null && one.id == upgrade && current == null) {
        // The person I'm talking to added someone: move into the new call without ringing.
        unawaited(() async {
          await CallService.instance.hangUp(reason: '', remote: true, silent: true);
          _incoming(callId!, gid, name, ev['video'] == true, from, quiet: true);
          await accept();
        }());
        return;
      }
      if (busy) return;
      _incoming(callId!, gid, name, ev['video'] == true, from);
      return;
    }
    if (action == 'taken') {
      if (ev['by'] == 'phone') return;
      final c = current, answered = ev['how'] == 'answer';
      if (c == null || c.id != callId) return unawaited(Notifier.instance.stopRing());
      if (c.state == GroupCallState.incoming || answered) unawaited(leave(reason: answered ? CallService.onComputer : 'Declined', remote: true));
      return;
    }
    final s = current?.id == callId ? current : room;
    if (s == null || s.id != callId) return;
    switch (action) {
      case 'joined':
        s.peers.putIfAbsent(from, () => GroupPeer(from));
        s.changed();
      case 'offer':
        unawaited(_answer(s, from, ev['data'] as String));
      case 'answer':
        final d = jsonDecode(ev['data'] as String) as Map<String, dynamic>;
        unawaited(s.peers[from]?.pc?.setRemoteDescription(RTCSessionDescription(d['sdp'] as String, d['type'] as String)));
      case 'hold':
        s.peers[from]?.held = ev['data'] == 'on';
        s.changed();
      case 'state':
        try {
          final d = jsonDecode(ev['data'] as String) as Map, p = s.peers[from];
          p?.muted = d['m'] == true;
          p?.cameraOff = d['c'] == true;
          s.changed();
        } catch (_) {}
      case 'react':
        final e = '${ev['data'] ?? ''}';
        if (e.isNotEmpty && e.length <= 16 && s.peers.containsKey(from)) s.reactions.add((from, e));
      case 'declined':
        s.asked.remove(from);
        s.changed();
      case 'left':
        s.asked.remove(from);
        unawaited(_drop(s, from));
      case 'ended':
        if (s.state == GroupCallState.incoming) {
          unawaited(leave(reason: 'Missed group call', remote: true));
        } else {
          unawaited(leave(reason: 'Call ended', remote: true));
        }
    }
  }

  Future<void> _answer(GroupCallSession s, String from, String data) async {
    if (s.state == GroupCallState.incoming || s.state == GroupCallState.ended) return;
    try {
      final p = await _peer(s, from);
      final o = jsonDecode(data) as Map<String, dynamic>;
      await p.pc!.setRemoteDescription(RTCSessionDescription(o['sdp'] as String, o['type'] as String));
      final ans = await p.pc!.createAnswer();
      await p.pc!.setLocalDescription(ans);
      await _signal(s, from, 'answer', await _gathered(p.pc!));
    } catch (_) {}
  }

  Future<void> _drop(GroupCallSession s, String u) async {
    final p = s.peers.remove(u);
    s.changed();
    try {
      await p?.pc?.close();
      if (!s.voice) p?.view.srcObject = null;
      if (p?.viewReady == true) await p!.view.dispose();
    } catch (_) {}
    if (s.voice) {
      s.alone = DateTime.now();
      return;
    }
    if (s.peers.isEmpty && s.everLive) unawaited(leave(reason: 'Everyone left'));
  }

  /// Opened from the incoming-call notification.
  Future<void> openIncoming(String callId) async {
    final answer = Notifier.instance.answerCall == callId;
    if (answer) Notifier.instance.answerCall = null;
    if (busy) {
      if (answer && current?.id == callId) await accept();
      return;
    }
    try {
      final d = await Api.instance.request('GET', '/v1/gcalls/$callId');
      final c = (d['call'] as Map).cast<String, dynamic>();
      if (c['ended'] == true || (c['people'] as List? ?? []).isEmpty) return;
      final gid = c['groupId'] as String;
      final chat = Messenger.instance.chatById(gid);
      if (busy) return;
      _incoming(callId, gid, chat?.name ?? 'Group call', c['video'] == true, c['creator'] as String?);
      if (answer) await accept();
    } catch (_) {}
  }

  void _incoming(String id, String gid, String name, bool video, String? from, {bool quiet = false}) {
    final s = GroupCallSession(id: id, groupId: gid, groupName: name, outgoing: false, video: video, state: GroupCallState.incoming)..ringFrom = from;
    current = s;
    if (!quiet) unawaited(Notifier.instance.ring(id, name, video));
    s._ringTimer = Timer(const Duration(seconds: 45), () {
      if (s.state == GroupCallState.incoming) unawaited(leave(reason: 'Missed group call', remote: true));
    });
    _open(s);
  }

  Future<void> accept() async {
    final s = current;
    if (s == null || s.state != GroupCallState.incoming) return;
    unawaited(Notifier.instance.stopRing());
    s._ringTimer?.cancel();
    await leaveRoom();
    s.state = GroupCallState.joining;
    s.changed();
    try {
      await _join(s);
    } catch (e) {
      await leave(reason: e is ApiException ? e.message : "Couldn't join the call");
    }
  }

  Future<void> decline() {
    final s = current;
    // The others may go on: only my other devices stop ringing.
    if (s != null) unawaited(Api.instance.request('POST', '/v1/gcalls/${s.id}/decline').then((_) {}, onError: (_) {}));
    return leave(reason: 'Declined', remote: true);
  }

  // ------------------------------------------------------------------ voice chats
  /// Opens a chat's voice chat, or goes into the one that is open. Nobody's phone rings.
  Future<void> joinRoom(Chat chat) async {
    final key = VoiceRooms.keyOf(chat);
    if (key.isEmpty || room?.chatKey == key) return;
    if (busy) return _say('You are on a call. End it first.');
    await leaveRoom();
    var s = GroupCallSession(voice: true, chatKey: key, id: _newId(), groupId: key, groupName: chat.name, outgoing: true, video: false, state: GroupCallState.joining);
    roomNow.value = s;
    AppState.instance.changed();
    try {
      final d = await Api.instance.request('POST', '/v1/voice', {if (chat.groupId != null) 'groupId': key else 'to': key, 'callId': s.id});
      if (room != s) return;
      if (d['existing'] == true) {
        s = GroupCallSession(voice: true, chatKey: key, id: d['callId'] as String, groupId: key, groupName: chat.name, outgoing: false, video: false, state: GroupCallState.joining);
        roomNow.value = s;
      }
      await _join(s);
    } catch (e) {
      if (room != s) return;
      // The microphone was refused, or there is no network.
      await leaveRoom(reason: e is ApiException ? e.message : "Couldn't join the voice chat. Allow the microphone and check your internet.");
    }
  }

  Future<void> leaveRoom({String reason = ''}) async {
    final s = room;
    if (s == null) return;
    roomNow.value = null;
    s.state = GroupCallState.ended;
    s._beat?.cancel();
    s._levels?.cancel();
    s._tick?.cancel();
    final me = Api.instance.userId;
    final left = [...VoiceRooms.instance.peopleOf(s.chatKey)]..remove(me);
    VoiceRooms.instance.set(s.chatKey, s.id, left);
    unawaited(Api.instance.request('POST', '/v1/gcalls/${s.id}/leave').then((_) {}, onError: (_) {}));
    await CallKeeper.stop();
    await _silence(s);
    try {
      Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    if (reason.isNotEmpty) _say(reason);
  }

  Future<void> _silence(GroupCallSession s) async {
    try {
      for (final p in s.peers.values) {
        await p.pc?.close();
      }
      for (final t in s.local?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await s.local?.dispose();
    } catch (_) {}
  }

  void muteRoom() {
    final s = room;
    if (s == null) return;
    s.muted = !s.muted;
    _applyTracks(s);
    s.changed();
  }

  void _say(String t) {
    final ctx = navigatorKey.currentContext;
    if (ctx != null) ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(content: Text(t)));
  }

  /// Who is speaking: how loud each voice is now.
  Future<void> _listen(GroupCallSession s) async {
    final st = WidgetsBinding.instance.lifecycleState;
    if (!_on(s) || (st != null && st != AppLifecycleState.resumed)) return;
    final now = <String>{};
    for (final p in s.peers.values.toList()) {
      if (!p.connected || p.pc == null) continue;
      try {
        for (final r in await p.pc!.getStats()) {
          final loud = ((r.values['audioLevel'] as num?) ?? 0) > 0.02;
          if (!loud) continue;
          if (r.type == 'inbound-rtp') now.add(p.id);
          if (r.type == 'media-source' && !s.muted) now.add('me');
        }
      } catch (_) {}
    }
    if (!_on(s) || (now.length == s.speaking.length && now.containsAll(s.speaking))) return;
    s.speaking = now;
    s.changed();
  }

  // ------------------------------------------------------------------ controls
  void toggleMute() {
    final s = current;
    if (s == null) return;
    s.muted = !s.muted;
    _applyTracks(s);
    _tellState(s);
    s.changed();
  }

  void toggleSpeaker() {
    final s = current;
    if (s != null) _setSpeaker(s, !s.speaker);
  }

  void _setSpeaker(GroupCallSession s, bool on) {
    s.speaker = on;
    try {
      Helper.setSpeakerphoneOn(on);
    } catch (_) {}
    s.changed();
  }

  void toggleCamera() {
    final s = current;
    if (s == null) return;
    s.cameraOff = !s.cameraOff;
    _applyTracks(s);
    _tellState(s);
    s.changed();
  }

  Future<void> switchCamera() async {
    final t = current?.local?.getVideoTracks();
    if (t == null || t.isEmpty) return;
    try {
      await Helper.switchCamera(t.first);
    } catch (_) {}
  }

  /// Leaves the call (the call goes on for the others).
  /// [remote]: we never joined (declined / missed), so there is nothing to tell the server.
  Future<void> leave({String reason = '', bool remote = false, bool toast = false}) async {
    final s = current;
    if (s == null || s.state == GroupCallState.ended) return;
    final wasIncoming = s.state == GroupCallState.incoming;
    final dur = s.liveAt == null ? 0 : DateTime.now().difference(s.liveAt!).inSeconds;
    s.state = GroupCallState.ended;
    s.endReason = reason;
    s.changed();
    unawaited(Notifier.instance.stopRing());
    unawaited(CallKeeper.stop());
    s._ringTimer?.cancel();
    s._tick?.cancel();
    s._beat?.cancel();
    s._levels?.cancel();
    if (!remote) {
      unawaited(Api.instance.request('POST', '/v1/gcalls/${s.id}/leave').then((_) {}, onError: (_) {}));
    }
    try {
      for (final t in s.local?.getTracks() ?? <MediaStreamTrack>[]) {
        await t.stop();
      }
      await s.local?.dispose();
      for (final p in s.peers.values) {
        await p.pc?.close();
        p.view.srcObject = null;
      }
      s.localView.srcObject = null;
    } catch (_) {}
    try {
      Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    _log(s, missed: wasIncoming && reason != 'Declined' && reason != CallService.onComputer, seconds: dur);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (current == s) current = null;
    final nav = navigatorKey.currentState;
    if (nav != null && nav.canPop() && s.screenOpen) nav.pop();
    s.screenOpen = false;
    try {
      await s.localView.dispose();
      for (final p in s.peers.values) {
        if (p.viewReady) await p.view.dispose();
      }
    } catch (_) {}
    if (toast && reason.isNotEmpty && navigatorKey.currentContext != null) {
      ScaffoldMessenger.of(navigatorKey.currentContext!).showSnackBar(SnackBar(content: Text(reason)));
    }
  }

  void _open(GroupCallSession s) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    s.screenOpen = true;
    nav.push(MaterialPageRoute(builder: (_) => GroupCallScreen(session: s)));
  }

  void _replaceScreen(GroupCallSession s) {
    navigatorKey.currentState?.pushReplacement(MaterialPageRoute(builder: (_) => GroupCallScreen(session: s)));
  }

  void _log(GroupCallSession c, {required bool missed, required int seconds}) {
    final now = DateTime.now();
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final time = '$h:${now.minute.toString().padLeft(2, '0')} ${now.hour < 12 ? 'AM' : 'PM'}';
    final dur = seconds > 0 ? ' · ${seconds ~/ 60 > 0 ? '${seconds ~/ 60} min' : '$seconds sec'}' : '';
    final entry = CallLog(
      c.groupName,
      Messenger.initialsOf(c.groupName),
      c.groupId.codeUnits.fold<int>(0, (a, b) => a + b) % 7,
      missed ? CallKind.missed : (c.outgoing ? CallKind.outgoing : CallKind.incoming),
      c.video,
      '${missed ? 'Missed · ' : ''}Group · Today, $time$dur',
      peerId: 'g:${c.groupId}',
      at: now,
    );
    final s = AppState.instance;
    s.calls.insert(0, entry);
    s.changed();
    final uid = Api.instance.userId;
    if (uid == null) return;
    unawaited(SharedPreferences.getInstance().then((p) => p.setStringList('calls_$uid', [for (final e in s.calls.take(100)) jsonEncode(e.toJson())])));
  }
}
