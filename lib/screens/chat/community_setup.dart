import 'package:flutter/foundation.dart' show Listenable;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../data/community_relay.dart';
import '../../data/offline_link.dart';

class RelayStatus extends StatelessWidget {
  final bool home;
  const RelayStatus({super.key,this.home=false});

  @override
  Widget build(BuildContext context) {
    final link = OfflineLink.instance;
    final relay = CommunityRelay.instance;
    return ListenableBuilder(listenable:Listenable.merge([link,relay]),builder:(context,_) {
      if (!link.offline && (!home || !relay.helping)) return const SizedBox.shrink();
      final label = !link.offline
        ? (relay.linked ? 'Helping a nearby phone' : 'Community Relay · Offering help')
        : relay.enabled
          ? (relay.linked ? 'Offline · Text only · Relay connected' : 'Offline · Text only · Looking for a relay')
          : link.label;
      return SafeArea(top:home,bottom:false,child:Material(color:Theme.of(context).colorScheme.secondaryContainer,child:InkWell(
        onTap:()=>setupCommunity(context),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:9),
          child:Row(children:[
            Icon(link.offline ? Icons.wifi_off_rounded : Icons.hub_outlined,size:19),
            const SizedBox(width:10),
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(label,style:Theme.of(context).textTheme.labelLarge),
              if (!home) const Text('Personal texts only. A clock means the message is waiting.',style:TextStyle(fontSize:12)),
            ])),
            const Icon(Icons.chevron_right,size:20),
          ])))));
    });
  }
}

Future<void> setupCommunity(BuildContext context) async {
  final relay = CommunityRelay.instance;
  var use = relay.enabled, help = relay.helping;
  final save = await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(
    builder:(ctx,update)=>AlertDialog(
      title:const Text('Community Relay'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Keep Baatly open and Bluetooth and Wi-Fi enabled. A nearby volunteer with internet can carry encrypted texts. No SMS or separate radio needed.'),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Use a relay when offline'),
          subtitle:const Text('Set up once online. Nearby discovery starts when internet goes off.'),
          value:use,onChanged:(v)=>update(()=>use=v)),
        SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Help others while online'),
          subtitle:const Text('Uses your data and battery. Nearby phones can discover this app and forward encrypted packets through your connection.'),
          value:help,onChanged:(v)=>update(()=>help=v)),
        const Text('The helper can observe packet size and timing. Baatly can associate the two phones. Groups and attachments cannot use this route.'),
      ])),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save')),
      ],
    )));
  if (save != true || !context.mounted) return;
  void note(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(text)));
  }
  try {
    if (use && !relay.enabled && OfflineLink.instance.offline) {
      note('Connect to the internet once to set up Community Relay.');
      return;
    }
    if ((use && !relay.enabled) || (help && !relay.helping)) {
      final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
      final permissions = [
        if (sdk <= 32) Permission.locationWhenInUse,
        if (sdk >= 31) ...[Permission.bluetoothAdvertise,Permission.bluetoothScan,Permission.bluetoothConnect],
        if (sdk >= 33) Permission.nearbyWifiDevices,
      ];
      final status = await permissions.request();
      if (permissions.any((p)=>status[p]?.isGranted != true)) {
        note('Allow nearby permissions to use relays. Messages stay queued without a connection.');
        return;
      }
    }
    await relay.configure(use,help);
    note('Community Relay preferences saved');
  } catch (_) {
    note('Could not finish setup. Check your internet and server support.');
  }
}
