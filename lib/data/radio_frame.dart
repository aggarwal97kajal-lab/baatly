import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

String _encode(List<int> b) => base64Url.encode(b).replaceAll('=', '');
List<int> _decode(String s) => base64Url.decode(base64Url.normalize(s));
int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
List<int> _int(int n, [Endian order = Endian.big]) =>
    (ByteData(4)..setUint32(0,n,order)).buffer.asUint8List();

class RadioFrame {
  final String peer, id;
  final String? body;
  RadioFrame(this.peer, this.id, this.body);

  static Future<List<int>> hello(String secret) async {
    final data = [0x15,..._int(_now),...List<int>.filled(28,0)];
    final tag = await Hmac.sha256().calculateMac(data,secretKey:SecretKey(_decode(secret)));
    return [...data,...tag.bytes];
  }

  Future<List<int>?> uplink(String secret) async {
    final box = body == null ? null : jsonDecode(body!) as Map<String,dynamic>;
    if (_decode(peer).length != 16 || _decode(id).length != 12) return null;
    final data = [box == null ? 0x13 : 0x12, ..._int(_now), ..._decode(peer), ..._decode(id),
      if (box != null) for (final k in ['e','n','m','c']) ..._decode(box[k] as String)];
    if (data.length + 32 > 220) return null;
    final tag = await Hmac.sha256().calculateMac(data,secretKey: SecretKey(_decode(secret)));
    return [...data,...tag.bytes];
  }

  static Future<RadioFrame?> downlink(String secret,List<int> packet) async {
    if (packet.length > 220 || packet.length < 65) return null;
    final data = packet.sublist(0,packet.length-32);
    if (!(data[0] == 0x11 && data.length > 93 || data[0] == 0x14 && data.length == 33)) return null;
    if ((_now - ByteData.sublistView(Uint8List.fromList(data)).getUint32(1)).abs() > 600) return null;
    final tag = await Hmac.sha256().calculateMac(data,secretKey: SecretKey(_decode(secret)));
    if (tag != Mac(packet.sublist(data.length))) return null;
    return RadioFrame(_encode(data.sublist(5,21)),_encode(data.sublist(21,33)),
      data[0] == 0x14 ? null : jsonEncode({'v':1,'e':_encode(data.sublist(33,65)),
        'n':_encode(data.sublist(65,77)),'m':_encode(data.sublist(77,93)),'c':_encode(data.sublist(93))}));
  }
}

// Meshtastic Phone API. Only PRIVATE_APP on the primary channel is accepted.
List<int> _var(int n) => n < 128 ? [n] : [128 | (n & 127), ..._var(n >> 7)];
List<int> _bytes(int tag,List<int> value) => [tag,..._var(value.length),...value];
List<int> toRadio(int gateway,List<int> data) => _bytes(10,[
  21,..._int(gateway,Endian.little),
  ..._bytes(34,[8,..._var(256),..._bytes(18,data)]),
  53,..._int(1+Random.secure().nextInt(0xfffffffe),Endian.little),
  72,3,
]);

Map<int,Object> _fields(List<int> b) {
  var i = 0;
  int read() {
    var n = 0;
    for (var s=0;s<70;s+=7) {
      final v = b[i++];
      n |= (v & 127) << s;
      if (v < 128) return n;
    }
    throw const FormatException();
  }
  final result = <int,Object>{};
  while (i < b.length) {
    final k = read();
    switch (k & 7) {
      case 0: result[k] = read();
      case 1: i+=8;
      case 2:
        final len = read();
        result[k] = b.sublist(i,i+len);
        i+=len;
      case 5:
        result[k] = ByteData.sublistView(Uint8List.fromList(b.sublist(i,i+4))).getUint32(0,Endian.little);
        i+=4;
      default: throw const FormatException();
    }
  }
  return result;
}

List<int>? fromRadio(List<int> raw,int gateway) {
  try {
    final msg = _fields(raw)[18];
    if (msg is! List<int>) return null;
    final p = _fields(msg);
    if (p[13] != gateway || (p[24] ?? 0) != 0 || p[34] == null) return null;
    final d = _fields(p[34] as List<int>);
    return d[8] == 256 ? d[18] as List<int>? : null;
  } catch (_) { return null; }
}
