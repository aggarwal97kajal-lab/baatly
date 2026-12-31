import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_compress/video_compress.dart';

import '../../data/app_state.dart';
import '../../data/calls.dart';
import '../../data/group_calls.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../data/share_in.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import 'chat_screen.dart';
import 'chat_tools.dart';

/// "Share" in another app, then BAATLY: choose chats, look at it once more, send.
Future<void> listenShared(BuildContext context) => SharedIn.listen((s) {
      if (context.mounted) unawaited(sendShared(context, s));
    });

int _latest = 0;

Future<void> sendShared(BuildContext context, SharedIn s) async {
  final me = ++_latest;
  final nav = Navigator.of(context), bar = ScaffoldMessenger.of(context);
  final chats = await nav.push<List<Chat>>(MaterialPageRoute(builder: (_) => const ChatPicker(title: 'Send to…')));
  if (chats == null || chats.isEmpty || me != _latest) return;
  final sent = await nav.push<bool>(MaterialPageRoute(builder: (_) => ShareReviewScreen(shared: s, chats: chats)));
  if (sent != true || !context.mounted) return;
  if (chats.length > 1) {
    bar.showSnackBar(SnackBar(content: Text('Sent to ${chats.length} chats')));
  } else if (CallService.instance.current == null && GroupCallService.instance.current == null) {
    AppState.instance.openChat(chats.first);
    nav.popUntil((r) => r.isFirst);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(chat: chats.first))));
  }
}

class ShareReviewScreen extends StatefulWidget {
  final SharedIn shared;
  final List<Chat> chats;
  const ShareReviewScreen({super.key, required this.shared, required this.chats});
  @override
  State<ShareReviewScreen> createState() => _ShareReviewScreenState();
}

class _ShareReviewScreenState extends State<ShareReviewScreen> {
  late final _text = TextEditingController(text: widget.shared.text);
  List<SharedFile>? _files;
  int _failed = 0, _at = 0, _done = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.shared.files.then((r) {
      if (!mounted) return;
      setState(() {
        _files = r.files;
        _failed = r.failed;
      });
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final files = _files;
    if (files == null || _busy || (files.isEmpty && _text.text.trim().isEmpty)) return;
    setState(() => _busy = true);
    final ready = <ReadyFile>[];
    try {
      for (final f in files) {
        ready.add(await readyShared(f));
        if (mounted) setState(() => _done++);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _done = 0;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't get this ready. Check the free space on your phone.")));
      return;
    }
    if (!mounted) return; // they went back: nothing is sent
    final text = _text.text.trim();
    // Words go under the first photo or video; with other files they are a message.
    final under = ready.indexWhere((f) => f.kind == MsgKind.image || f.kind == MsgKind.video);
    final ms = Messenger.instance;
    for (final c in widget.chats.where(canSendTo)) {
      for (final (i, f) in ready.indexed) {
        ms.sendMedia(c, path: f.path, kind: f.kind, name: f.name, seconds: f.seconds, caption: i == under ? text : '', extra: f.extra == null ? null : {...f.extra!});
      }
      if (under < 0 && text.isNotEmpty) c.isReal ? ms.send(c, text) : AppState.instance.send(c, text);
    }
    for (final f in files) {
      unawaited(File(f.path).delete().then((_) {}, onError: (_) {}));
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final files = _files;
    final only = widget.shared.count == 0; // words, no files
    final names = widget.chats.map((c) => c.name).join(', ');
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(only ? 'Send message' : files != null && files.length > 1 ? 'Send ${files.length} files' : 'Send file'),
          Text('To $names', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: bc.muted)),
        ]),
      ),
      body: SafeArea(
        child: Column(children: [
          if (!only)
            Expanded(
              child: files == null
                  ? const Center(child: CircularProgressIndicator())
                  : files.isEmpty
                      ? Center(child: Padding(padding: const EdgeInsets.all(32), child: Text("The other app didn't let BAATLY open this. Attach it from inside the chat instead.", textAlign: TextAlign.center, style: TextStyle(color: bc.muted))))
                      : PageView(onPageChanged: (i) => setState(() => _at = i), children: [for (final f in files) _Look(file: f)]),
            ),
          if (files != null && files.length > 1) Padding(padding: const EdgeInsets.only(top: 6), child: Text('${_at + 1} of ${files.length}', style: TextStyle(color: bc.muted))),
          if (files != null && files.isNotEmpty && _failed > 0) _note("$_failed ${_failed == 1 ? "file couldn't" : "files couldn't"} be opened"),
          if (widget.shared.more) _note('Only the first 30 files: that is the most at once'),
          if (_busy) Padding(padding: const EdgeInsets.fromLTRB(20, 10, 20, 0), child: Column(children: [LinearProgressIndicator(value: files!.length > 1 ? _done / files.length : null), const SizedBox(height: 6), Text('Getting ready…', style: TextStyle(color: bc.muted))])),
          if (only) const Spacer(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  enabled: !_busy,
                  minLines: 1,
                  maxLines: only ? 12 : 4,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: only ? 'Message' : 'Add a caption…',
                    filled: true,
                    fillColor: bc.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(26), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FloatingActionButton(
                heroTag: 'send-shared',
                tooltip: 'Send',
                backgroundColor: context.primary,
                foregroundColor: context.onPrimary,
                onPressed: _busy || files == null || (files.isEmpty && _text.text.trim().isEmpty) ? null : _send,
                child: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _note(String t) => Padding(padding: const EdgeInsets.fromLTRB(20, 6, 20, 0), child: Text(t, textAlign: TextAlign.center, style: TextStyle(color: context.bc.muted)));
}

/// One shared file: the photo, a picture of the video, or its name and size.
class _Look extends StatefulWidget {
  final SharedFile file;
  const _Look({required this.file});
  @override
  State<_Look> createState() => _LookState();
}

class _LookState extends State<_Look> with AutomaticKeepAliveClientMixin {
  Uint8List? _frame;
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.file.kind != MsgKind.video) return;
    VideoCompress.getByteThumbnail(widget.file.path, quality: 70, position: -1).then((b) {
      if (mounted && b != null) setState(() => _frame = b);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final f = widget.file, bc = context.bc;
    final info = Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(28)),
        child: Icon(switch (f.kind) { MsgKind.image => Icons.photo_rounded, MsgKind.video => Icons.movie_rounded, MsgKind.voice => Icons.music_note_rounded, _ => Icons.insert_drive_file_rounded }, size: 44, color: context.primary),
      ),
      const SizedBox(height: 16),
      Text(f.name, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      const SizedBox(height: 4),
      Text(MediaFiles.size(File(f.path).existsSync() ? File(f.path).lengthSync() : 0), style: TextStyle(color: bc.muted)),
    ]);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: f.kind == MsgKind.image
            ? ClipRRect(borderRadius: BorderRadius.circular(20), child: Image.file(File(f.path), cacheWidth: 1400, errorBuilder: (_, __, ___) => info))
            : _frame != null
                ? Stack(alignment: Alignment.center, children: [ClipRRect(borderRadius: BorderRadius.circular(20), child: Image.memory(_frame!)), const Icon(Icons.play_circle_fill_rounded, size: 68, color: Colors.white)])
                : info,
      ),
    );
  }
}
