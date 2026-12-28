import 'package:baatly/data/bubble_lines.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/data/notifier.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final shown = <Map>[], cancelled = <int>[], bubble = <MethodCall>[];
  final tray = <int>{};
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues({});
    shown.clear();
    cancelled.clear();
    bubble.clear();
    tray.clear();
    m.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (c) async {
      switch (c.method) {
        case 'show':
          shown.add(c.arguments as Map);
          tray.add((c.arguments as Map)['id'] as int);
        case 'cancel':
          final a = c.arguments;
          final id = a is Map ? a['id'] as int : a as int;
          cancelled.add(id);
          tray.remove(id);
        case 'initialize':
          return true;
        case 'getActiveNotifications':
          return [for (final id in tray) {'id': id, 'channelId': 'messages'}];
        case 'getNotificationChannels':
          return const [];
      }
      return null;
    });
    m.setMockMethodCallHandler(const MethodChannel('baatly/bubble'), (c) async {
      bubble.add(c);
      return c.method == 'dress' ? true : null;
    });
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  List lines() => ((shown.last['platformSpecifics'] as Map)['styleInformation'] as Map)['lines'] as List;
  Future<void> say(String t, [Map<String, Object?> look = const {}]) => Notifier.instance.showStyled('asha', 'Asha', t, look);
  Future<void> gone(String t, {String from = 'asha'}) => Notifier.instance.showFromPush({'type': 'gone', 'chat': 'asha', 'fromId': from, 'msgId': 'x${t.hashCode}'});

  test('Deleted for everyone: only that line leaves the notification', () async {
    for (final t in ['one', 'two', 'three']) {
      await say(t);
    }
    expect(lines(), ['one', 'two', 'three']);
    await gone('two', from: 'someone-else');
    expect(lines(), ['one', 'two', 'three'], reason: 'only its sender can');
    await gone('two');
    expect(lines(), ['one', 'three']);
    expect((shown.last['platformSpecifics'] as Map)['silent'], true);
    expect(cancelled, isEmpty);
    await gone('three');
    expect(lines(), ['one']);
    await gone('one');
    expect(tray, isEmpty);
    await say('four');
    expect(lines(), ['four']);
  });

  test('Deleted while it was being shown, or before: it is never there', () async {
    await say('one');
    await Future.wait([say('two'), gone('two')]);
    expect(lines(), ['one']);
    await gone('three');
    await say('three');
    expect(lines(), ['one']);
  });

  test('A style: its own sound from the phone, its vibration from BAATLY, once', () async {
    await say('hi', {'style': const NotifStyle(color: 1, who: 'd', sound: 2, vibration: 1).toJson()});
    final a = shown.last['platformSpecifics'] as Map;
    expect([a['channelId'], a['sound'], a['enableVibration'], a['silent']], ['messages_sound2_own', 'bb_bell', false, true]);
    expect((bubble.firstWhere((c) => c.method == 'dress').arguments as Map)['alert'], true);
    expect((bubble.firstWhere((c) => c.method == 'buzz').arguments as Map)['vibration'], NotifStyle.vibrations[1].$2);
    bubble.clear();
    await say('bye', {'style': const NotifStyle(sound: 1).toJson()});
    expect([(shown.last['platformSpecifics'] as Map)['channelId'], (shown.last['platformSpecifics'] as Map)['silent']], ['messages_sound1', false]);
    await gone('bye');
    expect(bubble.where((c) => c.method == 'buzz'), isEmpty);
  });

  test('In the bubble it says so, for its sender only', () {
    final saved = [{'id': 'a', 't': 'x', 'me': false, 'at': 1, 'f': 'n'}, {'id': 'b', 't': 'y', 'me': false, 'at': 2}, {'id': 'c', 't': 'z', 'me': true, 'at': 3}];
    final all = bubbleMessages(saved, const [], gone: {'n|b', 'm|a', 'n|c'}, peer: 'n');
    expect([for (final x in all) bubbleLine(x)['text']], ['x', 'This message was deleted', 'z']);
  });
}
