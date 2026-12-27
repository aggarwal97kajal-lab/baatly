import 'dart:convert';
import 'dart:io';

import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/calls.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => throw const SocketException('offline');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Changes and ticks made offline wait on the phone', () async {
    HttpOverrides.global = _NoNetwork();
    SharedPreferences.setMockInitialValues({});
    final mine = Message(id: 'm1', text: 'helo', fromMe: true, time: DateTime.now(), status: MsgStatus.sent);
    final poll = Message(id: 'm2', text: '', fromMe: true, time: DateTime.now(), kind: MsgKind.poll, media: {'type': 'poll'});
    final theirs = [for (final x in ['t1', 't2']) Message(id: x, text: 'hi', fromMe: false, time: DateTime.now())];
    final chat = Chat(id: 'riya', name: 'Riya', initials: 'R', colorIndex: 0, peerId: 'riya', messages: [mine, poll, ...theirs]);
    AppState.instance.chats.add(chat);
    final ms = Messenger.instance;
    await ms.editMessage(chat, mine, 'hello');
    await ms.vote(chat, poll, [1]);
    ms.markRead(chat);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final p = await SharedPreferences.getInstance();
    final waiting = [for (final x in p.getStringList('controls_null') ?? const <String>[]) jsonDecode(x) as Map];
    expect([for (final x in waiting) (x['p'] as Map).keys.first], ['edit', 'vote']);
    final ticks = [for (final x in p.getStringList('receipts_null') ?? const <String>[]) jsonDecode(x) as Map];
    expect(ticks.single['ids'], ['t1', 't2']);
  });

  test('Only those who may edit a group can pin in it', () {
    Chat g(String who) => Chat(id: 'g', name: 'G', initials: 'G', colorIndex: 0, groupId: 'g', isGroup: true)
      ..admins.addAll(['boss'])
      ..editInfo = who;
    expect([for (final x in ['all', 'admins']) for (final u in ['boss', 'riya']) Messenger.mayPin(g(x), u)], [true, true, true, false]);
    expect(Messenger.mayPin(Chat(id: 'r', name: 'R', initials: 'R', colorIndex: 0, peerId: 'riya'), 'riya'), true);
  });

  test('A message that cannot be sent says so, also after a restart', () {
    final m = Message(id: 'x', text: 'hi', fromMe: true, time: DateTime.now(), status: MsgStatus.sending)..error = 'Only admins can send messages to this group.';
    expect(Message.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>).error, m.error);
  });

  test('A video call waits while BAATLY is not on screen, a voice call goes on', () {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (_) async => null);
    final cs = CallService.instance;
    CallSession call({bool video = true}) => cs.current = CallSession(id: 'c', peerId: 'p', peerName: 'Riya', outgoing: true, video: video, state: CallState.connected)
      ..connectedAt = DateTime.now()
      ..remoteVideo = video;
    var s = call();
    cs.onScreen(false);
    expect((s.held, s.stateText), (true, 'On hold'));
    cs.onScreen(true);
    expect((s.held, s.stateText), (false, '00:00'));
    s = call()..sharing = true;
    cs.onScreen(false);
    expect(s.held, false);
    s = call(video: false);
    cs.onScreen(false);
    expect(s.held, false);
    // They left: seen here too.
    cs.onEvent({'action': 'hold', 'callId': 'c', 'data': 'on'});
    expect((s.peerHeld, s.stateText), (true, 'On hold'));
    cs.onEvent({'action': 'hold', 'callId': 'c', 'data': 'off'});
    expect(s.peerHeld, false);
    cs.current = null;
  });
}
