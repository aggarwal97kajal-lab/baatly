
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:baatly/data/api.dart';
import 'package:baatly/data/app_state.dart';
import 'package:baatly/data/big_files.dart';
import 'package:baatly/data/models.dart';
import 'package:baatly/screens/chat/chat_screen.dart';
import 'package:baatly/theme/app_theme.dart';
import 'package:baatly/theme/palettes.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'old_big.dart';

const cs = 8 * 1024 * 1024, size = 92709809;
late int port;
final _c = http.Client();
final _h = HttpClient();

Future<List<int>> oldRange(String id, int offset, int length, void Function(int) onGot, {bool Function()? cancelled}) async {
  final req = http.Request('GET', Uri.parse('http://127.0.0.1:$port/'))..headers['range'] = 'bytes=$offset-${offset + length - 1}';
  final r = await _c.send(req);
  final out = BytesBuilder(copy: false);
  await for (final c in r.stream.timeout(const Duration(minutes: 2))) {
    out.add(c);
    onGot(out.length);
  }
  return out.takeBytes();
}

Future<Stream<List<int>>> newRange(int offset, int length) async {
  final req = await _h.getUrl(Uri.parse('http://127.0.0.1:$port/'));
  req.headers.set('range', 'bytes=$offset-${offset + length - 1}');
  return req.close();
}

/// Each connection: 100 ms before the first byte, then [speed] bytes a second.
void server((SendPort, String, int) a) async {
  final s = await HttpServer.bind('127.0.0.1', 0);
  a.$1.send(s.port);
  await for (final q in s) {
    unawaited(() async {
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(q.headers.value('range')!)!;
      final from = int.parse(m[1]!), to = int.parse(m[2]!) + 1;
      q.response.statusCode = 206;
      q.response.contentLength = to - from;
      q.response.bufferOutput = false;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final f = await File(a.$2).open();
      await f.setPosition(from);
      final w = Stopwatch()..start();
      var n = 0;
      try {
        while (from + n < to) {
          final b = await f.read(min(65536, to - from - n));
          q.response.add(b);
          await q.response.flush();
          n += b.length;
          final due = n * 1000 ~/ a.$3 - w.elapsedMilliseconds;
          if (due > 0) await Future<void>.delayed(Duration(milliseconds: due));
        }
        await q.response.close();
      } catch (_) {}
      await f.close();
    }());
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = await getTemporaryDirectory();
  final msg = Message(id: 'f', text: '', fromMe: false, time: DateTime.now(), kind: MsgKind.doc, media: {'name': 'baatly.apk', 'type': 'doc', 'size': size, 'cv': 2, 'id': 'q'})..busy = true;
  final chat = Chat(id: 'z', name: 'Riya', initials: 'R', colorIndex: 1, peerId: 'p_z', messages: [for (var i = 0; i < 200; i++) Message(id: 'm$i', text: 'Message number $i, with a few words in it', fromMe: i.isEven, time: DateTime.now()), msg]);
  AppState.instance.chats.insert(0, chat);
  runApp(ListenableBuilder(listenable: AppState.instance, builder: (_, __) => MaterialApp(theme: AppTheme.light(paletteAt(0)), home: ChatScreen(chat: chat))));
  final key = List<int>.generate(32, (i) => i);
  final locked = File('${dir.path}/locked');
  final sink = await locked.open(mode: FileMode.write);
  final aes = AesGcm.with256bits();
  final r = Random(1);
  final block = Uint8List.fromList(List.generate(cs, (_) => r.nextInt(256)));
  for (var i = 0; i * cs < size; i++) {
    final nonce = Uint8List(12);
    ByteData.view(nonce.buffer).setUint32(8, i);
    final b = await aes.encrypt(block.sublist(0, min(cs, size - i * cs)), secretKey: SecretKey(key), nonce: nonce);
    await sink.writeFrom(b.cipherText);
    await sink.writeFrom(b.mac.bytes);
  }
  await sink.close();
  final md = {'id': 'q', 'k': base64Encode(key), 'size': size, 'cs': cs, 'cv': 2};
  var slow = 0, frames = 0;
  SchedulerBinding.instance.addTimingsCallback((l) {
    frames += l.length;
    slow += l.where((t) => t.totalSpan.inMilliseconds > 32).length;
  });
  for (final speed in [2000000, 5000000, 40000000]) {
    final p = ReceivePort();
    final iso = await Isolate.spawn(server, (p.sendPort, locked.path, speed));
    port = await p.first as int;
    for (final name in ['OLD', 'NEW', 'OLD', 'NEW']) {
      final out = File('${dir.path}/out.apk');
      if (out.existsSync()) out.deleteSync();
      slow = frames = 0;
      final w = Stopwatch()..start();
      final at = <int, int>{};
      void seen(double v) => at.putIfAbsent((v * 10).floor(), () => w.elapsedMilliseconds);
      try {
        if (name == 'OLD') {
          await OldBig.download(md, out, onProgress: (v) { seen(v); msg.progress = v; AppState.instance.changed(); });
        } else {
          await BigFiles.download(md, out, Directory('${dir.path}/half'), onProgress: (v) { seen(v); msg.progress = v; }, open: newRange);
        }
        print('BENCH $name ${speed ~/ 1000000} MB/s each: ${(w.elapsedMilliseconds / 1000).toStringAsFixed(1)} s, frames $frames, slow $slow, tenths ${at.values.map((x) => (x / 1000).toStringAsFixed(1)).join(' ')}, ok ${out.lengthSync() == size}');
      } catch (e, s) {
        print('BENCH $name failed $e $s');
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    iso.kill(priority: Isolate.immediate);
  }
  print('BENCH END');
}
