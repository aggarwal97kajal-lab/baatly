import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/group_calls.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/data/voice_rooms.dart';
import 'package:baatly/screens/call/voice_ui.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final rooms = VoiceRooms.instance, calls = GroupCallService.instance;
  final group = Chat(id: 'g', name: 'Nukkad Team', initials: 'N', colorIndex: 1, about: '', groupId: 'g1', isGroup: true);
  final two = Chat(id: 's', name: 'Shivani Rao', initials: 'S', colorIndex: 2, about: '', peerId: 'p1');
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    rooms.clear();
    calls.roomNow.value = null;
  });

  test('Who is in a voice chat, as the chat list says it', () {
    expect(rooms.line(group), null);
    rooms.onState({'chat': 'g1', 'callId': 'grp-1', 'people': ['a']});
    expect(rooms.line(group), 'Voice chat, 1 person');
    rooms.onState({'chat': 'g1', 'callId': 'grp-1', 'people': ['a', 'b']});
    rooms.onState({'chat': 'p1', 'callId': 'grp-2', 'people': ['p1']});
    expect([rooms.line(group), rooms.line(two)], ['Voice chat, 2 people', 'Voice chat, Shivani is here']);
    rooms.onState({'chat': 'g1', 'callId': 'grp-0', 'people': []});
    expect(rooms.inside(group), ['a', 'b'], reason: 'the end of an older one');
    rooms.onState({'chat': 'g1', 'callId': 'grp-1', 'people': []});
    expect(rooms.line(group), null);
    group.left = true;
    rooms.onState({'chat': 'g1', 'callId': 'grp-3', 'people': ['a']});
    expect(rooms.inside(group), isEmpty, reason: 'I am no longer in this group');
    group.left = false;
  });

  testWidgets('In the chat: Join, then who speaks, and mic', (t) async {
    Widget app() => MaterialApp(theme: AppTheme.light(paletteAt(0)), home: MediaQuery(data: const MediaQueryData(size: Size(400, 800), disableAnimations: true), child: Scaffold(body: Column(children: [VoiceBar(chat: two)]))));
    await t.pumpWidget(app());
    expect(find.text('Voice chat'), findsNothing);
    rooms.set('p1', 'grp-2', ['p1']);
    await t.pumpAndSettle();
    expect(find.text('Shivani is here'), findsOneWidget);
    expect(find.text('Join'), findsOneWidget);
    final s = GroupCallSession(voice: true, chatKey: 'p1', id: 'grp-2', groupId: 'p1', groupName: 'Shivani Rao', outgoing: false, video: false, state: GroupCallState.live);
    calls.roomNow.value = s;
    await t.pumpAndSettle();
    expect(find.text("You're in"), findsOneWidget);
    expect(find.text('Waiting for others'), findsOneWidget);
    s.peers['p1'] = GroupPeer('p1')..connected = true;
    s.speaking = {'me'};
    s.changed();
    await t.pump();
    expect(find.text('You are speaking'), findsOneWidget);
    await t.tap(find.byTooltip('Turn mic off'));
    s.speaking = {};
    s.changed();
    await t.pump();
    expect(s.muted, true);
    expect(find.text('Your mic is off'), findsOneWidget);
    expect(calls.busy, false, reason: 'a real call can still ring');
    calls.roomNow.value = null;
    rooms.set('p1', 'grp-2', []);
    await t.pumpAndSettle();
    expect(find.text("You're in"), findsNothing);
    AppState.instance.changed();
  });
}
