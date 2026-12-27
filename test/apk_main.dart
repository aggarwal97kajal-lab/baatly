import 'dart:io';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('chat')))));
  final f = File('${(await getApplicationDocumentsDirectory()).path}/media/m1.apk');
  print('APKT ${f.path}');
  while (!await f.exists()) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  final r = await OpenFilex.open(f.path);
  print('APKT ${r.type} ${r.message}');
}
