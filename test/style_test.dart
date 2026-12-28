import 'package:baatly/data/day_profile.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/settings/dynamic_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('notification style survives a restart, and odd values do no harm', () {
    const s = NotifStyle(color: 3, who: 'd', vibration: 1, sound: 2, hideName: true);
    final b = Chat.fromJson((Chat(id: 'c', name: 'N', initials: 'N', colorIndex: 0)..notif = s).toJson()).notif!;
    expect([b.color, b.who, b.vibration, b.sound, b.hideName], [3, 'd', 1, 2, true]);
    final odd = NotifStyle.fromJson({'c': 99, 'w': 'zz', 'v': -4, 's': 50})!;
    expect([odd.color, odd.who, odd.vibration, odd.sound], [NotifStyle.colors.length - 1, '', 0, NotifStyle.sounds.length - 1]);
    expect(const NotifStyle().plain, isTrue);
    expect(const NotifStyle(who: 'b').panel, isTrue);
  });

  test('night runs over midnight; clock text', () {
    final n = DaySlot('Sleeping', 1320, 360);
    expect([1319, 1320, 0, 359, 360].map(n.holds), [false, true, true, true, false]);
    expect([0, 360, 570, 720, 1320].map(clockText), ['12 AM', '6 AM', '9:30 AM', '12 PM', '10 PM']);
  });
}
