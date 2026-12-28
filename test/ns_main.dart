import 'dart:io';
import 'package:baatly/data/models.dart';
import 'package:baatly/data/notifier.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('BAATLY')))));
  try {
    final n = Notifier.instance;
    final f = File('${(await getTemporaryDirectory()).path}/p.webp');
    final b = await rootBundle.load('assets/brand/sleeping.webp');
    await f.writeAsBytes(b.buffer.asUint8List());
    await n.init();
    Future<void> w(int s) => Future<void>.delayed(Duration(seconds: s));
    await w(8);

    Map<String, Object?> look(NotifStyle? st, [int c = 1]) => {'photo': c == 1 ? f.path : null, 'initials': 'S', 'color': c, if (st != null) 'style': st.toJson()};
    Future<void> say(String nr, String who, String name, String t, Map<String, Object?> l) async {
      print('NS $nr');
      await n.showStyled(who, name, t, l);
      await w(5);
    }
    Future<void> gone(String nr, String who, String t) async {
      print('NS $nr');
      await n.showFromPush({'type': 'gone', 'chat': who, 'fromId': who, 'msgId': 'x${t.hashCode}'});
      await w(4);
    }
    const all = NotifStyle(color: 3, who: 'd', vibration: 1, sound: 2);
    await say('1a plain, first', 'u7', 'First', 'Nothing before me', look(null, 5));
    await say('1b plain, second', 'u8', 'Second', 'One before me', look(null, 5));
    await n.clear('u7');
    await n.clear('u8');
    await say('1 panel+bell+heartbeat', 'u1', 'Shivani', 'Reached safely!', look(all));
    await say('2 again same chat', 'u1', 'Shivani', 'Wrong message, sorry', look(all));
    await say('3 again same chat', 'u1', 'Shivani', 'Call me at 8', look(all));
    await say('4 only chime', 'u2', 'Rakesh', 'On my way', look(const NotifStyle(sound: 1), 3));
    await say('5 only long vibration', 'u3', 'Neha', 'Lunch?', look(const NotifStyle(vibration: 3), 4));
    await say('6 plain', 'u4', 'Plain', 'No style here', look(null, 5));
    print('NS shot-before');
    await w(10);
    await gone('7 gone middle', 'u1', 'Wrong message, sorry');
    await gone('8 gone only one', 'u2', 'On my way');
    await say('9 plain after', 'u4', 'Plain', 'Again', look(null, 5));
    print('NS shot-after');
    await w(8);
    print('NS done');
  } catch (e, st) {
    print('NS error $e $st');
  }
}
