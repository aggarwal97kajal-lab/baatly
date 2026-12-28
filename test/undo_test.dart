import 'dart:convert';
import 'dart:io';

import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/e2e.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Everything goes to the small server in this test.
class _Here extends HttpOverrides {
  final int port;
  _Here(this.port);
  bool offline = false;
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..connectionFactory = (_, __, ___) => offline ? throw const SocketException('offline') : Socket.startConnect('127.0.0.1', port);
}

void main() {
  test('Undo time: kept by the server, taken back, or sent', () async {
    SharedPreferences.setMockInitialValues({});
    final kept = <String, Map>{}; // what waits on the server
    final asked = <String>[];
    final theirs = E2E.detached(), pair = await X25519().newKeyPair();
    await theirs.useKeyPair(pair);
    await E2E.instance.useKeyPair(await X25519().newKeyPair());
    final server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) async {
      final p = r.uri.path, body = await utf8.decoder.bind(r).join();
      Object out = {'ok': true};
      if (r.method != 'GET') asked.add('${r.method} $p');
      if (p == '/v1/users/riya') out = {'user': {'id': 'riya', 'name': 'Riya', 'x25519': theirs.publicKey}};
      if (p == '/v1/scheduled' && r.method == 'POST') {
        final b = jsonDecode(body) as Map;
        kept['${b['id']}'] = b;
      }
      if (p == '/v1/scheduled' && r.method == 'GET') out = {'items': [for (final k in kept.keys) {'id': k}]};
      if (p.startsWith('/v1/scheduled/') && r.method == 'DELETE') out = {'ok': true, 'existed': kept.remove(p.split('/').last) != null};
      r.response
        ..persistentConnection = false
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(out));
      await r.response.close();
    });
    final net = _Here(server.port);
    HttpOverrides.global = net;
    final ms = Messenger.instance, s = AppState.instance..undoSeconds = 5;
    final chat = Chat(id: 'riya', name: 'Riya', initials: 'R', colorIndex: 0, peerId: 'riya');
    s.chats.add(chat);
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(ok(), true);
    }

    // Taken back: it never went anywhere.
    ms.send(chat, 'oops');
    final a = chat.messages.single;
    expect(Messenger.undoLeft(a).inMilliseconds, greaterThan(4000));
    await until(() => a.media?['uq'] == 1);
    final b = kept[a.id]!;
    expect(b['after'], inInclusiveRange(2500, 5000));
    final plain = await theirs.open((b['body'] as Map)['body'] as String, E2E.instance.publicKey);
    expect(plain['t'], 'oops');
    expect(plain.containsKey('md'), false); // notes for this phone stay here
    // Closed and opened again meanwhile: still taken back.
    expect(Message.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>).media, {'un': a.media!['un'], 'uq': 1});
    expect(await ms.undoSend(chat, a), true);
    expect(chat.messages, isEmpty);
    expect(kept, isEmpty);

    // Too late: the server has just sent it.
    ms.send(chat, 'late');
    final c = chat.messages.single;
    await until(() => c.media?['uq'] == 1);
    kept.clear();
    expect(await ms.undoSend(chat, c), false);
    expect(chat.messages.single.text, 'late');

    // Offline: it waits here, can be taken back, and otherwise goes on like any message.
    net.offline = true;
    ms.send(chat, 'no net');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final d = chat.messages.last;
    expect(d.media?['uq'], null);
    expect(await ms.undoSend(chat, d), true);
    ms.send(chat, 'no net 2');
    final e = chat.messages.last;
    await until(() => e.media == null);
    expect((e.status, e.error), (MsgStatus.sending, null));

    // Off: nothing waits.
    net.offline = false;
    s.undoSeconds = 0;
    asked.clear();
    ms.send(chat, 'now');
    await until(() => chat.messages.last.status == MsgStatus.sent);
    expect(asked, contains('POST /v1/messages'));
    expect(asked, isNot(contains('POST /v1/scheduled')));
    await server.close(force: true);
    HttpOverrides.global = null;
  }, timeout: const Timeout(Duration(seconds: 60)));
}
