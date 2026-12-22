import 'package:baatly_link/baatly_link.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../data/api.dart';
import '../../data/offline_link.dart';
import '../../data/messenger.dart';

Future<void> setupRadio(BuildContext context) async {
  final uid = Messenger.instance.myId;
  final link = OfflineLink.instance;
  if (uid == null) return;
  void note(String message) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));
  }
  final remove = link.enrolled;
  final confirmed = await showDialog<bool>(context:context,builder:(c) => AlertDialog(
    title:const Text('Offline radio · Android pilot'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Offline mode starts automatically. A registered Meshtastic radio can carry short personal texts when your phone has no internet. Keep Bluetooth on and Baatly open.'),
      const SizedBox(height:12),
      const Text('Pair your radio in Android settings first. A private gateway must cover your area. It can see routing details. Message content stays encrypted. Longer texts and groups wait for internet.'),
      const SizedBox(height:12),
      const Text('Account ID for gateway registration'),
      SelectableText(uid),
      if (link.offline) const Text('Reconnect to the internet to change your radio link.'),
    ])),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close')),
      if (!link.offline) FilledButton(onPressed:()=>Navigator.pop(c,true),child:Text(remove?'Unlink radio':'Choose paired radio')),
    ],
  ));
  if (confirmed != true || !context.mounted || uid != Messenger.instance.myId) return;
  try {
    if (remove) {
      await Api.instance.request('DELETE','/v1/radio/link');
      await link.configure(uid,null);
      note('Radio unlinked');
      return;
    }
    if ((await DeviceInfoPlugin().androidInfo).version.sdkInt >= 31 &&
        !((await Permission.bluetoothConnect.request()).isGranted)) {
      note('Bluetooth permission is needed for your radio.');
      return;
    }
    final devices = await baatlyLink.invokeMapMethod<String,String?>('paired');
    if (devices == null || devices.isEmpty) { note('Pair a Meshtastic radio in Android settings first.'); return; }
    if (!context.mounted) return;
    final device = await showDialog<String>(context:context,builder:(c) => SimpleDialog(
      title:const Text('Choose your Meshtastic radio'),
      children:[for (final d in devices.entries) SimpleDialogOption(
        onPressed:()=>Navigator.pop(c,d.key),child:Text('${d.value ?? "Bluetooth device"}\n${d.key}'))],
    ));
    if (device == null || uid != Messenger.instance.myId) return;
    final data = await Api.instance.request('POST','/v1/radio/link',{});
    if (uid != Messenger.instance.myId) return;
    await link.configure(uid,{...data,'device':device});
    note('Radio registered. Bluetooth connects when internet is off.');
  } on ApiException catch (e) {
    note(e.status == 403 || e.status == 404 ? 'Your account needs gateway enrolment.' : e.message);
  } catch (_) { note('Could not configure the radio. Check Bluetooth and try again.'); }
}
