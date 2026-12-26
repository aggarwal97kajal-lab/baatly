// Test only (never on main): the real ScreenShare code, both sides in one app, on an emulator.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'data/app_state.dart';
import 'data/models.dart';
import 'data/screen_share.dart';
import 'nav.dart';
import 'screens/chat/screen_share_ui.dart';
import 'theme/app_theme.dart';

void log(String s) => print('STEST $s');

Future<bool> until(bool Function() ok, int secs) async {
  for (var i = 0; i < secs * 5; i++) {
    if (ok()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return false;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final srv = await HttpServer.bind('127.0.0.1', 8099);
  srv.listen((r) async {
    final body = await utf8.decodeStream(r);
    if (r.uri.path == '/v1/share/signal') {
      final d = jsonDecode(body) as Map<String, dynamic>;
      log('signal ${d['action']} -> ${d['to']}');
      scheduleMicrotask(() => ScreenShare.instance.onEvent({'type': 'share', 'id': d['id'], 'action': d['action'], 'from': d['to'] == 'viewer' ? 'sharer' : 'viewer', 'data': d['data']}));
      r.response.write('{"live":1}');
    } else if (r.uri.path == '/v1/calls/ice') {
      r.response.write('{"iceServers":[]}');
    } else {
      r.response.statusCode = 404;
      r.response.write('{}');
    }
    await r.response.close();
  });
  runApp(MaterialApp(navigatorKey: navigatorKey, theme: AppTheme.dark(), builder: (_, c) => ScreenShareHost(child: c!), home: const Home()));
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final viewer = Chat(id: 'c1', name: 'Asha', initials: 'A', colorIndex: 0, peerId: 'viewer');
  final sharer = Chat(id: 'c2', name: 'Suraj', initials: 'S', colorIndex: 1, peerId: 'sharer');
  int n = 0;
  @override
  void initState() {
    super.initState();
    Timer.periodic(const Duration(seconds: 1), (_) => setState(() => n++));
    unawaited(run());
  }

  Future<void> run() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    // 1. The old mistake: asking for the screen without waiting for the service.
    log('OLD ask');
    try {
      await Helper.requestCapturePermission(fullScreenOnly: true);
      unawaited(const MethodChannel('baatly/screen_service').invokeMethod<bool>('start').then((_) {}, onError: (_) {}));
      final d = await navigator.mediaDevices.getDisplayMedia({'video': true, 'audio': false});
      log('OLD worked');
      for (final t in d.getTracks()) {
        await t.stop();
      }
    } catch (e) {
      log('OLD failed: ${'$e'.split('\n').first}');
    }
    await const MethodChannel('baatly/screen_service').invokeMethod<bool>('stop');
    await Future<void>.delayed(const Duration(seconds: 2));
    // 2. What the app does now.
    AppState.instance.chats.addAll([viewer]);
    final s = ScreenShare.instance;
    log('NEW ask');
    final problem = await s.start(viewer);
    log('NEW started=${s.sharing} problem=$problem');
    if (!s.sharing) return log('DONE');
    final card = viewer.messages.last;
    final m = Message(id: card.id, text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.screen, media: {'type': 'screen'});
    unawaited(s.watch(sharer, m));
    unawaited(navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const ScreenWatchPage())));
    final ok = await until(() => s.connected && (s.view?.videoWidth ?? 0) > 0, 30);
    log('NEW watching=$ok size=${s.view?.videoWidth}x${s.view?.videoHeight} watched=${s.watched} problem=${s.problem}');
    log('SHOT full');
    await Future<void>.delayed(const Duration(seconds: 8));
    navigatorKey.currentState!.pop();
    await Future<void>.delayed(const Duration(seconds: 2));
    log('NEW mini=${s.mini} connected=${s.connected}');
    log('SHOT mini');
    await Future<void>.delayed(const Duration(seconds: 8));
    log('SLEEP phone');
    final off = await until(() => !s.sharing, 12);
    log('NEW lock ended sharing=$off');
    log('WAKE phone');
    await Future<void>.delayed(const Duration(seconds: 6));
    if (off) {
      viewer.messages.clear();
      log('NEW ask again');
      final p2 = await s.start(viewer);
      log('NEW again started=${s.sharing} problem=$p2');
    }
    log('NOTIF stop');
    final byNotif = await until(() => !s.sharing, 45);
    log('NEW notification stop=$byNotif stoppedCard=${viewer.messages.last.media}');
    log('DONE');
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Center(child: Text('Screen $n', style: const TextStyle(fontSize: 40))));
}
