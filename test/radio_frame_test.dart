import 'dart:convert';
import 'package:baatly/data/radio_frame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';

void main() {
  String b(int n) => base64Url.encode(List.filled(n,1)).replaceAll('=','');
  test('Private radio frames enforce bounds and direction',() async {
    String body(int n) => jsonEncode({'v':1,'e':b(32),'n':b(12),'m':b(16),'c':b(n)});
    final frame = RadioFrame(b(16),b(12),body(95));
    final data = (await frame.uplink(b(32)))!;
    expect(data.length,220);
    expect(await RadioFrame(b(16),b(12),body(96)).uplink(b(32)),isNull);
    expect(await RadioFrame.downlink(b(32),data),isNull);
    final down = data.sublist(0,188)..[0]=0x11;
    final tag = await Hmac.sha256().calculateMac(down,secretKey:SecretKey(List.filled(32,1)));
    down.addAll(tag.bytes);
    expect((await RadioFrame.downlink(b(32),down))?.body,frame.body);
    down[40] ^= 1;
    expect(await RadioFrame.downlink(b(32),down),isNull);
  });
  test('Phone API PRIVATE_APP packet and source filtering',(){
    final from = toRadio(0x12345678,[1,2,3])..[0]=18;
    from[2]=13;
    expect(fromRadio(from,0x12345678),[1,2,3]);
    expect(fromRadio(from,1),isNull);
    expect(fromRadio([18,255],1),isNull);
  });
}
