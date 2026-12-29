import 'dart:convert';
import 'dart:io';

import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/e2e.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/data/web_link.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The browser's encryption (website/public/js/crypto.js) and the phone's must understand each other.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final v = jsonDecode(File('test/web_vectors.json').readAsStringSync()) as Map<String, dynamic>;
  String b64u(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  Future<E2E> who(String seed) async {
    final e = E2E.detached();
    await e.useKeyPair(await X25519().newKeyPairFromSeed(base64Decode(seed)));
    return e;
  }

  test('a message written in the browser opens on the phone', () async {
    final a = await who(v['seedA'] as String), b = await who(v['seedB'] as String);
    expect([a.publicKey, b.publicKey], [v['pubA'], v['pubB']]);
    expect(await b.open(v['sealed'] as String, a.publicKey), v['msg']);
    expect(await b.unlock(base64Decode(v['blob'] as String), base64Decode(v['key'] as String)), base64Decode(v['data'] as String));
  });

  test('the code on the computer proves which browser it is', () async {
    expect(await WebLink.tagOf(v['code'] as String, v['pubB'] as String), v['tag']);
    expect(await WebLink.tagOf('BX4K7M2Q', v['pubB'] as String), isNot(v['tag']));
  });

  test('what the phone writes for the browser (checked by website/test)', () async {
    final b = await who(v['seedB'] as String);
    final sealed = await b.seal({'t': 'Theek hai 🙏'}, v['pubA'] as String);
    final eph = await X25519().newKeyPair();
    final ephPub = (await eph.extractPublicKey()).bytes, to = base64Url.decode('${v['pubA']}=');
    final box = await AesGcm.with256bits().encrypt(utf8.encode('{"uid":"me"}'), secretKey: await WebLink.boxKey(eph, to, ephPub, to));
    final blob = await E2E.lockWith(gzip.encode(utf8.encode('{"m":{}}')), base64Decode(v['key'] as String));
    // ignore: avoid_print
    print('VEC${jsonEncode({'sealed': sealed, 'eph': b64u(ephPub), 'box': b64u([...box.nonce, ...box.cipherText, ...box.mac.bytes]), 'blob': b64u(blob)})}VEC');
  });

  test('a computer linked before there could be two is still known', () {
    final old = LinkedComputer.fromJson({'d': 'Chrome on Windows', 'k': base64Encode([1, 2, 3]), 'n': 2, 'of': 4, 'at': 99});
    expect([old.id, old.device, old.desktop, old.key, old.syncing, old.done, old.until], ['', 'Chrome on Windows', false, [1, 2, 3], 0.5, false, 99]);
    final now = LinkedComputer.fromJson(jsonDecode(jsonEncode(LinkedComputer('s1', 'BAATLY for Windows', true, [9], next: 4, total: 4, until: 5).toJson())) as Map<String, dynamic>);
    expect([now.id, now.desktop, now.done, now.syncing], ['s1', true, true, null]);
  });

  test('only codes of BAATLY Web are taken', () {
    final pub = 'A' * 43;
    expect(WebLink.parseQr('baatly-web:1:abcdefgh1234:$pub'), ('abcdefgh1234', pub));
    for (final bad in [null, '', 'https://evil.example', 'baatly-web:1:abcdefgh1234:short', 'baatly-web:2:abcdefgh1234:$pub', 'x baatly-web:1:abcdefgh1234:$pub']) {
      expect(WebLink.parseQr(bad), null);
    }
  });

  test('locked chats, view-once files and notes for this phone stay here', () {
    final c = Chat(id: 'p1', name: 'Rakesh', initials: 'R', colorIndex: 0, about: '', peerId: 'p1')..locked = true;
    expect(WebLink.meta(c), {'id': 'p1', 'hide': 1, 'peer': 'p1'});
    c.locked = false;
    expect(WebLink.meta(c)['name'], 'Rakesh');
    Message m(Map<String, dynamic> md) => Message(id: 'm1', text: 'hi', fromMe: false, time: DateTime(2026), kind: MsgKind.image, media: md)..mediaPath = '/data/x.jpg';
    expect(WebLink.wire(m({'type': 'image', 'once': true, 'id': 'secret', 'k': 'key'}))!['md'], {'type': 'image', 'once': true});
    final j = WebLink.wire(m({'type': 'image', 'id': 'f', 'k': 'key', 'dn': 1}))!;
    expect(j['md'], {'type': 'image', 'id': 'f', 'k': 'key'});
    expect(j.containsKey('mp'), false);
    expect(WebLink.wire(m({'type': 'image', 'un': 5})), null);
  });

  test('what I do with a chat on the computer happens here too', () async {
    final s = AppState.instance;
    Message m(String id) => Message(id: id, text: id, fromMe: false, time: DateTime(2026));
    final c = Chat(id: 'do1', name: 'Rakesh', initials: 'R', colorIndex: 0, peerId: 'do1', messages: [m('a'), m('b'), m('c')]);
    s.chats.add(c);
    Future<void> does(String a, Object? v, [Map<String, dynamic> x = const {}]) => WebLink.instance.does({'k': 'do', 'a': a, 'c': 'do1', 'v': v, ...x});
    await does('fav', true);
    await does('top', true);
    await does('dis', 604800);
    await does('dis', 5); // not one of the choices
    await does('theme', 2);
    await does('list', true, {'n': 'Office'});
    await does('star', true, {'m': ['a', 'b']});
    await does('rm', true, {'m': ['b']});
    expect([c.favourite, c.pinned, c.disappear, c.themePalette, c.lists, s.chatLists.contains('Office')], [true, true, 604800, 2, {'Office'}, true]);
    expect([for (final x in c.messages) (x.id, x.starred)], [('a', true), ('c', false)]);
    await does('mute', -1);
    expect(c.mutedForever, true);
    await does('mute', 0);
    expect(c.muted, false);
    await does('theme', 9999);
    expect(c.themePalette, null);
    await does('rr', false);
    expect(s.readReceipts, false);
    s.readReceipts = true;
    await does('clear', true);
    expect(c.messages, isEmpty);
    await does('lock', true);
    expect([c.locked, WebLink.meta(c)], [true, {'id': 'do1', 'hide': 1, 'peer': 'do1'}]);
    // A chat that isn't here: nothing happens.
    await WebLink.instance.does({'a': 'clear', 'c': 'other', 'v': true});
    s.chats.remove(c);
  });
}
