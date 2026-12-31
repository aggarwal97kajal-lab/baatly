import 'links.dart';
import '../../data/secure_screen.dart';
import '../../widgets/states.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/photo_viewer.dart';
import 'media_widgets.dart';

/// Search messages inside one chat.
class ChatSearchScreen extends StatefulWidget {
  final Chat chat;
  const ChatSearchScreen({super.key, required this.chat});
  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  String _q = '';
  final _wait = Debouncer();

  @override
  void dispose() {
    _wait.cancel();
    super.dispose();
  }
  DateTime? _day;

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final chat = widget.chat;
    final q = _q.toLowerCase();
    // Newest first, for the reversed list.
    final list = chat.messages.reversed.where((m) {
      if (m.deleted) return false;
      if (_day != null && !DateUtils.isSameDay(m.time, _day)) return false;
      return q.isEmpty || m.text.toLowerCase().contains(q) || ((m.media?['name'] as String?) ?? '').toLowerCase().contains(q);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          autofocus: true,
          onChanged: (v) => _wait(() {
            if (mounted) setState(() => _q = v.trim());
          }),
          decoration: const InputDecoration(hintText: 'Search…', border: InputBorder.none),
        ),
        actions: [
          IconButton(
            tooltip: _day == null ? 'Go to date' : 'Clear date',
            icon: Icon(_day == null ? Icons.event_rounded : Icons.event_busy_rounded),
            onPressed: () async {
              if (_day != null) return setState(() => _day = null);
              final d = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime.now());
              if (d != null && mounted) setState(() => _day = d);
            },
          ),
        ],
      ),
      body: ChatBackground(
        photoPath: chat.themePhoto,
        wallpaper: chat.themeWallpaper == null ? null : Wallpaper.values[chat.themeWallpaper!.clamp(0, Wallpaper.values.length - 1)],
        child: list.isEmpty
            ? EmptyState(icon: Icons.search_off_rounded, title: 'No messages found', hint: _day != null ? 'Nothing was sent on this day.' : 'Try another word, or go to a date.')
            : ListView.builder(
                reverse: true,
                padding: const EdgeInsets.all(12),
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final m = list[i];
                  final text = m.text.isNotEmpty ? m.text : ((m.media?['name'] as String?) ?? 'Media');
                  final at = q.isEmpty ? -1 : text.toLowerCase().indexOf(q);
                  final fg = m.fromMe ? bc.onOutBubble : bc.text;
                  return Align(
                    alignment: m.fromMe ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 290),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
                      decoration: BoxDecoration(color: m.fromMe ? context.primary : bc.surface, borderRadius: BorderRadius.circular(18)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text.rich(
                          TextSpan(children: [
                            if (at < 0) TextSpan(text: text) else ...[
                              TextSpan(text: text.substring(0, at)),
                              TextSpan(text: text.substring(at, at + q.length), style: const TextStyle(backgroundColor: Color(0xFFD69E2E), color: Colors.black)),
                              TextSpan(text: text.substring(at + q.length)),
                            ],
                          ]),
                          style: TextStyle(color: fg, fontSize: 15),
                        ),
                        Text('${m.time.day}/${m.time.month} · ${chatTime(m.time)}', style: TextStyle(fontSize: 10.5, color: fg.withOpacity(0.7))),
                      ]),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

/// Forward a message to one or more chats.
/// Pick chats, then run [send] for each.
Future<void> pickChatsAndSend(BuildContext context, void Function(Chat c) send) async {
  final picked = await Navigator.of(context).push<List<Chat>>(MaterialPageRoute(builder: (_) => const ChatPicker()));
  if (picked == null || picked.isEmpty) return;
  for (final c in picked) {
    send(c);
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sent to ${picked.length} chat${picked.length == 1 ? '' : 's'}')));
  }
}

void _forwardTo(Chat c, Message m) {
  if (m.kind == MsgKind.screen) return; // only means something in its own chat
  if (m.media?['once'] == true) return; // meant to be seen or heard once
  final ms = Messenger.instance;
  if (m.kind == MsgKind.text) {
    ms.forwardText(c, m.text);
  } else if (const {MsgKind.image, MsgKind.voice, MsgKind.doc, MsgKind.video}.contains(m.kind) && m.mediaPath != null && File(m.mediaPath!).existsSync()) {
    ms.sendMedia(c, path: m.mediaPath!, kind: m.kind, caption: m.text, name: m.media?['name'] as String?, seconds: m.voiceSeconds, forwarded: true, extra: {
          if (m.media?['sp'] == true) 'sp': true,
          // A sticker stays a sticker, and a GIF goes on moving.
          for (final k in const ['stk', 'bs', 'gif']) if (m.media?[k] != null) k: m.media![k],
        });
  } else if (m.media != null) {
    final md = Map<String, dynamic>.from(m.media!)..remove('votes')..remove('rot')..remove('ed');
    if (m.kind == MsgKind.poll) md['votes'] = <String, dynamic>{};
    ms.sendCard(c, m.kind, md, text: m.text, forwarded: true);
  }
}

/// "Stop sharing" is on here: says so. True: don't go on.
bool sharingIsOff(BuildContext context, Chat? chat) {
  if (chat == null || !chat.noShare) return false;
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sharing is off in this chat'), duration: Duration(seconds: 2)));
  return true;
}

/// The chat a message is in.
Chat? chatOf(Message m) {
  for (final c in AppState.instance.chats) {
    if (c.messages.any((x) => identical(x, m))) return c;
  }
  return null;
}

Future<void> forwardMessage(BuildContext context, Message m) => forwardMany(context, [m]);

/// Pick chats once, forward every message to each of them.
Future<void> forwardMany(BuildContext context, List<Message> list) async {
  if (list.any((m) => sharingIsOff(context, chatOf(m)))) return;
  final picked = await Navigator.of(context).push<List<Chat>>(MaterialPageRoute(builder: (_) => const ChatPicker()));
  if (picked == null || picked.isEmpty || !context.mounted) return;
  if (list.any((m) => sharingIsOff(context, chatOf(m)))) return; // stopped while choosing
  for (final c in picked) {
    for (final m in list) {
      _forwardTo(c, m);
    }
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forwarded to ${picked.length} chat${picked.length == 1 ? '' : 's'}')));
  }
}

/// Chats something can be sent to now. Locked ones stay hidden here too.
bool canSendTo(Chat c) {
  final ms = Messenger.instance;
  return (c.isReal || !AppState.instance.realChats) && !c.left && !c.locked && !c.request && !ms.isBlocked(c.peerId) && (!c.isRealGroup || (ms.canSendInGroup(c) && ms.slowUntil(c) == null));
}

class ChatPicker extends StatefulWidget {
  final String title;
  const ChatPicker({super.key, this.title = 'Forward to…'});
  @override
  State<ChatPicker> createState() => _ForwardPickerState();
}

class _ForwardPickerState extends State<ChatPicker> {
  final _sel = <Chat>{};
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final chats = AppState.instance.chats.where(canSendTo).where((c) => _q.isEmpty || c.name.toLowerCase().contains(_q.toLowerCase())).toList()
      ..sort((a, b) => (b.last?.time ?? DateTime(0)).compareTo(a.last?.time ?? DateTime(0)));
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          onChanged: (v) => setState(() => _q = v.trim()),
          decoration: InputDecoration(hintText: widget.title, border: InputBorder.none),
        ),
      ),
      floatingActionButton: _sel.isEmpty
          ? null
          : FloatingActionButton(
              backgroundColor: context.primary,
              foregroundColor: context.onPrimary,
              onPressed: () => Navigator.pop(context, _sel.toList()),
              child: const Icon(Icons.send_rounded),
            ),
      body: ListView(children: [
        for (final c in chats)
          CheckboxListTile(
            value: _sel.contains(c),
            onChanged: (v) => setState(() => v == true ? _sel.add(c) : _sel.remove(c)),
            secondary: Avatar(initials: c.initials, colorIndex: c.colorIndex, photo: c.photo, size: 42),
            title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: c.isGroup ? Text('Group', style: TextStyle(color: bc.muted)) : null,
          ),
        const SizedBox(height: 90),
      ]),
    );
  }
}

/// Media, links and docs shared in a chat.
class ChatMediaScreen extends StatelessWidget {
  final Chat chat;
  const ChatMediaScreen({super.key, required this.chat});

  static final _url = RegExp(r'https?://[^\s]+', caseSensitive: false);

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final media = chat.messages.reversed
        .where((m) => !m.deleted && !m.hidden && (m.kind == MsgKind.image || m.kind == MsgKind.video) && m.media?['once'] != true)
        .toList();
    final docs = chat.messages.reversed.where((m) => !m.deleted && m.kind == MsgKind.doc).toList();
    final links = <(String, Message)>[
      for (final m in chat.messages.reversed)
        if (!m.deleted)
          for (final u in _url.allMatches(m.text)) (u.group(0)!, m),
    ];
    return NoShots(on: () => chat.noShare, child: DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(chat.name),
          bottom: const TabBar(tabs: [Tab(text: 'Media'), Tab(text: 'Docs'), Tab(text: 'Links')]),
        ),
        body: TabBarView(children: [
          media.isEmpty
              ? const EmptyState(icon: Icons.photo_library_outlined, title: 'No media yet', hint: 'Photos and videos from this chat collect here.')
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160, mainAxisSpacing: 2, crossAxisSpacing: 2),
                  padding: const EdgeInsets.all(2),
                  itemCount: media.length,
                  itemBuilder: (_, i) {
                    final m = media[i];
                    return GestureDetector(
                        onTap: () async {
                          final p = (m.mediaPath != null && File(m.mediaPath!).existsSync()) ? m.mediaPath : await Messenger.instance.downloadMedia(m);
                          if (p == null || !context.mounted) return;
                          if (m.kind == MsgKind.video) {
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => VideoPlayerScreen(path: p)));
                          } else {
                            PhotoViewerScreen.open(context, p, chat.name);
                          }
                        },
                        child: Container(
                          color: bc.raised,
                          child: m.kind == MsgKind.image && m.mediaPath != null && File(m.mediaPath!).existsSync()
                              ? Image.file(File(m.mediaPath!), fit: BoxFit.cover, cacheWidth: 300)
                              : Icon(m.kind == MsgKind.video ? Icons.play_circle_outline_rounded : Icons.photo_outlined, color: bc.muted, size: 34),
                        ),
                      );
                  },
                ),
          docs.isEmpty
              ? const EmptyState(icon: Icons.description_outlined, title: 'No documents yet', hint: 'Files from this chat collect here.')
              : ListView(children: [
                  for (final m in docs)
                    ListTile(
                      leading: Icon(Icons.insert_drive_file_rounded, color: context.primary),
                      title: Text((m.media?['name'] as String?) ?? 'Document', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${MediaFiles.size((m.media?['size'] as int?) ?? 0)} · ${chatTime(m.time)}'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => Scaffold(appBar: AppBar(title: const Text('Document')), body: Center(child: DocContent(m: m, fg: bc.text))))),
                    ),
                ]),
          links.isEmpty
              ? const EmptyState(icon: Icons.link_rounded, title: 'No links yet', hint: 'Links from this chat collect here.')
              : ListView(children: [
                  for (final l in links)
                    ListTile(
                      leading: Icon(Icons.link_rounded, color: context.primary),
                      title: Text(l.$1, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.primary)),
                      subtitle: Text(chatTime(l.$2.time)),
                      onTap: () => openLink(context, l.$1),
                    ),
                ]),
        ]),
      ),
    ));
  }
}
