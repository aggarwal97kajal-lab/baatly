import 'dart:io';

import 'package:baatly/data/bubble_lines.dart';
import 'package:baatly/data/messenger.dart';
import 'package:baatly/config.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/group_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('invite links are recognised, others are not', () {
    expect(inviteCode('$kDefaultApiBase/j/k7Qm2xAb9_Zq'), 'k7Qm2xAb9_Zq');
    expect(inviteCode('baatly://j/k7Qm2xAb9_Zq'), 'k7Qm2xAb9_Zq');
    expect(inviteCode(inviteLink('k7Qm2xAb9_Zq')), 'k7Qm2xAb9_Zq');
    for (final x in ['https://example.com/j/k7Qm2xAb9_Zq', '$kDefaultApiBase/u/k7Qm2xAb9_Zq', '$kDefaultApiBase/j/', 'baatly://u/k7Qm2xAb9_Zq', 'hello']) {
      expect(inviteCode(x), isNull, reason: x);
    }
  });

  test('stop sharing and tags survive a restart; one side turning off is not enough', () {
    final c = Chat(id: 'c', name: 'N', initials: 'N', colorIndex: 0)
      ..noShareMine = true
      ..noShareTheirs = true
      ..tags = {'u1': ('CA', 2)};
    final b = Chat.fromJson(c.toJson());
    expect([b.noShareMine, b.noShareTheirs, b.tags['u1']], [true, true, ('CA', 2)]);
    b.noShareMine = false;
    expect(b.noShare, isTrue);
    b.noShareTheirs = false;
    expect(b.noShare, isFalse);
  });

  test('the other phone understands on and off, and the last word counts', () {
    // What is sent when the switch is turned.
    for (final on in [true, false]) {
      final c = Messenger.controlIn({'nsh': on, 'ts': 5});
      expect(c, isNotNull);
      expect(c!['nsh'], on);
    }
    expect(Messenger.controlIn({'t': 'Hello', 'ns': 1}), isNull); // a message says it too, and stays a message
    final c = Chat(id: 'c', name: 'N', initials: 'N', colorIndex: 0);
    expect(c.heardNoShare(true, 100), isTrue);
    expect(c.noShare, isTrue);
    expect(c.heardNoShare(true, 110), isFalse); // said again: no second line
    expect(c.heardNoShare(false, 120), isTrue);
    expect(c.heardNoShare(true, 115), isFalse); // late, from before
    expect(c.noShare, isFalse);
  });

  // Each instruction one phone sends must be one the other phone knows.
  test('no instruction is sent that nobody reads', () {
    final src = File('lib/data/messenger.dart').readAsStringSync();
    final sent = RegExp(r"_(?:sendPayload|tell)\(chat, (?:_newId\(\), )?\{'(\w+)'").allMatches(src).map((m) => m[1]!).toSet();
    expect(sent, containsAll(['vz', 'nsh', 'edit']));
    expect(sent.difference({...controlKeys, 'tpc'}), isEmpty);
  });
}
