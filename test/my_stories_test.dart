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
}
