import 'dart:convert';

import 'package:baatly/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Chat chat() => Chat(id: 'c', name: 'Shivani', initials: 'S', colorIndex: 0, peerId: 'p', messages: [
      for (final i in ['a', 'b', 'c']) Message(id: i, text: i, fromMe: false, time: DateTime(2026)),
    ]);

void main() {
  test('A message brings its topic along, once', () {
    final c = chat();
    expect(c.takeTopic({'i': 'g', 'n': 'Goa trip', 'c': 1}), 'g');
    expect(c.takeTopic({'i': 'g', 'n': 'Old name', 'c': 1}), 'g');
    expect(c.liveTopics.single.name, 'Goa trip');
    expect(c.takeTopic(null), null);
    expect(c.takeTopic({'i': '', 'n': 'x'}), null);
    expect(c.takeTopic({'i': 'z', 'n': '  '}), null);
  });

  test('The newest name wins, and a deleted topic stays deleted', () {
    final c = chat();
    c.applyTopic({'op': 'set', 'i': 'g', 'n': 'Goa', 'c': 0, 'a': 20});
    c.applyTopic({'op': 'set', 'i': 'g', 'n': 'Late news', 'c': 0, 'a': 10});
    expect(c.topicById('g')!.name, 'Goa');
    c.applyTopic({'op': 'mv', 'i': 'g', 'n': 'Goa', 'c': 0, 'm': ['a', 'b', 'zz']});
    expect([for (final m in c.messages) m.topic], ['g', 'g', null]);
    c.applyTopic({'op': 'mv', 'm': ['b']});
    expect(c.messages[1].topic, null);
    c.openTopic = 'g';
    c.applyTopic({'op': 'del', 'i': 'g'});
    expect(c.openTopic, null);
    expect(c.messages, hasLength(3));
    c.takeTopic({'i': 'g', 'n': 'Goa', 'c': 0}); // from a phone that hasn't heard yet
    expect(c.liveTopics, isEmpty);
  });

  test('Topics are still there after a restart', () {
    final c = chat()
      ..applyTopic({'op': 'set', 'i': 'g', 'n': 'Goa', 'c': 3, 'a': 5})
      ..applyTopic({'op': 'mv', 'i': 'g', 'n': 'Goa', 'c': 3, 'm': ['a']});
    final back = Chat.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
    expect(back.topicById('g')!.name, 'Goa');
    expect(back.topicById('g')!.color, 3);
    expect(back.messages.first.topic, 'g');
  });
}
