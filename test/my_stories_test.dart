import 'dart:convert';

import 'package:baatly/data/models.dart';
import 'package:baatly/data/status_service.dart';
import 'package:flutter_test/flutter_test.dart';

StatusSlide s(int minute, [String? id]) => StatusSlide.text('$minute', 0, at: DateTime(2026, 1, 1, 0, minute), remoteId: id);

void main() {
  test('Stories posted while the list is loading stay on screen', () {
    final old = s(1, 'a');
    final sending = s(2), sent = s(3, 'c');
    expect(StatusService.mergeMine([old], {old}, [old, sending, sent]), [old, sending, sent]);
  });

  test('One that finished uploading meanwhile is not there twice', () {
    final mine = s(2, 'b'); // no id yet when the list was asked for
    expect(StatusService.mergeMine([s(2, 'b')], {}, [mine]), [mine]);
    // Nor lost when the answer is from before it arrived.
    expect(StatusService.mergeMine([], {}, [mine]), [mine]);
  });

  test('One deleted meanwhile does not come back, an expired one goes', () {
    final deleted = s(1, 'a'), expired = s(2, 'b'), other = s(3, 'c');
    expect(StatusService.mergeMine([deleted, other], {deleted, expired}, [expired]), [other]);
  });

  test('Saved stories come back, without old ones and lost photos', () {
    final now = DateTime(2026, 1, 2);
    StatusSlide photo(String p, int hours) => StatusSlide.photo(p, caption: 'hi', at: now.subtract(Duration(hours: hours)), remoteId: p);
    final others = [
      StatusItem('Neha', 'N', 1, '', [photo('kept', 3)..liked = true, photo('lost', 2)], ownerId: 'n'),
      StatusItem('Aarav', 'A', 2, '', [photo('kept2', 25)], ownerId: 'a'),
    ];
    final d = jsonDecode(jsonEncode(StatusService.stored(others, [photo('mine', 1)..likes = 2, StatusSlide.text('sending', 0)]))) as Map<String, dynamic>;
    final (o, m) = StatusService.readStored(d, now, (p) => p != 'lost');
    expect(o.single.name, 'Neha');
    expect(o.single.slides.single.liked, true);
    expect(o.single.slides.single.caption, 'hi');
    expect(m.single.likes, 2);
  });
}
