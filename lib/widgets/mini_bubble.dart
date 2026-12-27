import 'dart:io';

import 'package:flutter/material.dart';

import '../data/app_state.dart';
import '../data/media.dart';
import '../data/messenger.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';

/// One-line description of a message for the chat list: icon and text.
(IconData?, String) messagePreview(Message? m) {
  String preview = '';
  IconData? pIcon;
  if (m != null && m.deleted) {
    pIcon = Icons.block_rounded;
    preview = m.fromMe ? 'You deleted this message' : 'This message was deleted';
  } else if (m != null && m.kind == MsgKind.system) {
    preview = m.text;
  } else if (m != null && m.media?['mention'] is Map) {
    pIcon = Icons.alternate_email_rounded;
    preview = m.fromMe ? 'You mentioned them in your story' : 'Mentioned you in their story';
  } else if (m != null && m.kind == MsgKind.call) {
    final v = m.media?['v'] == true;
    final missed = m.media?['missed'] == true;
    pIcon = v ? Icons.videocam_rounded : Icons.call_rounded;
    preview = !m.fromMe && missed ? (v ? 'Missed video call' : 'Missed voice call') : (v ? 'Video call' : 'Voice call');
  } else if (m != null && m.kind == MsgKind.text && m.media?['mr'] is List) {
    pIcon = Icons.reply_all_rounded;
    preview = 'Replied to ${(m.media!['mr'] as List).length} messages';
  } else if (m != null && m.hidden) {
    pIcon = Icons.blur_on_rounded;
    preview = 'Spoiler';
  } else if (m != null && m.kind == MsgKind.screen) {
    pIcon = Icons.screen_share_rounded;
    preview = 'Screen share';
  } else if (m != null && m.kind == MsgKind.capsule) {
    pIcon = Icons.lock_clock_rounded;
    preview = 'Capsule: ${m.media?['title'] ?? ''}';
  } else if (m != null && m.kind == MsgKind.checklist) {
    pIcon = Icons.checklist_rounded;
    preview = (m.media?['title'] as String?) ?? 'Checklist';
  } else if (m != null && m.kind == MsgKind.ledger) {
    pIcon = Icons.currency_rupee_rounded;
    preview = (m.media?['title'] as String?) ?? 'Hisaab';
  } else if (m != null && m.kind == MsgKind.poll) {
    pIcon = Icons.poll_rounded;
    preview = (m.media?['q'] as String?) ?? 'Poll';
  } else if (m != null && m.kind == MsgKind.location) {
    pIcon = Icons.location_on_rounded;
    preview = m.media?['live'] == true ? 'Live location' : 'Location';
  } else if (m != null && m.kind == MsgKind.contact) {
    pIcon = Icons.person_rounded;
    preview = (m.media?['name'] as String?) ?? 'Contact';
  } else if (m != null && m.kind == MsgKind.event) {
    pIcon = Icons.event_rounded;
    preview = (m.media?['title'] as String?) ?? 'Event';
  } else if (m != null && m.kind == MsgKind.video) {
    pIcon = Icons.videocam_rounded;
    preview = m.text.trim().isEmpty ? 'Video' : m.text.replaceAll('\n', ' ');
  } else if (m != null && m.kind == MsgKind.image && m.media?['once'] == true) {
    pIcon = Icons.looks_one_outlined;
    preview = 'Photo';
  } else if (m != null) {
    if (m.kind == MsgKind.image && m.media?['stk'] == true) {
      pIcon = Icons.emoji_emotions_outlined;
      preview = 'Sticker';
    } else if (m.kind == MsgKind.image && m.media?['gif'] == true) {
      pIcon = Icons.gif_box_outlined;
      preview = 'GIF';
    } else if (m.kind == MsgKind.image) {
      pIcon = Icons.photo_camera_rounded;
      preview = m.text.trim().isEmpty ? 'Photo' : m.text.replaceAll('\n', ' ');
    } else if (m.kind == MsgKind.doc) {
      pIcon = Icons.insert_drive_file_rounded;
      preview = (m.media?['name'] as String?) ?? 'Document';
    } else if (m.kind == MsgKind.voice && m.media?['audio'] == true) {
      pIcon = Icons.headphones_rounded;
      preview = (m.media?['name'] as String?) ?? 'Audio';
    } else if (m.kind == MsgKind.voice && m.media?['once'] == true) {
      pIcon = Icons.looks_one_outlined;
      preview = m.opened ? 'Voice message, played' : 'Voice message';
    } else if (m.kind == MsgKind.voice) {
      pIcon = Icons.mic_rounded;
      preview = 'Voice message · ${MediaFiles.fmtDur(m.voiceSeconds)}';
    } else {
      preview = m.text.replaceAll('\n', ' ');
    }
  }
  return (pIcon, preview);
}

/// Messages a look-back feature may show: real ones, still here, and never
/// anything sent in vanish mode.
List<Message> keepsakes(Chat chat) {
  final keep = chat.vanishKeep?.toSet();
  return [
    for (final m in chat.messages)
      if (!m.deleted && m.kind != MsgKind.system && m.kind != MsgKind.screen && m.media?['sched'] == null && m.expiresAt == null && (keep == null || keep.contains(m.id))) m,
  ];
}

/// A simple read-only message bubble: chat preview, Chat Rewind, Memory Lane.
class MiniBubble extends StatelessWidget {
  final Chat chat;
  final Message m;
  const MiniBubble({super.key, required this.chat, required this.m});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final (icon, text) = messagePreview(m);
    final plain = !m.deleted && m.kind == MsgKind.text && m.media?['mention'] == null;
    final photo = !m.deleted && m.kind == MsgKind.image && !m.hidden && m.media?['once'] != true && m.mediaPath != null && File(m.mediaPath!).existsSync();
    final fg = m.fromMe ? bc.onOutBubble : bc.text;
    return Align(
      alignment: m.fromMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 250),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(13, 8, 13, 6),
        decoration: BoxDecoration(color: m.fromMe ? context.primary : bc.surface, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (chat.isGroup && !m.fromMe && m.from != null)
            Text(Messenger.instance.nameIn(chat, m.from!), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.primary)),
          if (photo)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(File(m.mediaPath!), width: 200, height: 150, cacheWidth: 600, fit: BoxFit.cover),
              ),
            ),
          if (!photo || m.text.trim().isNotEmpty)
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 16, color: fg.withOpacity(0.8)), const SizedBox(width: 5)],
              Flexible(child: Text(plain ? m.text : text, style: TextStyle(fontSize: 14, color: fg))),
            ]),
          Text(hhmm(m.time), style: TextStyle(fontSize: 10.5, color: fg.withOpacity(0.7))),
        ]),
      ),
    );
  }
}
