import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../config.dart';
import '../../data/api.dart';
import '../../data/messenger.dart';

class WebLinkScreen extends StatefulWidget {
  const WebLinkScreen({super.key});
  @override
  State<WebLinkScreen> createState() => _WebLinkScreenState();
}

class _WebLinkScreenState extends State<WebLinkScreen> {
  bool busy = true;
  bool linked = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({bool disconnect = false}) async {
    setState(() { busy = true; error = null; });
    try {
      final data = await Api.instance.request(disconnect ? 'DELETE' : 'GET','/v1/web/link');
      linked = data['device'] is String;
      if (!linked) await Messenger.instance.clearWebLink();
    } catch (_) { error = 'Could not check your browser. Check your connection and retry.'; }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _scan() async {
    final qr = await Navigator.push<String>(context,MaterialPageRoute(builder: (_) => const _Scanner()));
    if (!mounted || qr == null) return;
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Stay signed in on this browser?'),
      content:Text('Only approve a code you opened yourself at $kApiBase/web. '
        'All eligible chats, including archived and future chats, will be shared until logout. The browser can send direct texts even while your phone is off. '
        'Later edits, deletions and chat locks do not remove copies. Disconnect before changing privacy settings.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Link browser')),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() {busy = true; error = null;});
    try {
      await Messenger.instance.linkWeb(qr);
      if (mounted) await _refresh();
    } catch (_) {
      if (mounted) setState(() {busy=false;error='Link failed. Refresh the browser QR code and retry.';});
    }
  }

  @override
  Widget build(BuildContext context) {

    return Scaffold(appBar:AppBar(title:const Text('BAATLY Web')),body:SafeArea(child:
      busy ? const Center(child:CircularProgressIndicator()) : ListView(padding:const EdgeInsets.all(18),children:[
        if (error != null) ...[
          Text(error!),OutlinedButton(onPressed:()=>_refresh(),child:const Text('Retry')),
        ] else if (linked) ...[
          const Text('Browser linked until you log out. You can close BAATLY now.'),
          FilledButton(onPressed:()=>_refresh(disconnect:true),child:const Text('Disconnect browser')),
          TextButton(onPressed:() async {
            setState(()=>busy=true);
            try { await Messenger.instance.refreshWeb(); } catch (_) {
              if (mounted) setState(() {busy=false;error='Sync interrupted. Retry when online.';});
              return;
            }
            if (mounted) await _refresh();
          },child:const Text('Sync chats')),
        ] else ...[
          const Text('Open this address on your computer'),
          const SelectableText('$kApiBase/web'),
          const SizedBox(height:16),
          const Text('All eligible chats sync automatically, including archived chats. Groups and broadcasts are read-only. Up to 30 recent texts per chat. Locked, disappearing and private Notes chats stay on the phone.'),
          FilledButton(onPressed:_scan,child:const Text('Scan QR code')),
        ],
      ])));
  }
}

class _Scanner extends StatefulWidget {
  const _Scanner();
  @override
  State<_Scanner> createState()=>_ScannerState();
}
class _ScannerState extends State<_Scanner> {
  bool done=false;
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Scan BAATLY Web QR')),
    body:MobileScanner(onDetect:(capture){
      if (!mounted || done || capture.barcodes.isEmpty) return;
      var raw=capture.barcodes.first.rawValue;
      if (raw!=null && raw.startsWith('$kApiBase/pair#')) raw=Uri.parse(raw).fragment;
      if (raw!=null && raw.startsWith('BAATLY3:')) {
        done=true;
        Navigator.pop(context,raw);
      }
    }));
}
