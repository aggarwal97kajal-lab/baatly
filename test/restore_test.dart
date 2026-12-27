import 'package:baatly/data/bubble_lines.dart';
import 'package:baatly/data/media.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Message m(String id, int min) => Message(id: id, text: id, fromMe: false, time: DateTime(2026, 12, 1, 10, min));
  Chat c(String peer, List<Message> l) => Chat(id: peer, name: peer, initials: 'X', colorIndex: 0, peerId: peer, messages: l);
  List<String> ids(Chat c) => [for (final x in c.messages) x.id];

  test('A restore keeps the old chats and what arrived while it ran', () {
    final backup = [c('riya', [m('old1', 1), m('both', 2)]), c('aman', [m('a', 1)])];
    final now = [c('riya', [m('both', 2), m('new', 30)])..unread = 1, c('neha', [m('n', 31)])];
    final r = Messenger.mergeBackup(backup, now);
    expect({for (final x in r) x.peerId: ids(x)}, {
      'riya': ['old1', 'both', 'new'],
      'aman': ['a'],
      'neha': ['n'],
    });
    expect(r.first.unread, 1);
    // Onto an empty phone: simply the backup.
    expect(Messenger.mergeBackup([c('riya', [m('old1', 1)])], []).map(ids), [['old1']]);
  });

  test('Names from another phone never leave their folder', () {
    expect([for (final x in ['aZ09_-', '../chats_x', 'a/b', '', null, 5, 'x' * 65]) safeId(x)], [true, false, false, false, false, false, false]);
    expect([for (final x in ['photo.JPG', 'a.b.pdf', 'x./../../y', 'x.jpg/../z', 'none', 'x.']) MediaFiles.ext(x)], ['jpg', 'pdf', '', '', '', '']);
  });
}
