import 'package:baatly/data/share_in.dart';
import 'package:baatly/screens/chat/share_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:flutter/material.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  print('SI main');
  runApp(MaterialApp(theme: AppTheme.light(paletteAt(0)), home: const Home()));
}
class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _H();
}
class _H extends State<Home> {
  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 1), () => SharedIn.listen((s) {
      print('SI got text=${s.text} count=${s.count} more=${s.more}');
      s.files.then((r) => print('SI files ${[for (final f in r.files) '${f.name}|${f.mime}|${f.kind.name}']} failed=${r.failed}'));
      sendShared(context, s);
    }));
  }
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Home')));
}
