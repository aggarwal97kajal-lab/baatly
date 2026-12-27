import 'package:flutter/material.dart';

import '../../data/api.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'safety_screens.dart';

/// Someone found me by my username and wrote to me. Takes the place of the message box until I decide.
class RequestCard extends StatefulWidget {
  final Chat chat;
  final VoidCallback onAccepted;
  const RequestCard({super.key, required this.chat, required this.onAccepted});
  @override
  State<RequestCard> createState() => _RequestCardState();
}

class _RequestCardState extends State<RequestCard> {
  bool _busy = false;

  Future<void> _accept() async {
    setState(() => _busy = true);
    try {
      await Messenger.instance.acceptRequest(widget.chat);
      widget.onAccepted();
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final first = widget.chat.name.split(' ').first;
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(28), border: Border.all(color: bc.line, width: 0.8)),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Message request', style: TextStyle(fontSize: 18, letterSpacing: -0.4, fontWeight: FontWeight.w600, color: bc.text)),
          const SizedBox(height: 6),
          Text(
            "$first found you by your username and isn't in your contacts. Until you accept, they can't see your number, when you're online or if you read this, and they can't call you.",
            style: TextStyle(fontSize: 14.5, height: 1.42, color: bc.muted),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 50), backgroundColor: bc.raised, foregroundColor: bc.text),
                onPressed: _busy ? null : () => confirmBlock(context, widget.chat),
                child: const Text('Block'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy ? null : _accept, child: Text(_busy ? 'Accepting…' : 'Accept')),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// On top of a chat with someone whose number I don't have: who they are here.
class UsernameIntro extends StatelessWidget {
  final Chat chat;
  const UsernameIntro({super.key, required this.chat});

  static bool fits(Chat c) => c.peerId != null && !c.isNotes && !c.isGroup && (c.phone ?? '').isEmpty && (c.username.isNotEmpty || c.request);

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      child: Column(children: [
        Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 104),
        const SizedBox(height: 14),
        Text(chat.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 25, height: 1.15, letterSpacing: -0.9, fontWeight: FontWeight.w600, color: bc.text)),
        if (chat.username.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('@${chat.username}', style: TextStyle(fontSize: 15.5, color: bc.muted))),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
          decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.visibility_off_outlined, size: 17, color: bc.muted),
            const SizedBox(width: 7),
            Flexible(child: Text("You can't see their number", style: TextStyle(fontSize: 14, color: bc.text))),
          ]),
        ),
      ]),
    );
  }
}
