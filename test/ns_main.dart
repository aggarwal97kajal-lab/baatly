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
    print('NS 1');
    await n.showStyled('u1', 'Shivani', 'Reached safely!', {'photo': f.path, 'initials': 'S', 'color': 1, 'style': const NotifStyle(color: 3, who: 'd', vibration: 1, sound: 2).toJson()});
    await w(14);
    print('NS 2');
    await n.showStyled('u2', 'Rakesh', 'On my way to the office', {'photo': null, 'initials': 'R', 'color': 3, 'style': const NotifStyle(color: 1, who: 'b').toJson()});
    await n.showStyled('u3', 'Neha', 'A secret', {'photo': null, 'initials': 'N', 'color': 4, 'style': const NotifStyle(color: 5, who: 'l', hideName: true, sound: 1).toJson()});
    await n.showStyled('u4', 'Plain', 'No style here', {'photo': null, 'initials': 'P', 'color': 4});
    await w(2);
    await n.showStyled('u1', 'Shivani', 'And where are you now? Call me when you read this, it is about the tickets for tomorrow', {'photo': f.path, 'initials': 'S', 'color': 1, 'style': const NotifStyle(color: 3, who: 'd', vibration: 1, sound: 2).toJson()});
    print('NS done');
  } catch (e, st) {
    print('NS error $e $st');
  }
}
