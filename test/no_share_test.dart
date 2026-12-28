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
}
