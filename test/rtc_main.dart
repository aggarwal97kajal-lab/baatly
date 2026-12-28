import 'dart:io';
import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('RTC')))));
  await Future<void>.delayed(const Duration(seconds: 3));
  try {
    final mic = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
    print('NS mic ${mic.getAudioTracks().length}');
    await Helper.setSpeakerphoneOnButPreferBluetooth();
    print('NS speaker ok');
    final a = await createPeerConnection({'sdpSemantics': 'unified-plan'}), b = await createPeerConnection({'sdpSemantics': 'unified-plan'});
    a.onIceCandidate = (c) => b.addCandidate(c);
    b.onIceCandidate = (c) => a.addCandidate(c);
    b.onTrack = (e) => print('NS track ${e.track.kind}, no view attached');
    b.onConnectionState = (s) => print('NS state $s');
    for (final t in mic.getTracks()) { await a.addTrack(t, mic); await b.addTrack(t, mic); }
    final o = await a.createOffer();
    await a.setLocalDescription(o);
    await b.setRemoteDescription(o);
    final n = await b.createAnswer();
    await b.setLocalDescription(n);
    await a.setRemoteDescription(n);
    await Future<void>.delayed(const Duration(seconds: 6));
    for (var i = 0; i < 3; i++) {
      for (final r in await b.getStats()) {
        if (r.type == 'inbound-rtp' || r.type == 'media-source') print('NS stats ${r.type} level=${r.values['audioLevel']} (${r.values['audioLevel'].runtimeType}) energy=${r.values['totalAudioEnergy']} packets=${r.values['packetsReceived']} samples=${r.values['totalSamplesReceived']} played=${r.values['jitterBufferEmittedCount']}');
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    mic.getAudioTracks().first.enabled = false;
    await a.close(); await b.close();
    for (final t in mic.getTracks()) { await t.stop(); }
    await mic.dispose();
    // A PDF's first page, and a folder nobody allowed.
    final dir = await getTemporaryDirectory();
    final pdf = File('${dir.path}/a.pdf')..writeAsStringSync('%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 100]>>endobj\nxref\n0 4\n0000000000 65535 f \n0000000009 00000 n \n0000000052 00000 n \n0000000101 00000 n \ntrailer<</Size 4/Root 1 0 R>>\nstartxref\n164\n%%EOF');
    final png = await PickedFolders.page(pdf.path, '${dir.path}/a.png');
    print('NS pdf $png ${png == null ? 0 : File(png).lengthSync()}');
    print('NS list ${await PickedFolders.list('content://com.android.externalstorage.documents/tree/primary%3ADocuments')}');
    print('NS pick');
    final f = await PickedFolders.pick();
    print('NS picked $f');
    if (f != null) {
      final l = await PickedFolders.list(f.uri);
      print('NS files ${[for (final x in l!) '${x.name}:${x.size}']}');
      final got = await PickedFolders.copy(l.first.uri, '${dir.path}/look/x');
      print('NS copy ${File(got!).readAsStringSync().trim()}');
      await PickedFolders.forget(f.uri);
      print('NS forgotten ${await PickedFolders.list(f.uri)}');
    }
    print('NS done');
  } catch (e, st) {
    print('NS error $e $st');
  }
}
