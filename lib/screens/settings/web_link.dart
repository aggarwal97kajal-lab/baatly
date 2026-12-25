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
  final selected = <String>{};
  bool busy = true;
  DateTime? expires;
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
      expires = data['expires'] is int ? DateTime.fromMillisecondsSinceEpoch(data['expires'] as int) : null;
    } catch (_) { error = 'Could not check your browser. Check your connection and retry.'; }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _scan() async {
    final qr = await Navigator.push<String>(context,MaterialPageRoute(builder: (_) => const _Scanner()));
    if (!mounted || qr == null) return;
    final ok = await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Link this browser for 8 hours?'),
      content:Text('Only approve a code you opened yourself at $kApiBase/web. '
        'The browser can read recent texts and send messages as you in ${selected.length} selected chats, even while your phone is off. '
        'Later edits, deletions and chat locks do not remove copies. Disconnect before changing privacy settings.'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Link browser')),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() {busy = true; error = null;});
    try {
      await Messenger.instance.linkWeb(qr,selected);
      selected.clear();
      if (mounted) await _refresh();
    } catch (_) {
      if (mounted) setState(() {busy=false;error='Link failed. Refresh the browser QR code and retry.';});
    }
  }

  @override
  Widget build(BuildContext context) {
    final chats = Messenger.instance.webChats;
    return Scaffold(appBar:AppBar(title:const Text('BAATLY Web')),body:SafeArea(child:
      busy ? const Center(child:CircularProgressIndicator()) : ListView(padding:const EdgeInsets.all(18),children:[
        if (error != null) ...[
          Text(error!),OutlinedButton(onPressed:()=>_refresh(),child:const Text('Retry')),
        ] else if (expires != null) ...[
          Text('Browser linked until $expires. You can close BAATLY now.'),
          FilledButton(onPressed:()=>_refresh(disconnect:true),child:const Text('Disconnect browser')),
          TextButton(onPressed:()=>_refresh(),child:const Text('Refresh')),
        ] else ...[
          const Text('Open this address on your computer'),
          const SelectableText('$kApiBase/web'),
          const SizedBox(height:16),
          const Text('Choose up to 20 direct chats. Up to 30 recent plain texts per chat will be shared. Both people need the updated app.'),
          if (chats.isEmpty) const Text('No eligible chats available.'),
          FilledButton(onPressed:selected.isEmpty ? null : _scan,child:Text('Scan QR code · ${selected.length}/20')),
          for (final chat in chats) CheckboxListTile(title:Text(chat.name),value:selected.contains(chat.peerId),
            onChanged:selected.length>=20 && !selected.contains(chat.peerId) ? null :
              (v)=>setState(() {if(v==true){selected.add(chat.peerId!);}else{selected.remove(chat.peerId);}})),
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
      final raw=capture.barcodes.first.rawValue;
      if (raw!=null && raw.startsWith('BAATLY2:')) {
        done=true;
        Navigator.pop(context,raw);
      }
    }));
}
