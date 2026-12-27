import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:baatly/data/api.dart';
import 'package:baatly/data/big_files.dart';
import 'package:baatly/data/media.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cs = 64 * 1024;
  final rnd = Random(7);
  final plain = Uint8List.fromList(List.generate(cs * 13 + 1234, (_) => rnd.nextInt(256)));
  final key = List.generate(32, (_) => rnd.nextInt(256));
  late Uint8List locked;
  late Directory dir;
  final md = {'id': 'x', 'k': base64Encode(key), 'size': plain.length, 'cs': cs, 'cv': 2};

  setUpAll(() async {
    final out = BytesBuilder();
    for (var i = 0; i * cs < plain.length; i++) {
      final nonce = Uint8List(12);
      ByteData.view(nonce.buffer).setUint32(8, i);
      final b = await DartAesGcm.with256bits().encrypt(plain.sublist(i * cs, min(plain.length, (i + 1) * cs)), secretKey: SecretKey(key), nonce: nonce);
      out
        ..add(b.cipherText)
        ..add(b.mac.bytes);
    }
    locked = out.takeBytes();
  });
  setUp(() async => dir = await Directory.systemTemp.createTemp('big'));
  tearDown(() => dir.delete(recursive: true));

  /// A server that hands out [locked] in bits of 5000 bytes.
  Future<Stream<List<int>>> Function(int, int) server({int Function()? breakAfter, Uint8List? data, List<int>? asked}) => (offset, length) async {
        asked?.add(length);
        final stop = breakAfter?.call() ?? length;
        return () async* {
          for (var at = 0; at < length; at += 5000) {
            if (at >= stop) throw const SocketException('gone');
            await Future<void>.delayed(Duration.zero);
            yield (data ?? locked).sublist(offset + at, offset + min(length, at + 5000));
          }
        }();
      };
  File out() => File('${dir.path}/m1.apk');
  Directory work() => Directory('${dir.path}/half');

  test('A file arrives whole, over few long requests, and leaves nothing behind', () async {
    final seen = <double>[], asked = <int>[];
    await BigFiles.download(md, out(), work(), onProgress: seen.add, open: server(asked: asked));
    expect(await out().readAsBytes(), plain);
    expect(asked.length, lessThan(14));
    expect(seen.last, 1);
    expect([for (var i = 1; i < seen.length; i++) seen[i] >= seen[i - 1]], everyElement(true));
    expect(work().listSync(), isEmpty);
  });

  test('Paused: goes on where it was, also after BAATLY was closed', () async {
    var got = 0, pause = false;
    Future<Stream<List<int>>> counted(int o, int l) async => (await server()(o, l)).map((c) {
          got += c.length;
          if (got > locked.length ~/ 2) pause = true;
          return c;
        });
    double? at;
    await expectLater(BigFiles.download(md, out(), work(), onProgress: (p) => at = p, cancelled: () => pause, open: counted), throwsA(isA<TransferCancelled>()));
    expect(at, inInclusiveRange(0.4, 0.6));
    final before = got;
    pause = false;
    got = -1 << 40; // doesn't pause again
    double? first;
    await BigFiles.download(md, out(), work(), onProgress: (p) => first ??= p, open: counted);
    expect(first, closeTo(at!, 0.001));
    expect(before + got + (1 << 40), lessThan(locked.length * 1.05)); // nearly nothing came twice
    expect(await out().readAsBytes(), plain);
  });

  test('Lost connections are taken up again at the same byte', () async {
    var n = 0, bytes = 0;
    final s = server(breakAfter: () => ++n % 2 == 0 ? 1 << 30 : 30000);
    await BigFiles.download(md, out(), work(), open: (o, l) async => (await s(o, l)).map((c) {
          bytes += c.length;
          return c;
        }));
    expect(await out().readAsBytes(), plain);
    expect(bytes, locked.length);
  });

  test('A spoilt piece is fetched again; a spoilt file is refused', () async {
    final bad = Uint8List.fromList(locked)..[cs * 3] ^= 1;
    var first = true;
    await BigFiles.download(md, out(), work(), open: (o, l) {
      final hit = first && o <= cs * 3 && o + l > cs * 3;
      if (hit) first = false;
      return server(data: hit ? bad : null)(o, l);
    });
    expect(await out().readAsBytes(), plain);
    await out().delete();
    await expectLater(BigFiles.download(md, out(), work(), open: server(data: bad)), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'BAD_FILE')));
    expect(await out().exists(), false);
  });

  test('Progress in few characters', () {
    const mb = 1024 * 1024;
    expect(MediaFiles.part(88 * mb, 0.386), '38% · 34 of 88 MB');
    expect(MediaFiles.part(4 * mb, 0.5), '50% · 2.0 of 4.0 MB');
    expect(MediaFiles.part(1536 * mb, 0.5), '50% · 0.8 of 1.5 GB');
  });
}
