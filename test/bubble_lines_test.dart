import 'dart:convert';

import 'package:baatly/data/bubble_lines.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pic = base64Encode([1, 2, 3]);
  Map<String, dynamic> saved(Message m) => jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>;
  Message msg(String id, String t, {bool me = false, MsgKind kind = MsgKind.text, Map<String, dynamic>? md, int min = 0}) =>
      Message(id: id, text: t, fromMe: me, time: DateTime(2026, 1, 1, 17, min), kind: kind, media: md, status: MsgStatus.read);

  test('A story reply shows which story', () {
    final l = bubbleLine(saved(msg('a', 'wow', md: {'sr': {'n': 'Suraj', 't': 'Photo', 'th': pic, 'id': 's1'}})), storyPath: (id) => id == 's1' ? '/x.jpg' : null);
    expect(l['text'], 'wow');
    expect(l['quote'], {'title': 'You · Story', 'text': 'Photo', 'open': 'story:s1', 'path': '/x.jpg', 'pic': [1, 2, 3]});
    expect(bubbleLine(saved(msg('b', '😍', me: true, md: {'sr': {'n': 'Neha', 't': '', 'id': 's2'}})))['quote'], containsPair('title', 'Neha · Story'));
  });

  test('A mention, a reply, a topic, a photo and a call', () {
    expect(bubbleLine(saved(msg('a', '', md: {'mention': {'id': 's', 't': '', 'th': pic}})))['mention'], containsPair('title', 'Mentioned you in their story'));
    final r = bubbleLine(saved(msg('b', '↪ Did you eat?\nYes', me: true)..topic = 'g'), topics: {'g': Topic('g', 'Goa', 0)});
    expect([r['quote'], r['text'], r['topic'], r['tick'], r['time']], [{'text': 'Did you eat?'}, 'Yes', 'Goa', 3, '5:00']);
    final p = bubbleLine(saved(msg('c', '', kind: MsgKind.image, md: {'type': 'image', 'thumb': pic, 'w': 100, 'h': 100})));
    expect(p['photo'], {'ratio': 1.0, 'rot': 0, 'pic': [1, 2, 3]});
    expect(bubbleLine(saved(msg('d', '', kind: MsgKind.image, md: {'type': 'image', 'thumb': pic, 'once': true})))['photo'], null);
    expect((bubbleLine(saved(msg('e', '', kind: MsgKind.call, md: {'missed': true})))['card'] as Map)['title'], 'Missed voice call');
    for (final k in MsgKind.values) {
      expect(bubbleLine(saved(msg('k', 'x', kind: k)))['id'], 'k'); // none of them breaks it
    }
  });

  test('A reaction sits on its message, not in a line of its own', () {
    final rx = pushedMessage({'rx': {'m': 'a', 'e': '🙏'}}, 'p1', 'u1', 5);
    final story = pushedMessage({'t': 'wow', 'ts': DateTime(2026, 1, 1, 18).millisecondsSinceEpoch, 'md': {'sr': {'id': 's'}}, 'tp': {'i': 'g', 'n': 'Goa', 'c': 0}}, 'p2', 'u1', 5);
    final back = [for (final x in [rx, story, story]) (jsonDecode(jsonEncode(x)) as Map).cast<String, dynamic>()];
    final l = bubbleMessages([saved(msg('a', 'Sahi kaha', me: true))], back);
    expect([for (final x in l) x['id']], ['a', 'p2']);
    expect(bubbleLine(l.first)['react'], '🙏');
    expect(bubbleLine(l.last)['topic'], 'Goa');
    expect(bubbleMessages([], back), hasLength(1));
  });

  test('A pushed photo is a photo, and vanish mode gives nothing away', () {
    final p = pushedMessage({'t': '', 'md': {'type': 'image', 'thumb': pic}}, 'p', 'u', 1);
    expect(bubbleLine((jsonDecode(jsonEncode(p)) as Map).cast<String, dynamic>())['photo'], isNotNull);
    expect(pushedMessage({'vm': 1, 't': 'secret', 'md': {}}, 'p', 'u', 1), {'id': 'p', 't': 'New message', 'me': false, 'at': 1, 'f': 'u'});
  });

  test('Ticks in the bubble follow the receipts', () {
    final mine = [for (final id in ['a', 'b', 'c']) {'id': id, 'me': true, 's': 1}, {'id': 'x', 'me': false}];
    final got = [
      {'from': 'n', 'msgIds': ['a', 'b'], 'status': 'delivered'},
      {'from': 'n', 'msgIds': ['a'], 'status': 'read'},
    ];
    expect(bubbleTicks(mine, got), {'a': 3, 'b': 2, 'c': 1});
    expect(bubbleTicks(mine, got, seen: false), {'a': 2, 'b': 2, 'c': 1}, reason: 'read receipts are off');
    expect(bubbleTicks([{'id': 'a', 'me': true, 's': 3}], const []), {'a': 3});
    // A group: only when everyone has it, also counting whom the chat knew already.
    expect(bubbleTicks(mine, got, others: {'n', 'm'}), {'a': 1, 'b': 1, 'c': 1});
    expect(bubbleTicks([{'id': 'a', 'me': true, 's': 1, 'db': ['m'], 'rb': ['m']}], got, others: {'n', 'm'}), {'a': 3});
  });

  test('Never an empty shape with only a time in it', () {
    final old = {'id': 'e', 't': '', 'me': false, 'at': 1};
    expect(emptyMessage(old), true);
    expect(bubbleMessages([old, saved(msg('a', 'hi'))], []).map((x) => x['id']), ['a']);
    expect(Chat.fromJson({'id': 'c', 'name': 'N', 'initials': 'N', 'color': 0, 'msgs': [old, saved(msg('a', 'hi'))]}).messages.map((m) => m.id), ['a']);
    expect(bubbleLine({'id': 'n', 't': '', 'me': false, 'at': 1, 'md': {'new': 1}})['text'], 'Open BAATLY to see this message');
    expect((bubbleLine({'id': 'c', 't': '', 'me': false, 'at': 1, 'md': {'phone': '1', 'name': 'Neha'}})['card'] as Map)['title'], 'Neha');
    // A call is said once.
    final call = bubbleLine(saved(msg('v', 'Video call', me: true, kind: MsgKind.call, md: {'v': true})));
    expect([(call['card'] as Map)['title'], (call['card'] as Map)['sub'], call['text']], ['Video call', 'No answer', null]);
  });

  test('Each day has its name', () {
    Map<String, Object?> at(int d, int h) => {'id': '$d-$h', 'ts': DateTime(2026, 12, d, h).millisecondsSinceEpoch};
    final now = DateTime(2026, 12, 27, 18);
    expect([for (final l in bubbleDays([at(25, 6), at(26, 2), at(26, 6), at(27, 9)], now)) l['pill'] ?? l['id']], ['25 Dec', '25-6', 'Yesterday', '26-2', '26-6', 'Today', '27-9']);
    expect(bubbleDays([at(27, 9)], now), hasLength(1));
  });

  test('Who saw a later message saw the ones before it', () {
    final mine = [for (final id in ['a', 'b', 'c']) {'id': id, 'me': true, 's': id == 'b' ? 3 : 1}, {'id': 'w', 'me': true, 's': 0}];
    expect(bubbleTicks(mine, const []), {'a': 3, 'b': 3, 'c': 1, 'w': 0});
    expect(bubbleTicks(mine, const [], others: {'n'}), {'a': 1, 'b': 3, 'c': 1, 'w': 0});
    final all = [for (final id in ['a', 'b', 'c']) msg(id, id, me: true)..status = MsgStatus.sent];
    all[0].topic = 'g';
    Messenger.sawEarlier(all, {'c'});
    expect([for (final m in all) m.status], [MsgStatus.sent, MsgStatus.read, MsgStatus.sent]);
  });
}
