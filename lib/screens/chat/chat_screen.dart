import '../call/voice_ui.dart';
import '../../data/story_film.dart';
import '../../data/file_finder.dart';
import 'file_suggest.dart';
import '../call/call_about_ui.dart';
import '../../data/call_about.dart';
import 'emoji_message.dart';
import 'sticker_panel.dart';
import '../settings/change_number.dart';
import 'welcome_ui.dart';
import 'undo_pill.dart';
import 'living_scene.dart';
import 'branch_ui.dart';
import '../../data/living.dart';
import 'member_tags.dart';
import '../../data/assistant.dart';
import 'assistant_ui.dart';
import 'ghost_send.dart';
import 'once_voice.dart';
import '../../widgets/mini_bubble.dart';
import '../../widgets/spoiler.dart';
import '../../widgets/dust.dart';
import '../../widgets/states.dart';
import '../settings/identities_screen.dart';
import 'screen_share_ui.dart';
import 'capsule_animation.dart';
import 'capsule_screens.dart';
import 'rewind_screen.dart';
import 'memory_lane_screen.dart';
import '../../data/status_service.dart';
import '../home/status_tab.dart';
import '../settings/wallpaper_screen.dart';
import '../../widgets/photo_viewer.dart';
import 'shared_cards.dart';
import '../settings/quick_replies.dart';
import '../../data/secure_screen.dart';
import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:record/record.dart';
import 'package:video_compress/video_compress.dart';
import 'package:video_player/video_player.dart';

import '../../data/app_state.dart';
import '../../data/api.dart' show ApiException;
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/palettes.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'chat_info_screen.dart';
import 'media_widgets.dart';
import 'cards.dart';
import 'group_screens.dart';
import 'chat_tools.dart';
import 'location.dart';
import 'gif_panel.dart';
import 'links.dart';
import 'message_menu.dart';
import 'photo_screen.dart';
import 'camera_screen.dart';
import 'request_card.dart';
import 'topics.dart';
import '../../theme/topic_colors.dart';
import 'safety_screens.dart';
import 'message_tools.dart';
import 'broadcast.dart';
import 'translate_ui.dart';
import '../../data/translate.dart';
import '../../data/calls.dart';
import '../../data/group_calls.dart';
import '../../data/media.dart';
import '../../data/stickers.dart';
import 'package:image_cropper/image_cropper.dart';

class ChatScreen extends StatefulWidget {
  final Chat chat;
  /// "Reply privately": the group message being answered ('g' group, 'n' who, 't' what).
  final Map<String, dynamic>? quote;
  const ChatScreen({super.key, required this.chat, this.quote});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  Message? _replyTo;
  late Map<String, dynamic>? _quote = widget.quote;
  // WhatsApp-style selection: long-press a message.
  final Set<String> _sel = {};
  Message? _editing;
  /// Saved Messages: All, Reminders, Documents, Important or Tasks.
  String _tab = 'all';

  List<Message> get _selMsgs => chat.messages.where((m) => _sel.contains(m.id)).toList();

  bool _canEdit(Message m) =>
      m.fromMe && !m.deleted && m.kind == MsgKind.text && m.media?['mr'] == null && m.media?['wo'] != true && m.media?['un'] == null && DateTime.now().difference(m.time).inMinutes < 5;

  void _clearSel() {
    if (_sel.isNotEmpty) setState(() => _sel.clear());
  }

  void _onLongPress(Message m, BuildContext bubble) {
    if (m.kind == MsgKind.system || m.kind == MsgKind.call) return;
    HapticFeedback.vibrate(); // a real buzz; the "impact" kind is barely felt
    final box = bubble.findRenderObject() as RenderBox?;
    if (_sel.isNotEmpty || m.deleted || box == null || !box.attached) {
      setState(() => _sel.add(m.id)); // already picking messages: one more
      return;
    }
    _focus.unfocus();
    void picked(Future<void> Function() then) {
      setState(() => _sel.add(m.id));
      then();
    }

    final sched = m.media?['sched'] != null;
    showMessageMenu(
      bubble,
      box: box,
      mine: m.fromMe,
      reaction: m.reaction,
      onReact: (e) => AppState.instance.react(m, e),
      bubble: _Bubble(m: m, chat: chat, onLongPress: (_) {}, onTap: () {}, onReply: (_) {}),
      options: () => [
        MessageAction(Icons.reply_rounded, 'Reply', () {
          setState(() {
            _replyTo = m;
            _editing = null;
          });
          _focus.requestFocus();
        }),
        if (_canEdit(m)) MessageAction(Icons.edit_outlined, 'Edit', () => _startEdit(m)),
        if (m.text.trim().isNotEmpty)
          MessageAction(Icons.content_copy_rounded, 'Copy', locked: chat.noShare, () async {
            if (sharingIsOff(context, chat)) return;
            await Clipboard.setData(ClipboardData(text: m.text));
            _toast('Message copied');
          }),
        if (chat.isRealGroup && !m.fromMe && m.from != null) MessageAction(Icons.person_outline_rounded, 'Reply privately', () => _replyPrivately(m)),
        if (m.media?['once'] != true) MessageAction(Icons.shortcut_rounded, 'Forward', locked: chat.noShare, () => sharingIsOff(context, chat) ? null : picked(_forwardSelected)),
        if (m.kind == MsgKind.text && m.text.trim().isNotEmpty)
          m.media?['tr'] != null
              ? MessageAction(Icons.translate_rounded, 'Hide translation', () {
                  m.media?.remove('tr');
                  AppState.instance.changed();
                })
              : MessageAction(Icons.translate_rounded, 'Translate', () => translateMessage(context, chat, m)),
        MessageAction(m.starred ? Icons.star_rounded : Icons.star_outline_rounded, m.starred ? 'Unstar' : 'Star', () => AppState.instance.toggleStar(m)),
        if (chat.isReal && !sched)
          Messenger.instance.reminders.containsKey(m.id)
              ? MessageAction(Icons.notifications_off_outlined, 'Remove reminder', () => Messenger.instance.clearReminder(m))
              : MessageAction(Icons.notifications_none_rounded, 'Remind me', () => remindMe(context, chat, m)),
        if (_inTopics(m) && m.media?['once'] != true && Messenger.instance.canUseTopics(chat)) MessageAction(Icons.fork_right_rounded, 'Start a branch', () => startBranch(context, chat, m)),
        if (chat.liveTopics.isNotEmpty && !sched && Messenger.instance.canUseTopics(chat)) MessageAction(Icons.label_outline_rounded, 'Move to topic', () => moveMessages(context, chat, [m])),
        if (chat.isNotes && m.kind == MsgKind.text)
          Assistant.isTask(m)
              ? MessageAction(Icons.remove_done_rounded, 'Remove from tasks', () => Assistant.setTask(m, false))
              : MessageAction(Icons.task_alt_rounded, 'Add to tasks', () => Assistant.setTask(m, true)),
        if (chat.isNotes && (m.kind == MsgKind.image || m.kind == MsgKind.doc)) MessageAction(Icons.drive_file_move_outline, 'Put in a folder', () => pickFolder(context, m)),
        MessageAction(Icons.check_circle_outline_rounded, 'Select, pin, more', () => setState(() => _sel.add(m.id))),
        MessageAction(Icons.delete_outline_rounded, 'Delete', () => picked(_deleteSelected), danger: true),
      ],
    );
  }

  /// Answers a group message in the private chat with whoever wrote it.
  Future<void> _replyPrivately(Message m) async {
    final to = await Messenger.instance.chatForUser(m.from!);
    if (!mounted) return;
    if (to == null) {
      _toast("Couldn't open their chat. Check your internet.");
      return;
    }
    final words = switch (m.kind) {
      MsgKind.text => m.text.split('\n').where((l) => !l.startsWith('↪ ')).join(' ').trim(),
      _ => messagePreview(m).$2,
    };
    final quote = {'g': chat.name, 'n': Messenger.instance.nameIn(chat, m.from!), 't': words.length > 160 ? '${words.substring(0, 160)}…' : words};
    AppState.instance.openChat(to);
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: to, quote: quote)));
  }

  void _onTapMsg(Message m) {
    if (_sel.isEmpty) return;
    setState(() => _sel.contains(m.id) ? _sel.remove(m.id) : _sel.add(m.id));
  }

  void _startEdit(Message m) {
    _clearSel();
    final lines = m.text.split('\n');
    final body = lines.first.startsWith('↪ ') ? lines.skip(1).join('\n') : m.text;
    setState(() {
      _editing = m;
      _replyTo = null;
    });
    _ctrl.text = body;
    _ctrl.selection = TextSelection.collapsed(offset: body.length);
    _focus.requestFocus();
  }

  Future<void> _deleteSelected() async {
    final ms = _selMsgs;
    if (ms.isEmpty) return;
    final everyone = ms.every((m) => m.fromMe && !m.deleted && DateTime.now().difference(m.time).inMinutes < 5);
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(ms.length == 1 ? 'Delete message?' : 'Delete ${ms.length} messages?'),
        actions: [
          if (everyone) TextButton(onPressed: () => Navigator.pop(d, 'all'), child: const Text('Delete for everyone')),
          TextButton(onPressed: () => Navigator.pop(d, 'me'), child: const Text('Delete for me')),
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        ],
      ),
    );
    if (r == null) {
      _clearSel(); // Cancel also ends the selection
      return;
    }
    if (r == 'all') {
      for (final m in ms) {
        Messenger.instance.deleteForEveryone(chat, m);
      }
    } else {
      AppState.instance.dissolve(chat, ms);
    }
    _clearSel();
  }

  Future<void> _forwardSelected() async {
    if (sharingIsOff(context, chat)) return;
    final all = _selMsgs.where((m) => !m.deleted).toList();
    final ms = all.where((m) => m.media?['once'] != true).toList();
    _clearSel();
    if (all.length > ms.length) _toast("What can be opened once can't be forwarded");
    if (ms.length == 1) {
      await forwardMessage(context, ms.first);
    } else if (ms.isNotEmpty) {
      await forwardMany(context, ms);
    }
  }

  /// What can be in a topic: sent messages, not calls or notices.
  static bool _inTopics(Message m) => !m.deleted && m.kind != MsgKind.system && m.kind != MsgKind.call && m.media?['sched'] == null && m.media?['un'] == null;

  /// All of the chat except its branches, or just the topic on screen.
  Iterable<Message> get _shownMessages => chat.topicById(chat.openTopic) == null ? chat.messages.where((m) => !chat.inBranch(m)) : chat.messages.where((m) => m.topic == chat.openTopic);

  Widget _msgRow(Message m) {
    final branches = m.deleted ? const <Topic>[] : chat.branchesOf(m);
    final row = _SwipeToReply(
      key: ValueKey('sw_${m.id}'),
      onReply: () {
        setState(() => _replyTo = m);
        _focus.requestFocus();
      },
      child: _Bubble(
        key: ValueKey(m.id),
        m: m,
        chat: chat,
        selected: _sel.contains(m.id),
        selecting: _sel.isNotEmpty,
        onLongPress: (ctx) => _onLongPress(m, ctx),
        onTap: () => m.media?['sched'] != null ? scheduledOptions(context, chat, m) : _onTapMsg(m),
        onReply: (x) => setState(() => _replyTo = x),
        onUndo: () => _undo(m),
      ),
    );
    if (branches.isEmpty) return row;
    return Column(crossAxisAlignment: m.fromMe ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
      row,
      for (final t in branches)
        BranchChip(topic: t, count: chat.messages.where((x) => x.topic == t.id && !x.deleted).length, onTap: () => Messenger.instance.showTopic(chat, t.id)),
    ]);
  }

  /// Undo time: the message comes back into the typing box, as if it had never been sent.
  Future<void> _undo(Message m) async {
    final bool ok;
    try {
      ok = await Messenger.instance.undoSend(chat, m);
    } catch (_) {
      _toast("Couldn't take it back. Check your internet.");
      return;
    }
    if (!mounted) return;
    if (!ok) {
      _toast('Too late, it has already gone out');
      return;
    }
    if (m.kind == MsgKind.text && m.media?['mr'] == null) {
      var text = '${m.media?['orig'] ?? m.text}';
      final lines = m.text.split('\n');
      Message? to;
      if (lines.first.startsWith('↪ ')) {
        final asked = lines.first.substring(2);
        to = chat.messages.where((x) => x.text.split('\n').first == asked).lastOrNull;
        if (m.media?['orig'] == null) text = lines.skip(1).join('\n');
      }
      final typed = _ctrl.text.trim();
      _ctrl.text = typed.isEmpty ? text : '$text\n$typed';
      _ctrl.selection = TextSelection.collapsed(offset: text.length);
      setState(() {
        _editing = null;
        if (to != null) _replyTo = to;
        if (m.media?['gq'] is Map) _quote = (m.media!['gq'] as Map).cast<String, dynamic>();
      });
      _watchLink();
    }
    _toast('Taken back. ${chat.isGroup ? 'Nobody' : '${chat.name.split(' ').first} never'} got it', duration: const Duration(seconds: 2));
  }

  // ------------------------------------------------------------------ living messages
  Living? _scene;
  int _sceneNo = 0;

  /// The newest message asks for a scene that hasn't played yet.
  void _lookForScene() {
    if (!mounted || _scene != null || !AppState.instance.livingMessages || chat.isNotes || chat.isBroadcast || chat.request) return;
    if (_recording || _sel.isNotEmpty || MediaQuery.maybeDisableAnimationsOf(context) == true || ModalRoute.of(context)?.isCurrent == false) return;
    if (WidgetsBinding.instance.lifecycleState != null && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (_scroll.hasClients && _scroll.offset > 250) return; // reading something older
    final hit = LivingMessages.next(_shownMessages, DateTime.now());
    if (hit == null) return;
    Messenger.instance.saveSoon();
    // The bubble lands first.
    Timer(const Duration(milliseconds: 350), () {
      if (mounted && _scene == null) {
        setState(() {
          _scene = hit.$2;
          _sceneNo++;
        });
      }
    });
  }

  PreferredSizeWidget _selectionBar() {
    final ms = _selMsgs;
    final one = ms.length == 1 ? ms.first : null;
    final allStarred = ms.isNotEmpty && ms.every((m) => m.starred);
    return AppBar(
      leading: IconButton(onPressed: _clearSel, icon: const Icon(Icons.arrow_back_rounded)),
      title: Text('${ms.length}'),
      actions: [
        if (one != null && !one.deleted)
          IconButton(
            tooltip: 'Reply',
            onPressed: () {
              _clearSel();
              setState(() {
                _replyTo = one;
                _editing = null;
              });
              _focus.requestFocus();
            },
            icon: const Icon(Icons.reply_rounded),
          ),
        if (one != null && _canEdit(one)) IconButton(tooltip: 'Edit', onPressed: () => _startEdit(one), icon: const Icon(Icons.edit_outlined)),
        IconButton(
          tooltip: allStarred ? 'Unstar' : 'Star',
          onPressed: () {
            for (final m in ms) {
              if (m.starred == allStarred) AppState.instance.toggleStar(m);
            }
            _clearSel();
          },
          icon: Icon(allStarred ? Icons.star_rounded : Icons.star_outline_rounded),
        ),
        IconButton(tooltip: 'Delete', onPressed: _deleteSelected, icon: const Icon(Icons.delete_outline_rounded)),
        if (ms.any((m) => !m.deleted)) IconButton(tooltip: 'Forward', onPressed: _forwardSelected, icon: const Icon(Icons.shortcut_rounded)),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (const {'copy', 'sticker'}.contains(v) && sharingIsOff(context, chat)) return;
            switch (v) {
              case 'copy':
                await Clipboard.setData(ClipboardData(text: ms.map((m) => m.text).where((t) => t.isNotEmpty).join('\n')));
                _toast(ms.length == 1 ? 'Message copied' : 'Messages copied');
              case 'pin':
                Messenger.instance.pin(chat, chat.pinnedId == one!.id ? null : one);
              case 'sticker':
                await StickerStore.instance.load();
                await StickerStore.instance.add(one!.mediaPath!);
                _toast('Added to your stickers');
              case 'info':
                _clearSel();
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MessageInfoScreen(chat: chat, m: one!, bubble: _InfoBubble(m: one!))));
                return;
              case 'remind':
                _clearSel();
                await remindMe(context, chat, one!);
                return;
              case 'unremind':
                await Messenger.instance.clearReminder(one!);
              case 'translate':
                _clearSel();
                await translateMessage(context, chat, one!);
                return;
              case 'untranslate':
                one!.media?.remove('tr');
                AppState.instance.changed();
              case 'topic':
                _clearSel();
                await moveMessages(context, chat, ms.where(_inTopics).toList());
                return;
              case 'select':
                setState(() => _sel.addAll(_shownMessages.where((m) => m.kind != MsgKind.system && m.kind != MsgKind.call).map((m) => m.id)));
                return;
            }
            _clearSel();
          },
          itemBuilder: (_) => [
            if (ms.any((m) => m.text.trim().isNotEmpty && !m.deleted)) const PopupMenuItem(value: 'copy', child: Text('Copy')),
            if (one != null && !one.deleted && (!chat.isRealGroup || Messenger.instance.canEditGroup(chat)))
              PopupMenuItem(value: 'pin', child: Text(chat.pinnedId == one.id ? 'Unpin' : 'Pin')),
            if (one != null && one.media?['stk'] == true && one.mediaPath != null && File(one.mediaPath!).existsSync())
              const PopupMenuItem(value: 'sticker', child: Text('Add to my stickers')),
            if (one != null && one.fromMe && !one.deleted && chat.isReal && !chat.isNotes && !chat.isBroadcast && one.media?['sched'] == null)
              const PopupMenuItem(value: 'info', child: Text('Info')),
            if (one != null && !one.deleted && chat.isReal && one.media?['sched'] == null)
              Messenger.instance.reminders.containsKey(one.id)
                  ? const PopupMenuItem(value: 'unremind', child: Text('Remove reminder'))
                  : const PopupMenuItem(value: 'remind', child: Text('Remind me')),
            if (one != null && !one.deleted && one.kind == MsgKind.text && one.text.trim().isNotEmpty)
              one.media?['tr'] != null
                  ? const PopupMenuItem(value: 'untranslate', child: Text('Hide translation'))
                  : const PopupMenuItem(value: 'translate', child: Text('Translate')),
            if (ms.any(_inTopics) && Messenger.instance.canUseTopics(chat)) const PopupMenuItem(value: 'topic', child: Text('Move to topic')),
            const PopupMenuItem(value: 'select', child: Text('Select all')),
          ],
        ),
      ],
    );
  }
  Map<String, dynamic>? _lp; // link preview for the text being typed
  String? _lpFor, _lpOff;
  Timer? _lpTimer;

  // Files that fit what is being written, and the one chosen.
  List<FoundFile> _files = const [];
  FoundFile? _file;
  Timer? _fileTimer;
  /// "No" was tapped: not again in this message.
  bool _filesOff = false;

  void _watchFiles() {
    _fileTimer?.cancel();
    final t = _ctrl.text;
    if (t.trim().isEmpty) _filesOff = false;
    if (_file != null || _filesOff || _editing != null || !chat.isReal || t.trim().isEmpty) {
      if (_files.isNotEmpty) setState(() => _files = const []);
      return;
    }
    _fileTimer = Timer(const Duration(milliseconds: 280), () async {
      final found = await FileFinder.instance.find(t);
      if (mounted && _ctrl.text == t && _file == null && !_filesOff) setState(() => _files = found);
    });
  }

  Future<void> _sendFile(FoundFile f, String caption) async {
    if (f.size > 2 * 1024 * 1024 * 1024) return _toast('Files up to 2 GB can be sent');
    final kept = await FileFinder.instance.bring(f, toSend: true);
    if (kept == null) return _toast("Couldn't open ${f.name}. It may have been moved or deleted.");
    _sendMedia(kept, MsgKind.doc, name: f.name, caption: caption);
  }

  void _watchLink() {
    final url = firstUrl(_ctrl.text);
    if (url == null) {
      if (_lp != null || _lpFor != null) setState(() => _lp = _lpFor = null);
      return;
    }
    if (url == _lpFor || url == _lpOff) return;
    _lpFor = url;
    _lp = null;
    _lpTimer?.cancel();
    _lpTimer = Timer(const Duration(milliseconds: 500), () async {
      final p = await fetchLinkPreview(url);
      if (!mounted || _lpFor != url) return;
      setState(() => _lp = p);
    });
  }
  final _rec = AudioRecorder();
  bool _recording = false; // mic is live (holding or locked)
  bool _recLocked = false; // slid up: hands-free
  bool _recPaused = false;
  bool _recOnce = false; // can be played one time
  bool _holding = false; // finger is still on the mic
  Offset _drag = Offset.zero; // finger travel while holding
  DateTime? _recStart; // start of the current (unpaused) stretch
  Duration _recAccum = Duration.zero; // time recorded before the last pause
  Future<void>? _recStarting;
  Timer? _recTimer;
  StreamSubscription<Amplitude>? _ampSub;
  final List<double> _amps = [];
  String? _recPath;
  bool _emoji = false;
  int _panel = 0; // 0 emoji, 1 stickers, 2 GIF
  bool _emojiSearch = false;
  final _focus = FocusNode();

  Chat get chat => widget.chat;

  void _toast(String t, {Duration duration = const Duration(seconds: 3)}) {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar(); // never queue up behind an old one
    m.showSnackBar(SnackBar(content: Text(t), duration: duration));
  }

  void _sendMedia(String path, MsgKind kind, {String caption = '', String? name, int seconds = 0, bool once = false, bool spoiler = false}) {
    if (chat.isReal) {
      Messenger.instance.sendMedia(chat, path: path, kind: kind, caption: caption, name: name, seconds: seconds, once: once, extra: spoiler && !once ? {'sp': true} : null);
    } else {
      final s = AppState.instance;
      chat.messages.add(Message(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        text: caption,
        fromMe: true,
        time: DateTime.now(),
        kind: kind,
        voiceSeconds: seconds,
        mediaPath: path,
        media: {'name': name ?? path.split('/').last, 'type': kind.name},
      ));
      s.changed();
    }
  }

  /// Copies a picked file into BAATLY's own folder (pickers use temp files).
  Future<String> _keep(String src, String name) async {
    final dir = await MediaFiles.dir();
    final safe = name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final dest = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$safe');
    await File(src).copy(dest.path);
    return dest.path;
  }

  Future<void> _pickImage(ImageSource src) async {
    XFile? f;
    try {
      final hd = AppState.instance.hdPhotos;
      f = await ImagePicker().pickImage(source: src, maxWidth: hd ? 4096 : 1600, imageQuality: hd ? 95 : 80);
    } catch (_) {
      _toast('Camera / photos permission needed');
      return;
    }
    if (f == null || !mounted) return;
    final r = await Navigator.of(context).push<(String, bool, bool)>(MaterialPageRoute(builder: (_) => SendPhotoScreen(path: f!.path, to: chat.name)));
    if (r == null) return;
    final kept = await _keep(f.path, f.name.isEmpty ? 'photo.jpg' : f.name);
    _sendMedia(kept, MsgKind.image, caption: r.$1, name: 'photo.jpg', once: r.$2, spoiler: r.$3);
  }

  void _sendSticker(String path, {String? pack}) {
    if (chat.isReal) {
      // 'bs': one that every BAATLY has, so it is there at once on their side too.
      Messenger.instance.sendMedia(chat, path: path, kind: MsgKind.image, name: path.toLowerCase().endsWith('.webp') ? 'sticker.webp' : 'sticker.png', extra: {'stk': true, if (pack != null) 'bs': pack});
    } else {
      _sendMedia(path, MsgKind.image, name: 'sticker.png');
    }
  }

  void _sendKlipy(String path, {required bool sticker}) {
    if (sticker) {
      _sendSticker(path);
    } else if (chat.isReal) {
      Messenger.instance.sendMedia(chat, path: path, kind: MsgKind.image, name: 'anim.gif', extra: {'gif': true});
    } else {
      _sendMedia(path, MsgKind.image, name: 'anim.gif');
    }
  }

  Future<void> _createSticker() async {
    XFile? f;
    try {
      f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600);
    } catch (_) {
      _toast('Photos permission needed');
      return;
    }
    if (f == null || !mounted) return;
    // Like WhatsApp: cut the subject out of the photo automatically.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(child: Text('Removing background…')),
        ]),
      ),
    );
    final cut = await StickerStore.cutOut(f.path);
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (cut != null) {
      await StickerStore.instance.add(cut);
      _toast('Added to your stickers');
      return;
    }
    _toast("Couldn't find a clear subject. Crop the photo instead.");
    CroppedFile? c;
    try {
      c = await ImageCropper().cropImage(
        sourcePath: f.path,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        maxWidth: 512,
        maxHeight: 512,
        compressFormat: ImageCompressFormat.png,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Make a sticker',
            toolbarColor: Colors.black,
            toolbarWidgetColor: Colors.white,
            statusBarLight: false,
            backgroundColor: Colors.black,
            lockAspectRatio: true,
          ),
        ],
      );
    } catch (_) {}
    if (c == null) return;
    await StickerStore.instance.add(c.path);
    _toast('Added to your stickers');
  }

  Future<void> _pickGif() async {
    FilePickerResult? r;
    try {
      r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['gif']);
    } catch (_) {
      _toast('Storage permission needed');
      return;
    }
    final f = r?.files.single;
    if (f?.path == null) return;
    if ((f!.size) > 16 * 1024 * 1024) {
      _toast('This GIF is too large');
      return;
    }
    final kept = await _keep(f.path!, 'anim.gif');
    if (chat.isReal) {
      Messenger.instance.sendMedia(chat, path: kept, kind: MsgKind.image, name: 'anim.gif', extra: {'gif': true});
    } else {
      _sendMedia(kept, MsgKind.image, name: 'anim.gif');
    }
    setState(() => _emoji = false);
  }

  Future<void> _pickVideo() async {
    XFile? f;
    try {
      f = await ImagePicker().pickVideo(source: ImageSource.gallery);
    } catch (_) {
      _toast('Photos permission needed');
      return;
    }
    if (f == null || !mounted) return;
    final s = await Navigator.of(context).push<CameraShot>(MaterialPageRoute(builder: (_) => VideoReviewScreen(path: f!.path, to: chat.name)));
    if (s != null) await _sendVideoPath(f.path, f.name, caption: s.caption, spoiler: s.spoiler);
  }

  Future<void> _openCamera() async {
    final shots = await CameraScreen.open(context, chat.name);
    if (shots == null) return;
    for (final s in shots) {
      if (s.video) {
        await _sendVideoPath(s.path, 'video.mp4', note: s.note, caption: s.caption, spoiler: s.spoiler);
      } else {
        final kept = await _keep(s.path, s.path.toLowerCase().endsWith('.png') ? 'photo.png' : 'photo.jpg');
        _sendMedia(kept, MsgKind.image, caption: s.caption, name: 'photo.jpg', once: s.once, spoiler: s.spoiler);
      }
    }
  }

  Future<void> _sendVideoPath(String path, String pickedName, {bool note = false, String caption = '', bool spoiler = false}) async {
    final f = XFile(path, name: pickedName);
    final size = await File(f.path).length();
    if (size > 500 * 1024 * 1024) {
      _toast('This video is too large');
      return;
    }
    int secs = 0;
    try {
      final c = VideoPlayerController.file(File(f.path));
      await c.initialize();
      secs = c.value.duration.inSeconds;
      await c.dispose();
    } catch (_) {}
    // Compress like WhatsApp (~720p) and grab a preview frame.
    var src = f.path;
    String? thumb;
    if (mounted) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const AlertDialog(content: Row(children: [CircularProgressIndicator(), SizedBox(width: 18), Text('Preparing video…')])),
      );
    }
    try {
      final frame = await VideoCompress.getByteThumbnail(f.path, quality: 60, position: -1);
      if (frame != null) thumb = await MediaFiles.thumbFromBytes(frame);
      final info = await VideoCompress.compressVideo(f.path, quality: VideoQuality.Res1280x720Quality, deleteOrigin: false, includeAudio: true);
      if (info?.path != null && (info!.filesize ?? size) < size) src = info.path!;
    } catch (_) {
      // Fall back to the original file.
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    final finalSize = await File(src).length();
    if (finalSize > 2 * 1024 * 1024 * 1024) {
      _toast('Videos up to 2 GB can be sent');
      return;
    }
    final name = f.name.isEmpty ? 'video.mp4' : f.name;
    if (src != f.path) await StoryFilm.forgetPlace(File(src));
    final kept = await _keep(src, name.toLowerCase().endsWith('.mp4') ? name : '$name.mp4');
    if (chat.isReal) {
      Messenger.instance.sendMedia(chat, path: kept, kind: MsgKind.video, caption: caption, name: name, seconds: secs, extra: {if (thumb != null) 'thumb': thumb, if (note) 'note': true, if (spoiler) 'sp': true});
    } else {
      _sendMedia(kept, MsgKind.video, name: name, seconds: secs);
    }
  }

  Future<void> _pickAudio() async {
    FilePickerResult? r;
    try {
      r = await FilePicker.platform.pickFiles(type: FileType.audio);
    } catch (_) {
      _toast("Couldn't open audio files");
      return;
    }
    final f = r?.files.single;
    if (f == null || f.path == null) return;
    if (f.size > 2 * 1024 * 1024 * 1024) {
      _toast('Audio up to 2 GB can be sent');
      return;
    }
    var secs = 0;
    try {
      final p = AudioPlayer();
      secs = (await p.setFilePath(f.path!))?.inSeconds ?? 0;
      await p.dispose();
    } catch (_) {}
    final kept = await _keep(f.path!, f.name);
    if (chat.isReal) {
      Messenger.instance.sendMedia(chat, path: kept, kind: MsgKind.voice, name: f.name, seconds: secs, extra: {'audio': true});
    } else {
      _sendMedia(kept, MsgKind.voice, name: f.name, seconds: secs);
    }
  }

  Future<void> _pickDoc() async {
    FilePickerResult? r;
    try {
      // Documents first; the picker still lets you browse to any other file.
      r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const [
          'pdf', 'doc', 'docx', 'xls', 'xlsx', 'csv', 'ppt', 'pptx', 'txt', 'rtf', 'odt', 'ods', 'odp',
          'zip', 'rar', '7z', 'apk', 'epub', 'json', 'xml', 'html',
          // Audio files too (they play right in the chat).
          'mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac', 'amr',
        ],
      );
    } catch (_) {
      _toast("Couldn't open files");
      return;
    }
    final f = r?.files.single;
    if (f == null || f.path == null) return;
    if (f.size > 2 * 1024 * 1024 * 1024) {
      _toast('Files up to 2 GB can be sent');
      return;
    }
    final kept = await _keep(f.path!, f.name);
    _sendMedia(kept, MsgKind.doc, name: f.name);
  }

  Future<void> _card(Widget screen) async {
    final md = await Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute(builder: (_) => screen));
    if (md == null) return;
    // Taken now: sending clears these from the card once it is locked.
    final pieces = md['type'] == 'capsule' ? CapsulePiece.from(md['src'] as List? ?? [], md['note'] as String? ?? '') : null;
    final (title, at) = ('${md['title'] ?? ''}', md['at']);
    Messenger.instance.sendCard(chat, Messenger.kindOf(md['type'] as String?), md);
    if (pieces != null && at is int && mounted) {
      await CapsuleAnimation.play(context, lock: true, title: title, date: capsuleDate(DateTime.fromMillisecondsSinceEpoch(at)), pieces: pieces);
    }
  }

  Future<void> _shareScreen() => shareScreenInChat(context, chat);

  Future<void> _sendLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _toast('Turn on location (GPS) first');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        _toast('Allow location to share it');
        return;
      }
      _toast('Getting your location…');
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Send your current location?'),
          content: Text('Accurate to about ${pos.accuracy.round()} m'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Send')),
          ],
        ),
      );
      if (ok == true) Messenger.instance.sendCard(chat, MsgKind.location, {'type': 'location', 'lat': pos.latitude, 'lng': pos.longitude});
    } catch (e) {
      _toast("Couldn't get location ($e)");
    }
  }

  void _attach() {
    final bc = context.bc;
    Widget item(IconData i, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            Navigator.pop(context);
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              RoundIconChrome(icon: i, size: 58),
              const SizedBox(height: 8),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: bc.text)),
            ]),
          ),
        );
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: GridView(
            shrinkWrap: true,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisExtent: 90 + MediaQuery.textScalerOf(sheet).scale(18)),
            children: [
              item(Icons.photo_library_rounded, 'Gallery', () => _pickImage(ImageSource.gallery)),
              item(Icons.photo_camera_rounded, 'Camera', _openCamera),
              item(Icons.location_on_rounded, 'Location', () async {
                final md = await Navigator.of(context).push<Map<String, dynamic>>(MaterialPageRoute(builder: (_) => const SendLocationScreen()));
                if (md == null) return;
                if (md['live'] == true) {
                  Messenger.instance.shareLive(chat, md);
                } else {
                  Messenger.instance.sendCard(chat, MsgKind.location, md);
                }
              }),
              item(Icons.person_rounded, 'Contact', () => _card(const ShareContactScreen())),
              item(Icons.insert_drive_file_rounded, 'Document', _pickDoc),
              item(Icons.poll_rounded, 'Poll', () => _card(const PollCreateScreen())),
              item(Icons.event_rounded, 'Event', () => _card(const EventCreateScreen())),
              item(Icons.videocam_rounded, 'Video', _pickVideo),
              if (!chat.isBroadcast) item(Icons.checklist_rounded, 'Checklist', () => _card(const ChecklistCreateScreen())),
              if (!chat.isBroadcast && !chat.isNotes) item(Icons.currency_rupee_rounded, 'Hisaab', () => _card(const LedgerCreateScreen())),
              if (!chat.isBroadcast && chat.isReal) item(Icons.lock_clock_rounded, 'Capsule', () => _card(const CapsuleCreateScreen())),
              if (chat.peerId != null && !chat.isGroup && !chat.isNotes) item(Icons.screen_share_rounded, 'Share screen', _shareScreen),
            ],
          ),
        ),
      ),
    );
  }

  Duration get _recElapsed =>
      _recAccum + (_recStart == null || _recPaused ? Duration.zero : DateTime.now().difference(_recStart!));

  // Finger goes down on the mic: start straight away, like WhatsApp.
  void _micDown() {
    if (_recording || _recStarting != null) return;
    _holding = true;
    _drag = Offset.zero;
    _recStarting = _startRecording().whenComplete(() => _recStarting = null);
  }

  void _micMove(Offset delta) {
    if (!_holding || _recLocked) return;
    _drag += delta;
    if (_drag.dx < -110) {
      _holding = false;
      HapticFeedback.lightImpact();
      _stopRecording(send: false);
      return;
    }
    if (_drag.dy < -90) {
      HapticFeedback.mediumImpact();
      setState(() {
        _recLocked = true;
        _holding = false;
        _drag = Offset.zero;
      });
      return;
    }
    setState(() {});
  }

  Future<void> _micUp({bool cancelled = false}) async {
    if (!_holding) return;
    _holding = false;
    await _recStarting;
    if (!_recording || _recLocked) return;
    if (cancelled) {
      _stopRecording(send: false);
    } else if (_recElapsed.inMilliseconds < 700) {
      _stopRecording(send: false);
      _toast('Hold to record, release to send', duration: const Duration(milliseconds: 1200));
    } else {
      _stopRecording(send: true);
    }
  }

  Future<void> _startRecording() async {
    try {
      if (!await _rec.hasPermission()) {
        _holding = false;
        _toast('Allow microphone to record voice notes');
        return;
      }
      if (!_holding) return; // let go while the permission box was up
      final dir = await MediaFiles.dir();
      _recPath = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      // Mono speech quality: a quarter of the old size, so it uploads much faster.
      await _rec.start(
          const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 22050, numChannels: 1),
          path: _recPath!);
      HapticFeedback.mediumImpact();
      _amps.clear();
      _ampSub = _rec.onAmplitudeChanged(const Duration(milliseconds: 90)).listen((a) {
        if (_recPaused) return;
        final v = ((a.current + 50) / 50).clamp(0.06, 1.0).toDouble();
        _amps.add(v);
        if (_amps.length > 200) _amps.removeAt(0);
        if (mounted) setState(() {});
      });
      setState(() {
        _recording = true;
        _recLocked = false;
        _recPaused = false;
        _recAccum = Duration.zero;
        _recStart = DateTime.now();
      });
      _recTimer = Timer.periodic(const Duration(milliseconds: 250), (_) => mounted ? setState(() {}) : null);
    } catch (e) {
      _holding = false;
      _toast("Couldn't start recording ($e)");
    }
  }

  Future<void> _togglePause() async {
    try {
      if (_recPaused) {
        await _rec.resume();
        setState(() {
          _recPaused = false;
          _recStart = DateTime.now();
        });
      } else {
        await _rec.pause();
        setState(() {
          _recAccum = _recElapsed;
          _recPaused = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _stopRecording({required bool send}) async {
    _recTimer?.cancel();
    _ampSub?.cancel();
    _ampSub = null;
    final secs = _recElapsed.inMilliseconds / 1000;
    final once = _recOnce;
    String? path;
    try {
      path = await _rec.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _recording = false;
        _recLocked = false;
        _recPaused = false;
        _recOnce = false;
        _holding = false;
        _drag = Offset.zero;
        _recStart = null;
        _recAccum = Duration.zero;
      });
    }
    path ??= _recPath;
    if (path == null) return;
    if (!send || secs < 0.7) {
      try {
        await File(path).delete();
      } catch (_) {}
      return;
    }
    _sendMedia(path, MsgKind.voice, name: 'voice.m4a', seconds: secs.round().clamp(1, 1 << 30), once: once);
  }

  @override
  void initState() {
    super.initState();
    AppState.instance.activeChatId = chat.id;
    _secure = chat.locked && AppState.instance.shotBlockLocked;
    if (_secure) SecureScreen.hold();
    final d = chat.draft;
    if (d != null && d.isNotEmpty) {
      _ctrl.text = d;
      _ctrl.selection = TextSelection.collapsed(offset: d.length);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Messenger.instance.openChat(chat);
      if (mounted && _quote != null) _focus.requestFocus();
      _lookForScene();
      AppState.instance.addListener(_lookForScene);
    });
    AppState.instance.addListener(_autoTranslate);
    _autoTranslate();
  }

  final Set<String> _trying = {};
  bool _translating = false;

  /// "Auto-translate this chat": translate their new text messages on this phone.
  Future<void> _autoTranslate() async {
    final to = chat.autoTranslate;
    if (to == null || _translating || !mounted) return;
    final todo = chat.messages.reversed
        .where((m) => !m.fromMe && !m.deleted && m.kind == MsgKind.text && m.text.trim().isNotEmpty && m.media?['tr'] == null && !_trying.contains(m.id))
        .take(30)
        .toList();
    if (todo.isEmpty) return;
    _translating = true;
    try {
      for (final m in todo) {
        _trying.add(m.id);
        try {
          final r = await Translate.instance.run(m.text, to: to);
          if (r.from == to) continue;
          (m.media ??= {})['tr'] = {'to': to, 'from': r.from, 't': r.text};
        } catch (_) {}
      }
      if (mounted) AppState.instance.changed();
    } finally {
      _translating = false;
    }
  }

  /// Keep what was typed but not sent as a draft (shown in the chat list).
  void _saveDraft() {
    final t = _editing != null ? '' : _ctrl.text.trim();
    final old = chat.draft;
    if (t.isEmpty) {
      if (old == null) return;
      chat.draft = null;
      chat.draftAt = null;
    } else {
      if (t == old) return;
      chat.draft = t;
      chat.draftAt = DateTime.now();
    }
    Messenger.instance.saveSoon();
    AppState.instance.changed();
  }

  bool _secure = false;

  @override
  void dispose() {
    if (chat.isNotes) Assistant.tab = 'all';
    _holdShots(false);
    if (_secure) SecureScreen.release();
    _saveDraft();
    AppState.instance.removeListener(_autoTranslate);
    AppState.instance.removeListener(_lookForScene);
    if (AppState.instance.activeChatId == chat.id) AppState.instance.activeChatId = null;
    Messenger.instance.closeChat(chat);
    _recTimer?.cancel();
    _fileTimer?.cancel();
    _lpTimer?.cancel();
    _ampSub?.cancel();
    _rec.dispose();
    _focus.dispose();
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Hold the send button.
  Future<void> _ghost() async {
    if (_ctrl.text.trim().isEmpty) return;
    unawaited(HapticFeedback.mediumImpact());
    final how = await showGhostMenu(context, online: chat.peerId != null && !chat.isGroup && !chat.request && chat.hidesOnline == false, schedule: true);
    if (how == null || !mounted) return;
    switch (how) {
      case GhostSend.normally:
        _send();
      case GhostSend.silently:
        _send(flags: {'sl': 1});
        _toast('Sent silently: no sound on their phone', duration: const Duration(seconds: 2));
      case GhostSend.noPreview:
        _send(flags: {'np': 1});
        _toast("The notification won't show the text", duration: const Duration(seconds: 2));
      case GhostSend.disappearing:
        final s = await pickVanishTime(context);
        if (s != null && mounted) _send(vanishIn: s);
      case GhostSend.schedule:
        if (await scheduleFromComposer(context, chat, _ctrl.text) && mounted) {
          _ctrl.clear();
          setState(() => _replyTo = null);
        }
      case GhostSend.whenOnline:
        final text = _ctrl.text.trim();
        final full = _replyTo == null ? text : '↪ ${_replyTo!.text.split('\n').first}\n$text';
        final lp = _lp != null && firstUrl(text) == _lp!['u'] ? _lp : null;
        try {
          Messenger.instance.stopTyping();
          await Messenger.instance.sendWhenOnline(chat, full, lp: lp, extra: _replyTo == null && _quote != null ? {'gq': _quote} : null, topic: chat.openTopic ?? chat.topicById(_replyTo?.topic)?.id ?? '');
          if (!mounted) return;
          _ctrl.clear();
          setState(() {
            _replyTo = null;
            _quote = null;
            _lp = _lpFor = _lpOff = null;
          });
          _toast('Goes out when ${chat.name} comes online', duration: const Duration(seconds: 2));
        } catch (e) {
          _toast(e is ApiException ? e.message : "Couldn't send. Check your internet.");
        }
    }
  }

  /// Messages picked for "Reply to 5": what others wrote.
  List<Message> get _answerable => _selMsgs.where((m) => !m.fromMe && !m.deleted && m.kind != MsgKind.system && m.kind != MsgKind.call).toList();

  Future<void> _multiReply() async {
    final ms = _answerable;
    final answers = await askAnswers(context, [
      for (final m in ms)
        (
          who: chat.isGroup && m.from != null ? Messenger.instance.nameIn(chat, m.from!) : '',
          asked: () {
            final t = m.kind == MsgKind.text && m.media?['mr'] == null ? m.text.split('\n').where((l) => !l.startsWith('↪ ')).join(' ').trim() : messagePreview(m).$2;
            return t.length > 140 ? '${t.substring(0, 140)}…' : t;
          }(),
        ),
    ]);
    if (answers == null || answers.isEmpty || !mounted) return;
    _clearSel();
    Messenger.instance.send(chat, multiReplyText(answers), extra: {
      'mr': [for (final a in answers) {if (a.who.isNotEmpty) 'n': a.who, 't': a.asked, 'a': a.answer}],
    }, topic: chat.openTopic ?? '');
  }

  void _send({Map<String, dynamic>? flags, int? vanishIn}) {
    final text = _ctrl.text.trim();
    final file = _file;
    if (file != null && _editing == null) {
      _ctrl.clear();
      Messenger.instance.stopTyping();
      setState(() {
        _file = null;
        _files = const [];
        _filesOff = false;
      });
      unawaited(_sendFile(file, text));
      return;
    }
    if (text.isEmpty) return;
    _fileTimer?.cancel();
    _files = const [];
    _filesOff = false;
    if (chat.isNotes && _tab == 'documents') setState(() => Assistant.tab = _tab = 'all'); // so it is seen
    Messenger.instance.stopTyping();
    final ed = _editing;
    if (ed != null) {
      final lines = ed.text.split('\n');
      final full = lines.first.startsWith('↪ ') ? '${lines.first}\n$text' : text;
      _ctrl.clear();
      setState(() => _editing = null);
      if (full != ed.text) Messenger.instance.editMessage(chat, ed, full);
      return;
    }
    // Answering something under All stays in its topic.
    final topic = chat.openTopic ?? chat.topicById(_replyTo?.topic)?.id;
    final full = _replyTo == null ? text : '↪ ${_replyTo!.text.split('\n').first}\n$text';
    final lp = _lp != null && firstUrl(text) == _lp!['u'] ? _lp : null;
    final quote = _replyTo == null ? _quote : null;
    _ctrl.clear();
    _lpTimer?.cancel();
    setState(() {
      _replyTo = null;
      _quote = null;
      _lp = _lpFor = _lpOff = null;
    });
    final to = chat.sendTranslate;
    if (to != null && chat.isReal) {
      // "Translate what I send": they get it in their language, I see what I wrote under it.
      Translate.instance.run(text, to: to).then((r) {
        final out = _replyTo == null && !full.startsWith('↪ ') ? r.text : '${full.split('\n').first}\n${r.text}';
        Messenger.instance.send(chat, out, extra: {if (r.from != to) 'orig': text, if (quote != null) 'gq': quote, ...?flags}, topic: topic ?? '', vanishIn: vanishIn);
      }).catchError((Object e) {
        _toast(e is TranslateError ? '${e.message} · sent as written' : "Couldn't translate · sent as written");
        Messenger.instance.send(chat, full, lp: lp, extra: {if (quote != null) 'gq': quote, ...?flags}, topic: topic ?? '', vanishIn: vanishIn);
      });
      return;
    }
    if ((quote != null || flags != null || vanishIn != null) && chat.isReal) {
      Messenger.instance.send(chat, full, lp: lp, extra: {if (quote != null) 'gq': quote, ...?flags}, topic: topic ?? '', vanishIn: vanishIn);
      return;
    }
    AppState.instance.send(chat, full, lp: lp, topic: topic ?? '');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: AppState.instance, builder: (context, _) => _themed(context));

  Future<void> _setVanish(bool on) async {
    // On: two buzzes. Off: one.
    unawaited(HapticFeedback.vibrate());
    if (on) Timer(const Duration(milliseconds: 180), () => unawaited(HapticFeedback.vibrate()));
    final ok = await Messenger.instance.setVanish(chat, on);
    if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't change vanish mode. Check your internet.")));
  }

  bool _shotHeld = false;

  /// Screenshots stay blocked while this chat is in vanish mode.
  void _holdShots(bool want) {
    if (want == _shotHeld) return;
    _shotHeld = want;
    want ? SecureScreen.hold() : SecureScreen.release();
  }

  Widget _themed(BuildContext context) {
    final vanish = chat.vanishKeep != null;
    _holdShots(vanish || chat.noShare);
    // Jamun (purple), always dark, so it is obvious the mode is on.
    if (vanish) return Theme(data: AppTheme.dark(paletteAt(3)), child: Builder(builder: _build));
    final tp = chat.themePalette;
    if (tp == null) return _build(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Theme(data: dark ? AppTheme.dark(paletteAt(tp)) : AppTheme.light(paletteAt(tp)), child: Builder(builder: _build));
  }

  Future<void> _chatTheme() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sh) => StatefulBuilder(
        builder: (ctx, set) {
          final bc = ctx.bc;
          void apply(VoidCallback f) {
            f();
            set(() {});
            setState(() {});
            AppState.instance.changed();
          }
          return SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.fromLTRB(22, 0, 22, 4), child: Text('Chat theme', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              Padding(padding: const EdgeInsets.fromLTRB(22, 0, 22, 10), child: Text('Only for this chat, only on your phone', style: TextStyle(fontSize: 12.5, color: bc.muted))),
              Padding(padding: const EdgeInsets.fromLTRB(22, 4, 22, 8), child: Text('Colour', style: TextStyle(color: bc.muted, fontSize: 13))),
              SizedBox(
                height: 62,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                  for (var i = 0; i < palettes.length; i++)
                    GestureDetector(
                      onTap: () => apply(() => chat.themePalette = i),
                      child: Container(
                        width: 46,
                        height: 46,
                        margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: palettes[i].main(ctx.isDark),
                          gradient: palettes[i].linear,
                          border: chat.themePalette == i ? Border.all(color: bc.text, width: 2.5) : null,
                        ),
                        child: chat.themePalette == i ? Icon(Icons.check_rounded, color: palettes[i].onMain(ctx.isDark)) : null,
                      ),
                    ),
                ]),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(22, 12, 22, 8), child: Text('Wallpaper', style: TextStyle(color: bc.muted, fontSize: 13))),
              SizedBox(
                height: 120,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                  for (final w in Wallpaper.values.where((w) => w != Wallpaper.custom))
                    GestureDetector(
                      onTap: () => apply(() => chat.themeWallpaper = w.index),
                      child: Container(
                        width: 70,
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          color: bc.raised,
                          border: Border.all(color: chat.themeWallpaper == w.index ? bc.text : bc.line, width: chat.themeWallpaper == w.index ? 2.5 : 1),
                        ),
                        child: Stack(fit: StackFit.expand, children: [
                          if (w.asset != null) Image.asset(w.asset!, fit: BoxFit.cover),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: double.infinity,
                              color: Colors.black45,
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(w.label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 10.5)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                ]),
              ),
              ListTile(
                leading: chat.themePhoto != null && chat.themeWallpaper == Wallpaper.custom.index
                    ? ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.file(File(chat.themePhoto!), width: 32, height: 44, cacheWidth: 100, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.add_photo_alternate_outlined)))
                    : const Icon(Icons.add_photo_alternate_outlined),
                title: const Text('My photo for this chat'),
                onTap: () {
                  Navigator.pop(sh);
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => WallpaperScreen(chat: chat)));
                },
              ),
              const SizedBox(height: 6),
              ListTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('Use app theme'),
                subtitle: const Text('Remove this chat\'s own colour and wallpaper'),
                onTap: () {
                  apply(() {
                    chat.themePalette = null;
                    chat.themeWallpaper = null;
                    chat.themePhoto = null;
                  });
                  Navigator.pop(sh);
                },
              ),
              const SizedBox(height: 8),
            ]),
          );
        },
      ),
    );
  }

  Widget _build(BuildContext context) {
    final bc = context.bc;
    return PopScope(
      canPop: _sel.isEmpty && _editing == null,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        if (_sel.isNotEmpty) {
          _clearSel();
        } else if (_editing != null) {
          _ctrl.clear();
          setState(() => _editing = null);
        }
      },
      child: Scaffold(
      appBar: _sel.isNotEmpty ? _selectionBar() : AppBar(
        titleSpacing: 0,
        toolbarHeight: 66,
        leadingWidth: 48,
        backgroundColor: bc.bg,
        shape: Border(bottom: BorderSide(color: bc.line, width: 0.8)),
        title: InkWell(
          onTap: chat.isNotes
              ? (chat.photo == null ? null : () => PhotoViewerScreen.open(context, chat.photo, chat.name))
              : chat.isBroadcast
                  ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BroadcastEditor(existing: chat)))
                  : () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => chat.isRealGroup ? GroupInfoScreen(chat: chat) : ChatInfoScreen(chat: chat))),
          child: Row(children: [
            Hero(tag: 'av-${chat.id}', child: Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 44)),
            const SizedBox(width: 11),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(chat.isNotes ? 'Saved Messages' : chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17.5, letterSpacing: -0.45, fontWeight: FontWeight.w600, color: bc.text)),
                ListenableBuilder(
                  listenable: AppState.instance,
                  builder: (context, _) {
                    final text = chat.typing
                        ? (chat.typingName != null ? '${chat.typingName} is typing…' : 'typing…')
                        : chat.isRealGroup
                            ? (chat.left ? "You're no longer a member" : chat.slow > 0 ? 'Slow mode: ${slowLabel(chat.slow)}' : Messenger.instance.memberLine(chat))
                            : chat.isNotes
                                ? 'with Baatu and Lyra'
                                : chat.isBroadcast
                                ? chat.about
                                : chat.isReal
                                ? ((chat.presence ?? '').isEmpty && chat.username.isNotEmpty ? '@${chat.username}' : chat.presence ?? '')
                                : (chat.isGroup ? chat.about : (chat.online ? 'online' : 'last seen today'));
                    return AnimatedSize(
                      duration: Mitti.medium,
                      curve: Curves.easeOut,
                      alignment: Alignment.topLeft,
                      child: text.isEmpty
                          ? const SizedBox(width: double.infinity)
                          : AnimatedSwitcher(
                              duration: Mitti.medium,
                              transitionBuilder: (c, a) => FadeTransition(
                                opacity: a,
                                child: SlideTransition(position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(a), child: c),
                              ),
                              child: _HeaderSubtitle(
                                key: ValueKey(text),
                                text: text,
                                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w400, letterSpacing: -0.1, color: chat.typing || text == 'online' ? (context.isDark ? Mitti.online : Mitti.callGreen) : bc.muted),
                              ),
                            ),
                    );
                  },
                ),
              ]),
            ),
          ]),
        ),
        actions: [
          if (!chat.isNotes && !chat.isBroadcast) ...[
            RoundIconButton(
              size: 42,
              tooltip: 'Video call',
              onTap: chat.peerId != null ? () => chat.request ? CallService.instance.start(chat, video: true) : callSheet(context, chat, video: true) : () => GroupCallService.instance.start(chat, video: true),
              icon: Icons.videocam_rounded,
            ),
            const SizedBox(width: 7),
            RoundIconButton(
              size: 42,
              tooltip: 'Voice call',
              onTap: chat.peerId != null ? () => chat.request ? CallService.instance.start(chat, video: false) : callSheet(context, chat, video: false) : () => talkSheet(context, chat),
              icon: Icons.call_rounded,
            ),
          ],
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'search') Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatSearchScreen(chat: chat)));
              if (v == 'media') Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatMediaScreen(chat: chat)));
              if (v == 'vanish') _setVanish(chat.vanishKeep == null);
              if (v == 'voice') GroupCallService.instance.joinRoom(chat);
              if (v == 'topic') newTopic(context, chat);
              if (v == 'theme') _chatTheme();
              if (v == 'rewind') Navigator.of(context).push(MaterialPageRoute(builder: (_) => RewindScreen(chat: chat)));
              if (v == 'memory') Navigator.of(context).push(MaterialPageRoute(builder: (_) => MemoryLaneScreen(chat: chat, year: DateTime.now().month == 1 ? DateTime.now().year - 1 : DateTime.now().year)));
              if (v == 'translate') translateSettings(context, chat).then((_) => _autoTranslate());
              if (v == 'info') {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => chat.isRealGroup ? GroupInfoScreen(chat: chat) : ChatInfoScreen(chat: chat)));
              }
            },
            itemBuilder: (_) => [
              if (!chat.isNotes && !chat.isBroadcast) const PopupMenuItem(value: 'info', child: Text('View info')),
              const PopupMenuItem(value: 'search', child: Text('Search')),
              if (chat.isReal && !chat.isNotes && !chat.isBroadcast && !chat.left && !chat.request) const PopupMenuItem(value: 'voice', child: Text('Voice chat')),
              const PopupMenuItem(value: 'media', child: Text('Media, links and docs')),
              if (chat.isReal && chat.peerId != null && !chat.isNotes)
                PopupMenuItem(
                  value: 'vanish',
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    const Text('Vanish mode'),
                    const SizedBox(width: 16),
                    // The whole row is the button; the switch only shows the state.
                    IgnorePointer(child: Transform.scale(scale: 0.75, child: Switch(value: chat.vanishKeep != null, onChanged: (_) {}))),
                  ]),
                ),
              if (Messenger.instance.canUseTopics(chat)) const PopupMenuItem(value: 'topic', child: Text('New topic')),
              const PopupMenuItem(value: 'theme', child: Text('Chat theme')),
              if (!chat.isBroadcast) const PopupMenuItem(value: 'rewind', child: Text('Chat Rewind')),
              if (!chat.isGroup && !chat.isNotes && !chat.isBroadcast) const PopupMenuItem(value: 'memory', child: Text('Memory Lane')),
              if (chat.isReal && !chat.isNotes) const PopupMenuItem(value: 'translate', child: Text('Translate')),
            ],
          ),
        ],
      ),
      body: ChatBackground(
        photoPath: chat.themePhoto,
        wallpaper: chat.vanishKeep != null
            ? Wallpaper.plain
            : chat.themeWallpaper == null
                ? null
                : Wallpaper.values[chat.themeWallpaper!.clamp(0, Wallpaper.values.length - 1)],
        child: Column(children: [
          if (chat.vanishKeep != null)
            Container(
              width: double.infinity,
              color: context.primary.withOpacity(0.18),
              padding: const EdgeInsets.fromLTRB(14, 6, 10, 6),
              child: Row(children: [
                Icon(Icons.local_fire_department_rounded, color: context.primary),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Vanish mode is on', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    Text('New messages disappear when turned off', style: TextStyle(fontSize: 11.5)),
                  ]),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  // The app's theme makes these full width, which a Row can't lay out.
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 16)),
                  onPressed: () => _setVanish(false),
                  child: const Text('Turn off'),
                ),
              ]),
            ),
          if (!chat.isNotes && !chat.isBroadcast) VoiceBar(chat: chat),
          TopicBar(chat: chat),
          if (chat.isNotes) AssistantTabs(tab: _tab, onTab: (t) => setState(() => Assistant.tab = _tab = t)),
          IdentityStrip(chat: chat),
          if (chat.pinnedId != null)
            Builder(builder: (context) {
              Message? pm;
              for (final x in chat.messages) {
                if (x.id == chat.pinnedId) pm = x;
              }
              if (pm == null || pm.deleted) return const SizedBox.shrink();
              final text = pm.text.isNotEmpty ? pm.text : ((pm.media?['name'] ?? pm.media?['q'] ?? pm.media?['title'] ?? 'Media') as String);
              return Material(
                color: bc.surface,
                child: ListTile(
                  dense: true,
                  leading: Icon(Icons.push_pin_rounded, color: context.primary, size: 20),
                  title: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: bc.text)),
                  trailing: (!chat.isRealGroup || Messenger.instance.canEditGroup(chat))
                      ? IconButton(icon: Icon(Icons.close_rounded, size: 18, color: bc.muted), tooltip: 'Unpin', onPressed: () => Messenger.instance.pin(chat, null))
                      : null,
                ),
              );
            }),
          Expanded(
            child: Stack(fit: StackFit.expand, children: [ListenableBuilder(
              listenable: AppState.instance,
              builder: (context, _) {
                if (chat.isNotes && _tab != 'all') return AssistantView(chat: chat, tab: _tab, bubble: _msgRow);
                final msgs = _shownMessages.toList().reversed.toList();
                final topic = chat.topicById(chat.openTopic);
                return ListView.builder(
                  key: ValueKey('list_${topic?.id}'),
                  controller: _scroll,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  itemCount: msgs.length + 2,
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return AnimatedSize(
                        duration: Mitti.fast,
                        child: chat.typing
                            ? Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  margin: const EdgeInsets.only(top: 6),
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                  decoration: BoxDecoration(color: bc.inBubble, borderRadius: BorderRadius.circular(21)),
                                  child: TypingDots(color: bc.muted),
                                ),
                              )
                            : const SizedBox.shrink(),
                      );
                    }
                    if (i == msgs.length + 1 && topic?.from != null) return BranchOrigin(chat: chat, topic: topic!, empty: msgs.isEmpty);
                    if (i == msgs.length + 1 && topic != null) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(30, 18, 30, 12),
                        child: Text(
                          msgs.isEmpty ? 'Nothing in ${topic.name} yet. What you send now goes here.' : 'Only messages about ${topic.name}',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13.5, height: 1.4, color: bc.muted),
                        ),
                      );
                    }
                    if (i == msgs.length + 1) {
                      return Column(children: [
                        if (UsernameIntro.fits(chat)) UsernameIntro(chat: chat),
                        if (chat.isNotes) const AssistantIntro() else Container(
                          margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 30),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: bc.surface.withOpacity(0.92), borderRadius: BorderRadius.circular(18)),
                          child: Text(
                            chat.isReal
                                ? '🔒 Messages and calls are end-to-end encrypted. Only people in this chat can read them.'
                                : 'Demo chat: these sample messages stay on this phone only.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.5, color: bc.muted),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(12)),
                          child: Text('Today', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: bc.muted)),
                        ),
                        const SizedBox(height: 6),
                      ]);
                    }
                    final m = msgs[i - 1];
                    if (m.kind == MsgKind.call) {
                      return CallRecordBubble(m: m, onTap: () => CallService.instance.start(chat, video: m.media?['v'] == true));
                    }
                    if (m.kind == MsgKind.system && m.media?['wl'] == 1) {
                      return WelcomeCard(
                        chat: chat,
                        m: m,
                        name: AppState.instance.name,
                        onRules: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupInfoScreen(chat: chat))),
                        onHello: () {
                          if (_ctrl.text.trim().isEmpty) {
                            _ctrl.text = 'Hello everyone! 👋';
                            _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
                          }
                          setState(() {});
                          _focus.requestFocus();
                        },
                        onClose: () => removeWelcome(chat, m),
                      );
                    }
                    if (m.kind == MsgKind.system && m.media?['nn'] != null) return NumberCard(chat: chat, m: m);
                    if (m.kind == MsgKind.system) {
                      return GestureDetector(
                        onTap: m.text.contains('security code') && chat.peerId != null
                            ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SafetyNumberScreen(chat: chat)))
                            : null,
                        child: _SystemPill(text: m.text),
                      );
                    }
                    final said = chat.isNotes ? assistantCard(context, chat, m) : null;
                    final row = _msgRow(m);
                    return said == null ? row : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [row, said]);
                  },
                );
              },
            ),
              if (_scene != null) LivingScene(key: ValueKey('scene_$_sceneNo'), scene: _scene!, onDone: () => mounted ? setState(() => _scene = null) : null),
            ]),
          ),
          if (_recording && _recLocked)
            _RecordingBar(
              elapsed: _recElapsed,
              amps: _amps,
              paused: _recPaused,
              onCancel: () => _stopRecording(send: false),
              onPause: _togglePause,
              once: _recOnce,
              onOnce: chat.isReal && !chat.isNotes && !chat.isBroadcast
                  ? () {
                      setState(() => _recOnce = !_recOnce);
                      _toast(_recOnce ? 'Can be played once' : 'Can be played any time', duration: const Duration(milliseconds: 1400));
                    }
                  : null,
              onSend: () => _stopRecording(send: true),
            )
          else if (_answerable.length > 1 && !chat.left && !chat.request && !Messenger.instance.isBlocked(chat.peerId) && (!chat.isRealGroup || Messenger.instance.canSendInGroup(chat)))
            MultiReplyBar(count: _answerable.length, onTap: _answerable.length > 10 ? null : _multiReply)
          else if (!_recording && _editing == null && Messenger.instance.slowUntil(chat) != null)
            SlowStrip(key: ValueKey(Messenger.instance.slowUntil(chat)), until: Messenger.instance.slowUntil(chat)!, of: chat.slow, onOver: () => mounted ? setState(() {}) : null)
          else if (Messenger.instance.isBlocked(chat.peerId))
            InkWell(
              onTap: () => confirmBlock(context, chat),
              child: Container(
                width: double.infinity,
                color: bc.surface,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Text('You blocked this contact. Tap to unblock.', textAlign: TextAlign.center, style: TextStyle(color: bc.muted)),
              ),
            )
          else if (chat.request)
            RequestCard(chat: chat, onAccepted: () => mounted ? setState(() {}) : null)
          else if (chat.isRealGroup && !chat.left && !Messenger.instance.canSendInGroup(chat))
            Container(
              width: double.infinity,
              color: bc.surface,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Text('Only admins can send messages', textAlign: TextAlign.center, style: TextStyle(color: bc.muted)),
            )
          else if (chat.left)
            Container(
              width: double.infinity,
              color: bc.surface,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Text("You can't send messages to this group because you're no longer a member.",
                  textAlign: TextAlign.center, style: TextStyle(color: bc.muted)),
            )
          else ...[
          if (_lp != null && !_recording)
            Container(
              color: Colors.transparent,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: LinkPreviewCard(lp: _lp!, fg: bc.text, bg: bc.raised, onClose: () => setState(() {
                _lpOff = _lp!['u'] as String?;
                _lp = null;
              })),
            ),
          if (chat.sendTranslate != null && !_recording)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Row(children: [
                Icon(Icons.translate_rounded, size: 15, color: context.primary),
                const SizedBox(width: 6),
                Expanded(child: Text('Sending in ${Translate.instance.nameOf(chat.sendTranslate!)}', style: TextStyle(color: context.primary, fontSize: 12.5))),
                GestureDetector(
                  onTap: () => setState(() {
                    chat.sendTranslate = null;
                    AppState.instance.changed();
                  }),
                  child: Icon(Icons.close_rounded, size: 16, color: bc.muted),
                ),
              ]),
            ),
          if (!_recording && _editing == null)
            Builder(builder: (context) {
              final qs = quickRepliesFor(_ctrl.text);
              if (qs.isEmpty) return const SizedBox.shrink();
              return Container(
                margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(
                  color: bc.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, -2))],
                ),
                child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                  for (final q in qs)
                    InkWell(
                      onTap: () {
                        final t = q['t'] ?? '';
                        _ctrl.text = t;
                        _ctrl.selection = TextSelection.collapsed(offset: t.length);
                        setState(() {});
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('/${q['k']}', style: TextStyle(color: context.primary, fontWeight: FontWeight.w700)),
                          Text(q['t'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: bc.muted, fontSize: 13)),
                        ]),
                      ),
                    ),
                ]),
              );
            }),
          ListenableBuilder(
            listenable: AppState.instance,
            builder: (context, _) {
              final n = Messenger.instance.scheduledIn(chat).length;
              if (n == 0) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: ActionChip(
                  avatar: const Icon(Icons.schedule_rounded, size: 17),
                  label: Text.rich(TextSpan(text: n == 1 ? 'You scheduled a message.  ' : 'You scheduled $n messages.  ', children: [TextSpan(text: 'View', style: TextStyle(color: context.primary, fontWeight: FontWeight.w700))])),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ScheduledScreen(chat: chat))),
                ),
              );
            },
          ),
          if (_files.isNotEmpty && _file == null && !_recording && _editing == null)
            FileSuggestions(
              files: _files,
              onAttach: (f) => setState(() {
                _file = f;
                _files = const [];
              }),
              onClose: () => setState(() {
                _files = const [];
                _filesOff = true;
              }),
            ),
          if (_file != null && !_recording) AttachedFile(file: _file!, onRemove: () => setState(() => _file = null)),
          _Composer(
            ready: _file != null,
            hint: chat.topicById(chat.openTopic)?.from != null ? 'Reply in branch' : 'Message',
            onAttach: _attach,
            mic: _MicState(
              recording: _recording && !_recLocked,
              elapsed: _recElapsed,
              drag: _drag,
              onDown: _micDown,
              onMove: _micMove,
              onUp: () => _micUp(),
              onCancel: () => _micUp(cancelled: true),
            ),
            onCamera: _openCamera,
            focus: _focus,
            emojiOpen: _emoji,
            onEmoji: () {
              if (_emoji) {
                setState(() => _emoji = false);
                _focus.requestFocus();
              } else {
                FocusScope.of(context).unfocus();
                setState(() => _emoji = true);
              }
            },
            onFieldTap: () {
              if (_emoji) setState(() => _emoji = false);
            },
            ctrl: _ctrl,
            replyTo: _replyTo,
            quote: _replyTo == null ? _quote : null,
            editing: _editing,
            onCancelReply: () {
              if (_editing != null) _ctrl.clear();
              setState(() {
                _replyTo = null;
                _quote = null;
                _editing = null;
              });
            },
            onSend: _send,
            onScheduleSend: _file == null && chat.isReal && !chat.isBroadcast && !chat.isNotes
                ? _ghost
                : null,
            onChanged: () {
              setState(() {});
              _ctrl.text.trim().isEmpty ? Messenger.instance.stopTyping() : Messenger.instance.typing(chat);
              _watchLink();
              _watchFiles();
            },
          ),
          ],
          if (_emoji && !_recording && !chat.left)
            SizedBox(
              height: 340,
              child: Column(children: [
                // WhatsApp-style top bar: search · [emoji | GIF | sticker] · backspace
                Container(
                  color: bc.surface,
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                  child: Row(children: [
                    SizedBox(
                      width: 48,
                      child: _panel == 0
                          ? IconButton(
                              onPressed: () => setState(() => _emojiSearch = !_emojiSearch),
                              icon: Icon(_emojiSearch ? Icons.close_rounded : Icons.search_rounded, color: bc.muted),
                            )
                          : null,
                    ),
                    Expanded(
                      child: Center(
                        child: Container(
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), border: Border.all(color: bc.line)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            for (final (i, icon) in const [(0, Icons.emoji_emotions_outlined), (2, Icons.gif_box_outlined), (1, Icons.sticky_note_2_outlined)])
                              InkWell(
                                borderRadius: BorderRadius.circular(22),
                                onTap: () => setState(() {
                                  _panel = i;
                                  _emojiSearch = false;
                                }),
                                child: AnimatedContainer(
                                  duration: Mitti.fast,
                                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: _panel == i ? context.primary.withOpacity(0.18) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(22),
                                  ),
                                  child: Icon(icon, size: 24, color: _panel == i ? context.primary : bc.muted),
                                ),
                              ),
                          ]),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      child: _panel == 0
                          ? IconButton(
                              onPressed: () {
                                final t = _ctrl.text;
                                if (t.isEmpty) return;
                                _ctrl.text = t.characters.skipLast(1).toString();
                                setState(() {});
                              },
                              icon: Icon(Icons.backspace_outlined, color: bc.muted),
                            )
                          : null,
                    ),
                  ]),
                ),
                Expanded(
                  child: _panel == 0
                      ? (_emojiSearch
                          ? _EmojiSearch(onPick: (e) {
                              _ctrl.text = _ctrl.text + e;
                              setState(() {});
                            })
                          : EmojiPicker(
                              textEditingController: _ctrl,
                              onEmojiSelected: (_, __) => setState(() {}),
                              config: Config(
                                height: 290,
                                viewOrderConfig: const ViewOrderConfig(
                                  top: EmojiPickerItem.searchBar,
                                  middle: EmojiPickerItem.emojiView,
                                  bottom: EmojiPickerItem.categoryBar,
                                ),
                                emojiViewConfig: EmojiViewConfig(backgroundColor: bc.bg, columns: 8, emojiSizeMax: 28),
                                categoryViewConfig: CategoryViewConfig(
                                  backgroundColor: bc.surface,
                                  indicatorColor: context.primary,
                                  iconColor: bc.muted,
                                  iconColorSelected: context.primary,
                                  backspaceColor: context.primary,
                                  dividerColor: bc.line,
                                ),
                                bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
                                searchViewConfig: SearchViewConfig(backgroundColor: bc.surface, buttonIconColor: bc.muted),
                              ),
                            ))
                      : _panel == 1
                          ? StickerPanel(onSend: _sendSticker, onCreate: _createSticker)
                          : GifPanel(onSend: _sendKlipy, onPickFromPhone: _pickGif),
                ),
              ]),
            ),
        ]),
      ),
    ),
    );
  }
}

class _Bubble extends StatefulWidget {
  final Message m;
  final Chat chat;
  final void Function(BuildContext bubble) onLongPress;
  final VoidCallback onTap;
  final bool selected, selecting;
  final void Function(Message m) onReply;
  /// Undo time: null where nothing can be taken back (the copy above the menu).
  final Future<void> Function()? onUndo;
  const _Bubble({
    this.onUndo,
    super.key,
    required this.m,
    required this.chat,
    required this.onLongPress,
    required this.onTap,
    required this.onReply,
    this.selected = false,
    this.selecting = false,
  });
  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void initState() {
    super.initState();
    final fresh = DateTime.now().difference(widget.m.time).inSeconds < 2;
    if (fresh) {
      _a.forward();
    } else {
      _a.value = 1;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final bc = context.bc;
    final me = m.fromMe;
    final bg = me ? bc.outBubble : bc.inBubble;
    final fg = me ? bc.onOutBubble : bc.text;
    final radius = BorderRadius.circular(21);

    Widget content;
    final caption = m.text.trim().isEmpty
        ? null
        : Padding(padding: const EdgeInsets.fromLTRB(6, 6, 6, 0), child: LinkText(m.text, style: TextStyle(fontSize: 16, letterSpacing: -0.2, color: fg, height: 1.32), linkColor: me ? fg : context.primary));
    final accent = me ? fg : context.primary;
    Widget spoil(Widget w) => m.media?['sp'] == true ? SpoilerCover(key: ValueKey('sp_${m.id}'), m: m, child: w) : w;
    if (m.deleted) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.block_rounded, size: 16, color: fg.withOpacity(0.7)),
        const SizedBox(width: 6),
        Text(me ? 'You deleted this message' : 'This message was deleted',
            style: TextStyle(fontSize: 14.5, fontStyle: FontStyle.italic, color: fg.withOpacity(0.75))),
      ]);
    } else if (m.kind == MsgKind.image && m.media?['stk'] == true) {
      content = StickerContent(m: m);
    } else if (m.kind == MsgKind.image && m.media?['once'] == true) {
      content = ViewOnceContent(chat: widget.chat, m: m, fg: fg);
    } else if (m.kind == MsgKind.voice && m.media?['once'] == true) {
      content = OnceVoiceContent(chat: widget.chat, m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.text && m.media?['cb'] is Map) {
      content = CallBackCard(chat: widget.chat, m: m, fg: fg);
    } else if (m.kind == MsgKind.text && m.media?['mr'] is List) {
      content = MultiReplyContent(m: m, fg: fg);
    } else if (m.kind == MsgKind.poll) {
      content = PollContent(chat: widget.chat, m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.checklist) {
      content = ChecklistContent(chat: widget.chat, m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.ledger) {
      content = LedgerContent(chat: widget.chat, m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.screen) {
      content = ScreenContent(chat: widget.chat, m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.capsule) {
      content = CapsuleContent(m: m, fg: fg, accent: accent);
    } else if (m.kind == MsgKind.location) {
      content = LocationContent(chat: widget.chat, m: m, fg: fg);
    } else if (m.kind == MsgKind.contact) {
      content = ContactContent(m: m, fg: fg);
    } else if (m.kind == MsgKind.event) {
      content = EventContent(m: m, fg: fg);
    } else if (m.kind == MsgKind.video) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [spoil(VideoContent(m: m, fg: fg)), if (caption != null) caption]);
    } else if (m.kind == MsgKind.image) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [spoil(ImageContent(m: m, fg: fg, onOpen: () => ChatPhotoScreen.open(context, widget.chat, m, onReply: widget.onReply))), if (caption != null) caption]);
    } else if (m.kind == MsgKind.doc && const {'mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'flac', 'amr'}.contains(MediaFiles.ext((m.media?['name'] as String?) ?? ''))) {
      // Audio files play right in the chat, like WhatsApp.
      content = VoiceContent(m: m, fg: fg, accent: me ? fg : context.primary);
    } else if (m.kind == MsgKind.doc) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [DocContent(m: m, fg: fg), if (caption != null) caption]);
    } else if (m.kind == MsgKind.voice && (m.media != null || m.mediaPath != null)) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        VoiceContent(m: m, fg: fg, accent: me ? fg : context.primary),
        TranscriptLine(m: m, fg: fg, accent: me ? fg : context.primary),
      ]);
    } else if (m.kind == MsgKind.voice) {
      content = Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: me ? fg : context.primary, shape: BoxShape.circle),
          child: Icon(Icons.play_arrow_rounded, color: me ? bg : context.onPrimary),
        ),
        const SizedBox(width: 8),
        Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: SizedBox(width: 150, child: VoiceWave(color: fg)))),
        const SizedBox(width: 6),
        Text('0:${m.voiceSeconds}', style: TextStyle(fontSize: 11, color: fg.withOpacity(0.8))),
      ]);
    } else {
      final lines = m.text.split('\n');
      final quoted = lines.first.startsWith('↪ ');
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (quoted)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            decoration: BoxDecoration(
              color: (me ? fg : context.primary).withOpacity(0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border(left: BorderSide(color: me ? fg : context.primary, width: 3)),
            ),
            child: Text(lines.first.substring(2), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: fg.withOpacity(0.85))),
          ),
        if (m.media?['gq'] is Map)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: GroupQuote(q: (m.media!['gq'] as Map).cast<String, dynamic>(), fg: fg, accent: me ? fg : context.primary),
          ),
        if (m.media?['sr'] is Map)
          StoryLink(
            open: () => openRepliedStatus(context, '${(m.media!['sr'] as Map)['id']}', near: m.time),
            child: _StatusQuote(sr: (m.media!['sr'] as Map).cast<String, dynamic>(), me: me, fg: fg),
          ),
        if (m.media?['mention'] is Map)
          StoryLink(
            open: () => openRepliedStatus(context, '${(m.media!['mention'] as Map)['id'] ?? ''}', owner: me ? null : widget.chat.peerId, near: m.time),
            child: _MentionCard(md: (m.media!['mention'] as Map).cast<String, dynamic>(), fg: fg, me: me),
          ),
        if (m.media?['lp'] is Map)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280, minWidth: 280),
            child: LinkPreviewCard(
              large: true,
              lp: (m.media!['lp'] as Map).cast<String, dynamic>(),
              fg: fg,
              bg: fg.withOpacity(0.09),
            ),
          ),
        if (m.text.isNotEmpty || m.media?['mention'] is! Map)
          LinkText(quoted ? lines.skip(1).join('\n') : m.text,
            style: TextStyle(fontSize: 16, letterSpacing: -0.2, color: fg, height: 1.32), linkColor: me ? fg : context.primary),
        if (m.media?['tr'] is Map) TranslationLine(tr: (m.media!['tr'] as Map).cast<String, dynamic>(), fg: fg),
        if (me && m.media?['orig'] is String) TranslationLine(tr: {'t': m.media!['orig'], 'label': 'You wrote'}, fg: fg),
      ]);
    }

    final bare = !m.deleted &&
        ((m.kind == MsgKind.image && m.media?['stk'] == true) || (m.kind == MsgKind.text && m.media?['sr'] == null && m.media?['gq'] == null && m.media?['mention'] == null && isBigEmoji(m.text)));
    if (bare && m.kind == MsgKind.text) content = EmojiMessage(key: ValueKey('emo_${m.id}'), id: m.id, text: m.text.trim(), fresh: DateTime.now().difference(m.time).inMinutes < 2, still: widget.selecting);
    final metaFg = bare ? bc.muted : fg;
    // Photo / video without a caption: time sits on the picture, like WhatsApp.
    final overlayMeta = !m.deleted &&
        (m.kind == MsgKind.image || m.kind == MsgKind.video) &&
        m.media?['once'] != true &&
        m.media?['stk'] != true &&
        m.text.trim().isEmpty;
    final short = !bare && !m.deleted && m.kind == MsgKind.text && !m.text.contains('\n') && !['sr', 'mention', 'lp', 'tr', 'orig', 'gq', 'cb'].any((k) => m.media?[k] != null);
    Widget metaRow(Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
          if (m.media?['ed'] == true) ...[Text('Edited ', style: TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic, color: c.withOpacity(0.7)))],
          if (m.starred) ...[Icon(Icons.star_rounded, size: 12, color: c.withOpacity(0.8)), const SizedBox(width: 3)],
          if (m.expiresAt != null) ...[Icon(Icons.timer_outlined, size: 11, color: c.withOpacity(0.8)), const SizedBox(width: 3)],
          if (Messenger.instance.reminders.containsKey(m.id)) ...[Icon(Icons.notifications_active_outlined, size: 12, color: c.withOpacity(0.85)), const SizedBox(width: 3)],
          if (me && m.media?['sl'] == 1) ...[Icon(Icons.notifications_off_outlined, size: 12, color: c.withOpacity(0.85)), const SizedBox(width: 3)],
          if (me && m.media?['np'] == 1) ...[Icon(Icons.visibility_off_outlined, size: 12, color: c.withOpacity(0.85)), const SizedBox(width: 3)],
          if (m.media?['sched'] != null) ...[Icon(Icons.schedule_rounded, size: 12, color: c.withOpacity(0.85)), const SizedBox(width: 3)],
          Text(m.media?['wo'] == true ? 'When online' : m.media?['sched'] != null ? dayTime(m.time) : hhmm(m.time), style: TextStyle(fontSize: 10.5, color: c.withOpacity(0.85))),
          if (me && !m.deleted && m.media?['sched'] == null) ...[const SizedBox(width: 4), Ticks(failed: m.error != null, status: tickOf(m), color: c == Colors.white ? Colors.white : (bare ? bc.muted : fg), readColor: bare || c == Colors.white ? const Color(0xFF6FC3FF) : bc.readTick)],
        ]);
    final topic = m.deleted || widget.chat.openTopic != null ? null : widget.chat.topicById(m.topic);
    final sender = !me && widget.chat.isGroup ? m.from : null;
    if (topic != null || sender != null) {
      Widget label(String t, Color c) => Padding(
            padding: overlayMeta ? const EdgeInsets.fromLTRB(9, 3, 9, 4) : const EdgeInsets.only(bottom: 3),
            child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c)),
          );
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (sender != null) TaggedName(chat: widget.chat, id: sender, name: label(Messenger.instance.nameIn(widget.chat, sender), Mitti.avatarColors[sender.length % Mitti.avatarColors.length])),
        if (topic != null) label(topic.name, me ? fg.withOpacity(0.88) : topicInk(topic.color, context.isDark)),
        content,
      ]);
    }
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: chatWidth(context, 0.76)),
      margin: EdgeInsets.only(top: 2, bottom: m.reacted ? 16 : 2),
      padding: bare
          ? const EdgeInsets.fromLTRB(4, 2, 4, 2)
          : (!m.deleted && (m.kind == MsgKind.image || m.kind == MsgKind.video) && m.media?['once'] != true)
              ? EdgeInsets.fromLTRB(3, 3, 3, overlayMeta ? 3 : 6)
              : const EdgeInsets.fromLTRB(15, 9, 13, 9),
      decoration: bare ? null : BoxDecoration(
        color: bg,
        gradient: me ? bc.brand : null,
        borderRadius: radius,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        if (m.media?['fw'] == true && !m.deleted)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.shortcut_rounded, size: 14, color: fg.withOpacity(0.6)),
                const SizedBox(width: 3),
                Text('Forwarded', style: TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: fg.withOpacity(0.6))),
              ]),
            ),
          ),
        if (m.media?['auto'] == true && !m.deleted)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.reply_rounded, size: 14, color: fg.withOpacity(0.6)),
                const SizedBox(width: 3),
                Text('Auto-reply', style: TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: fg.withOpacity(0.6))),
              ]),
            ),
          ),
        if (overlayMeta)
          Stack(children: [
            content,
            Positioned(
              right: 8,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(10)),
                child: metaRow(Colors.white),
              ),
            ),
          ])
        else if (short)
          // One line: the time sits beside it. Longer: it drops below.
          Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.end, spacing: 9, children: [
            content,
            Padding(padding: const EdgeInsets.only(bottom: 1.5), child: metaRow(metaFg.withOpacity(0.75))),
          ])
        else ...[
          content,
          const SizedBox(height: 3),
          metaRow(metaFg.withOpacity(0.75)),
        ],
      ]),
    );

    Widget notSent(Message m) => InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () async {
            final bar = ScaffoldMessenger.of(context);
            await Messenger.instance.retry(widget.chat, m);
            if (m.error != null) bar.showSnackBar(SnackBar(content: Text(m.error!)));
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 4, 8),
            child: Text('Not sent. Tap to try again', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.error)),
          ),
        );

    final withReaction = !m.reacted
        ? bubble
        : Stack(clipBehavior: Clip.none, children: [
            bubble,
            Positioned(
              bottom: 0,
              left: me ? null : 12,
              right: me ? 12 : null,
              child: GestureDetector(
                onTap: () => _showReaction(context, m),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: bc.raised,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: bc.bg, width: 2.5),
                  ),
                  child: Text(m.reactionLine, style: TextStyle(fontSize: 13, color: bc.text)),
                ),
              ),
            ),
          ]);

    final shown = m.leaving
        ? DustSettle(key: ValueKey('gap_${m.id}'), id: m.id)
        : m.deleted
            ? DustSettle(key: ValueKey('was_${m.id}'), id: m.id, child: Dustable(id: m.id, child: withReaction))
            : Dustable(id: m.id, child: withReaction);

    return FadeTransition(
      opacity: _a,
      child: SlideTransition(
        position: Tween(begin: Offset(me ? 0.15 : -0.15, 0.25), end: Offset.zero).animate(CurvedAnimation(parent: _a, curve: Curves.easeOutCubic)),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.selecting ? widget.onTap : null,
          child: Container(
            // Selected: the whole row is highlighted, like WhatsApp.
            color: widget.selected ? context.primary.withOpacity(0.22) : Colors.transparent,
            child: Align(
              alignment: me ? Alignment.centerRight : Alignment.centerLeft,
              child: Builder(
                builder: (bctx) => GestureDetector(
                  onTap: widget.selecting ? widget.onTap : null,
                  onLongPress: () => widget.onLongPress(bctx),
                  // While selecting, taps select instead of opening photos/links.
                  child: IgnorePointer(
                    ignoring: widget.selecting,
                    child: m.media?['un'] != null && !m.deleted && m.error == null && widget.onUndo != null
                        ? Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [shown, UndoPill(key: ValueKey('un_${m.id}'), m: m, of: AppState.instance.undoSeconds, onUndo: widget.onUndo!)])
                        : m.error == null
                        ? shown
                        : Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [shown, notSent(m)]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController ctrl;
  final Message? replyTo;
  final Message? editing;
  final Map<String, dynamic>? quote;
  final VoidCallback onCancelReply;
  final VoidCallback onSend;
  final VoidCallback? onScheduleSend;
  final VoidCallback onChanged;
  final VoidCallback onAttach;
  final _MicState mic;
  final VoidCallback onCamera;
  final VoidCallback onEmoji;
  final VoidCallback onFieldTap;
  final FocusNode focus;
  final bool emojiOpen;
  final String hint;
  /// Something is there to send without a word.
  final bool ready;
  const _Composer({
    this.ready = false,
    required this.hint,
    required this.onCamera,
    required this.onEmoji,
    required this.onFieldTap,
    required this.focus,
    required this.emojiOpen,
    required this.ctrl,
    required this.replyTo,
    this.quote,
    this.editing,
    required this.onCancelReply,
    required this.onSend,
    this.onScheduleSend,
    required this.onChanged,
    required this.onAttach,
    required this.mic,
  });

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final hasText = ctrl.text.trim().isNotEmpty;
    // No strip behind the typing box: the chat wallpaper shows, like WhatsApp.
    return Container(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (editing != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: bc.raised,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(children: [
                Icon(Icons.edit_outlined, size: 18, color: context.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Edit message', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.primary)),
                    Text(editing!.text.split('\n').last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: bc.muted)),
                  ]),
                ),
                IconButton(onPressed: onCancelReply, icon: Icon(Icons.close_rounded, size: 18, color: bc.muted)),
              ]),
            ),
          if (quote != null && editing == null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.fromLTRB(8, 7, 2, 7),
              decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                Expanded(child: GroupQuote(q: quote!, fg: bc.text, accent: context.primary)),
                IconButton(onPressed: onCancelReply, icon: Icon(Icons.close_rounded, size: 18, color: bc.muted)),
              ]),
            ),
          if (replyTo != null && editing == null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              decoration: BoxDecoration(
                color: bc.raised,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(replyTo!.fromMe ? 'You' : 'Reply', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.primary)),
                    Text(replyTo!.kind == MsgKind.voice ? 'Voice note' : replyTo!.text.split('\n').last,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: bc.muted)),
                  ]),
                ),
                IconButton(onPressed: onCancelReply, icon: Icon(Icons.close_rounded, size: 18, color: bc.muted)),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (!mic.recording) ...[
                RoundIconButton(icon: Icons.add_rounded, size: 48, tooltip: 'Attach', onTap: onAttach),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: mic.recording
                    ? _HoldingStrip(elapsed: mic.elapsed, dragX: mic.drag.dx)
                    : Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.only(left: 17),
                  decoration: BoxDecoration(
                    color: bc.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: context.isDark ? const Color(0x24FFFFFF) : bc.line, width: 0.8),
                  ),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: TextField(
                        controller: ctrl,
                        focusNode: focus,
                        onTap: onFieldTap,
                        minLines: 1,
                        maxLines: 5,
                        onChanged: (_) => onChanged(),
                        textCapitalization: TextCapitalization.sentences,
                        style: TextStyle(fontSize: 16, height: 1.3, letterSpacing: -0.2, color: bc.text),
                        decoration: InputDecoration(
                          filled: false,
                          isDense: true,
                          hintText: hint,
                          hintMaxLines: 1,
                          hintStyle: TextStyle(color: bc.muted),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                      ),
                    ),
                    if (!hasText)
                      IconButton(visualDensity: VisualDensity.compact, tooltip: 'Camera', onPressed: onCamera, icon: Icon(Icons.photo_camera_outlined, color: bc.muted, size: 23)),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Emoji',
                      onPressed: onEmoji,
                      icon: Icon(emojiOpen ? Icons.keyboard_rounded : Icons.emoji_emotions_outlined, color: bc.muted, size: 23),
                    ),
                    const SizedBox(width: 3),
                  ]),
                ),
              ),
              const SizedBox(width: 8),
              if (hasText || ready)
                GestureDetector(
                  onTap: onSend,
                  onLongPress: editing == null ? onScheduleSend : null,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(gradient: bc.brand, shape: BoxShape.circle),
                    child: Icon(Icons.arrow_upward_rounded, size: 26, color: bc.onBrand),
                  ),
                )
              else
                _MicButton(mic: mic),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Type a word ("love", "laugh") to find emoji.
class _EmojiSearch extends StatefulWidget {
  final void Function(String emoji) onPick;
  const _EmojiSearch({required this.onPick});
  @override
  State<_EmojiSearch> createState() => _EmojiSearchState();
}

class _EmojiSearchState extends State<_EmojiSearch> {
  final _utils = EmojiPickerUtils();
  List<Emoji> _found = [];

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _found = []);
      return;
    }
    final r = await _utils.searchEmoji(q.trim(), defaultEmojiSet);
    if (mounted) setState(() => _found = r);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return ColoredBox(
      color: bc.bg,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: TextField(
            autofocus: true,
            onChanged: _search,
            style: TextStyle(color: bc.text),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: bc.raised,
              prefixIcon: Icon(Icons.search_rounded, color: bc.muted, size: 20),
              hintText: 'Search emoji',
              hintStyle: TextStyle(color: bc.muted),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: GridView.count(
            crossAxisCount: 8,
            padding: const EdgeInsets.all(6),
            children: [
              for (final e in _found)
                InkWell(onTap: () => widget.onPick(e.emoji), child: Center(child: Text(e.emoji, style: const TextStyle(fontSize: 26)))),
            ],
          ),
        ),
      ]),
    );
  }
}

/// Everything the composer needs to draw the hold-to-record mic.
class _MicState {
  final bool recording;
  final Duration elapsed;
  final Offset drag;
  final VoidCallback onDown, onUp, onCancel;
  final void Function(Offset delta) onMove;
  const _MicState({
    required this.recording,
    required this.elapsed,
    required this.drag,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });
}

String _fmtRec(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Hold to record, slide left to cancel, slide up to lock.
class _MicButton extends StatelessWidget {
  final _MicState mic;
  const _MicButton({required this.mic});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final rec = mic.recording;
    final dx = rec ? mic.drag.dx.clamp(-110.0, 0.0) : 0.0;
    final dy = rec ? mic.drag.dy.clamp(-90.0, 0.0) : 0.0;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => mic.onDown(),
      onPointerMove: (e) => mic.onMove(e.delta),
      onPointerUp: (_) => mic.onUp(),
      onPointerCancel: (_) => mic.onCancel(),
      child: SizedBox(
        width: 48,
        height: 48,
        child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
          if (rec)
            Positioned(
              bottom: 74 + (-dy * 0.5),
              child: Opacity(
                opacity: (1 + dy / 90).clamp(0.3, 1.0),
                child: Container(
                  width: 40,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: bc.surface,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.lock_open_rounded, size: 20, color: bc.muted),
                    const SizedBox(height: 4),
                    Icon(Icons.keyboard_arrow_up_rounded, size: 20, color: bc.muted),
                  ]),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(dx, dy),
            child: AnimatedScale(
              scale: rec ? 1.5 : 1,
              duration: Mitti.fast,
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(gradient: bc.brand, shape: BoxShape.circle),
                child: Icon(Icons.mic_rounded, size: 24, color: bc.onBrand),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Replaces the text box while the finger is holding the mic.
class _HoldingStrip extends StatelessWidget {
  final Duration elapsed;
  final double dragX;
  const _HoldingStrip({required this.elapsed, required this.dragX});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final blink = (elapsed.inMilliseconds ~/ 500).isEven;
    final pull = dragX.clamp(-110.0, 0.0);
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(24)),
      child: Row(children: [
        AnimatedOpacity(
          opacity: blink ? 1 : 0.25,
          duration: const Duration(milliseconds: 250),
          child: const Icon(Icons.mic_rounded, color: Color(0xFFE53935), size: 22),
        ),
        const SizedBox(width: 8),
        Text(_fmtRec(elapsed), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: bc.text)),
        Expanded(
          child: Transform.translate(
            offset: Offset(pull * 0.6, 0),
            child: Opacity(
              opacity: (1 + pull / 110).clamp(0.2, 1.0),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                Icon(Icons.chevron_left_rounded, color: bc.muted, size: 20),
                Text('Slide to cancel', style: TextStyle(color: bc.muted, fontSize: 14)),
                const SizedBox(width: 6),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Hands-free recording (after sliding up to lock): timer, live waveform,
/// delete, pause/resume and send.
class _RecordingBar extends StatelessWidget {
  final Duration elapsed;
  final List<double> amps;
  final bool paused, once;
  final VoidCallback onCancel, onPause, onSend;
  final VoidCallback? onOnce;
  const _RecordingBar({
    required this.elapsed,
    required this.amps,
    required this.paused,
    required this.onCancel,
    required this.onPause,
    required this.onSend,
    this.once = false,
    this.onOnce,
  });
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Container(
      color: bc.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Text(_fmtRec(elapsed), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: bc.text)),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: CustomPaint(painter: _WavePainter(amps, paused ? bc.muted : context.primary)),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              IconButton(
                onPressed: onCancel,
                tooltip: 'Delete',
                icon: Icon(Icons.delete_outline_rounded, color: bc.muted, size: 26),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: onPause,
                icon: Icon(paused ? Icons.mic_rounded : Icons.pause_rounded, color: const Color(0xFFE53935)),
                label: Text(paused ? 'Resume' : 'Pause', style: const TextStyle(color: Color(0xFFE53935), fontWeight: FontWeight.w600)),
              ),
              const Spacer(),
              if (onOnce != null) ...[
                IconButton(tooltip: 'Play once', isSelected: once, onPressed: onOnce, icon: OnceBadge(color: once ? context.primary : bc.muted, filled: once)),
                const SizedBox(width: 6),
              ],
              GestureDetector(
                onTap: onSend,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: context.primary, shape: BoxShape.circle),
                  child: Icon(Icons.send_rounded, color: context.onPrimary),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Live bars from the mic level, newest on the right.
class _WavePainter extends CustomPainter {
  final List<double> amps;
  final Color color;
  _WavePainter(this.amps, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    const step = 4.0;
    final n = (size.width / step).floor();
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final start = amps.length > n ? amps.length - n : 0;
    final mid = size.height / 2;
    for (var i = 0; i < n; i++) {
      final j = start + i;
      final v = j < amps.length ? amps[j] : 0.06;
      final x = i * step + 1.5;
      final h = (v * size.height / 2).clamp(1.5, size.height / 2);
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint..color = j < amps.length ? color : color.withOpacity(0.25));
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}


/// Centered note in group chats ("Riya added Aman").
/// "Voice call · 4 min" / "Missed video call · Tap to call back" inside a chat.
class CallRecordBubble extends StatelessWidget {
  final Message m;
  final VoidCallback onTap;
  const CallRecordBubble({super.key, required this.m, required this.onTap});

  static String durText(int s) => s >= 60 ? '${s ~/ 60} min' : '$s sec';

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final me = m.fromMe;
    final video = m.media?['v'] == true;
    final missed = m.media?['missed'] == true;
    final dur = (m.media?['dur'] as int?) ?? 0;
    final reason = CallAbout.fromJson(m.media?['ab'])?.reason ?? '';
    final title = !me && missed ? (video ? 'Missed video call' : 'Missed voice call') : (video ? 'Video call' : 'Voice call');
    final sub = !me && missed ? 'Tap to call back' : (missed || dur == 0 ? 'No answer' : durText(dur));
    final bg = me ? bc.outBubble : bc.inBubble;
    final fg = me ? bc.onOutBubble : bc.text;
    final iconColor = !me && missed ? const Color(0xFFE5484D) : fg;
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Ink(
              decoration: BoxDecoration(color: bg, gradient: me ? bc.brand : null, borderRadius: BorderRadius.circular(21)),
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: fg.withOpacity(0.12), shape: BoxShape.circle),
                  child: Stack(alignment: Alignment.center, children: [
                    Icon(video ? Icons.videocam_rounded : Icons.call_rounded, size: 20, color: iconColor),
                    if (!me && missed) const Positioned(left: 4, bottom: 4, child: Icon(Icons.call_received_rounded, size: 12, color: Color(0xFFE5484D))),
                    if (me) Positioned(left: 4, bottom: 4, child: Icon(Icons.call_made_rounded, size: 12, color: fg.withOpacity(0.8))),
                  ]),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(minWidth: 120, maxWidth: chatWidth(context, 0.5)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: fg)),
                    if (reason.isNotEmpty) Text(reason, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.3, color: fg)),
                    const SizedBox(height: 2),
                    Text(sub, style: TextStyle(fontSize: 13, color: fg.withOpacity(0.75))),
                  ]),
                ),
                const SizedBox(width: 10),
                Text(hhmm(m.time), style: TextStyle(fontSize: 11, color: fg.withOpacity(0.7))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Chat header line. "last seen today at 2:31 PM" is shown in full, then slides
/// left until only "2:31 PM" is left. Another day stays: "yesterday at 11:30 PM".
/// Anything else (online, typing…) is still, shrunk to fit.
class _HeaderSubtitle extends StatefulWidget {
  final String text;
  final TextStyle style;
  const _HeaderSubtitle({super.key, required this.text, required this.style});

  @override
  State<_HeaderSubtitle> createState() => _HeaderSubtitleState();
}

class _HeaderSubtitleState extends State<_HeaderSubtitle> with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  Timer? _wait;

  /// The part that slides away; empty when nothing should move.
  String get _gone {
    for (final p in const ['last seen today at ', 'last seen ']) {
      if (widget.text.startsWith(p) && widget.text.contains(' at ')) return p;
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    if (_gone.isNotEmpty) {
      _wait = Timer(const Duration(milliseconds: 1600), () {
        if (mounted) _slide.forward();
      });
    }
  }

  @override
  void dispose() {
    _wait?.cancel();
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gone = _gone;
    if (gone.isEmpty) {
      return FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(widget.text, maxLines: 1, style: widget.style));
    }
    final curve = CurvedAnimation(parent: _slide, curve: Curves.easeInOut);
    return LayoutBuilder(
      builder: (context, box) => SizedBox(
        width: box.maxWidth,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(children: [
            ClipRect(
              child: AnimatedBuilder(
                animation: curve,
                builder: (_, child) => Align(alignment: Alignment.centerRight, widthFactor: 1 - curve.value, child: child),
                child: Text(gone, maxLines: 1, style: widget.style),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: box.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(widget.text.substring(gone.length), maxLines: 1, style: widget.style),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Simple copy of a message for the Message info screen.
class _InfoBubble extends StatelessWidget {
  final Message m;
  const _InfoBubble({required this.m});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final label = switch (m.kind) {
      MsgKind.image => m.text.trim().isEmpty ? '📷 Photo' : '📷 ${m.text}',
      MsgKind.video => m.text.trim().isEmpty ? '🎥 Video' : '🎥 ${m.text}',
      MsgKind.voice => m.media?['once'] == true ? '① Voice message' : '🎤 Voice message',
      MsgKind.doc => '📄 ${(m.media?['name'] as String?) ?? 'Document'}',
      MsgKind.location => '📍 Location',
      MsgKind.contact => '👤 ${(m.media?['name'] as String?) ?? 'Contact'}',
      MsgKind.poll => '📊 ${(m.media?['q'] as String?) ?? 'Poll'}',
      MsgKind.checklist => '☑️ ${(m.media?['title'] as String?) ?? 'Checklist'}',
      MsgKind.ledger => '₹ ${(m.media?['title'] as String?) ?? 'Hisaab'}',
      MsgKind.screen => '📱 Screen share',
      MsgKind.capsule => '🔒 ${(m.media?['title'] as String?) ?? 'Capsule'}',
      MsgKind.event => '📅 ${(m.media?['title'] as String?) ?? 'Event'}',
      _ => m.text,
    };
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: chatWidth(context, 0.78)),
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 8),
        decoration: BoxDecoration(
          color: bc.outBubble,
          gradient: bc.brand,
          borderRadius: BorderRadius.circular(21),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 15, color: bc.onOutBubble, height: 1.35)),
          const SizedBox(height: 2),
          Text(hhmm(m.time), style: TextStyle(fontSize: 10.5, color: bc.onOutBubble.withOpacity(0.8))),
        ]),
      ),
    );
  }
}

/// A story in a chat: the real picture while I have it, else the copy that came with the message.
Widget _storyPicture(Map<String, dynamic> d, double w, double h) {
  final copy = Image.memory(base64Decode(d['th'] as String), fit: BoxFit.cover, width: w, height: h, filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, __, ___) => SizedBox(width: w, height: h));
  final f = StatusService.instance.pictureOf(d['id']);
  return f == null ? copy : Image.file(f, fit: BoxFit.cover, width: w, height: h, cacheWidth: (w * 3).round(), filterQuality: FilterQuality.medium, gaplessPlayback: true, errorBuilder: (_, __, ___) => copy);
}

/// Reply to a status: small copy of that status on top of the message.
class _StatusQuote extends StatelessWidget {
  final Map<String, dynamic> sr;
  final bool me;
  final Color fg;
  const _StatusQuote({required this.sr, required this.me, required this.fg});

  @override
  Widget build(BuildContext context) {
    final accent = me ? fg : context.primary;
    Widget? pic;
    if (sr['th'] is String) {
      try {
        pic = _storyPicture(sr, 46, 52);
      } catch (_) {}
    } else if (sr['bg'] is int) {
      pic = Container(width: 46, height: 52, color: Color(sr['bg'] as int), alignment: Alignment.center, child: const Icon(Icons.text_fields_rounded, color: Colors.white70, size: 18));
    }
    return IntrinsicWidth(child: Container(
      margin: const EdgeInsets.only(bottom: 6),
      constraints: const BoxConstraints(minWidth: 200),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: fg.withOpacity(0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Row(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('${me ? (sr['n'] ?? 'Story') : 'You'} · Story', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accent)),
              Text((sr['t'] as String?) ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: fg.withOpacity(0.85))),
            ]),
          ),
        ),
        if (pic != null) StoryLink.wait(pic),
      ]),
    ));
  }
}

/// "X mentioned you in their status" card.
class _MentionCard extends StatelessWidget {
  final Map<String, dynamic> md;
  final Color fg;
  final bool me;
  const _MentionCard({required this.md, required this.fg, required this.me});

  @override
  Widget build(BuildContext context) {
    Widget? pic;
    if (md['th'] is String) {
      try {
        pic = _storyPicture(md, 220, 220);
      } catch (_) {}
    } else if (md['bg'] is int) {
      pic = Container(
        width: 220,
        height: 220,
        color: Color(md['bg'] as int),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(12),
        child: Text((md['t'] as String?) ?? '', textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (pic != null) ClipRRect(borderRadius: BorderRadius.circular(10), child: StoryLink.wait(pic)),
        const SizedBox(height: 6),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.alternate_email_rounded, size: 15, color: fg.withOpacity(0.8)),
          const SizedBox(width: 4),
          Flexible(child: Text(me ? 'You mentioned them in your story' : 'Mentioned you in their story', style: TextStyle(fontSize: 13, color: fg.withOpacity(0.85), fontStyle: FontStyle.italic))),
        ]),
        const SizedBox(height: 4),
        Text('View story', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
      ]),
    );
  }
}

class _SystemPill extends StatelessWidget {
  final String text;
  const _SystemPill({required this.text});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: bc.surface.withOpacity(0.92), borderRadius: BorderRadius.circular(10)),
        child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: bc.muted)),
      ),
    );
  }
}

/// Swipe a message to the right to reply to it.
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  const _SwipeToReply({super.key, required this.child, required this.onReply});
  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> with SingleTickerProviderStateMixin {
  double _dx = 0;
  bool _fired = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))
    ..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  double _from = 0;
  static const _trigger = 64.0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        _back.stop();
        setState(() => _dx = (_dx + d.delta.dx).clamp(0.0, 96.0));
        if (!_fired && _dx >= _trigger) {
          _fired = true;
        }
      },
      onHorizontalDragEnd: (_) {
        if (_fired) widget.onReply();
        _fired = false;
        _from = _dx;
        _back.forward(from: 0);
      },
      child: Stack(alignment: Alignment.centerLeft, children: [
        if (_dx > 8)
          Opacity(
            opacity: (_dx / _trigger).clamp(0.0, 1.0),
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: CircleAvatar(radius: 15, backgroundColor: Colors.black26, child: const Icon(Icons.reply_rounded, size: 18, color: Colors.white)),
            ),
          ),
        Transform.translate(offset: Offset(_dx, 0), child: widget.child),
      ]),
    );
  }
}

/// Who reacted: add or change yours, or tap your row to remove it.
void _showReaction(BuildContext context, Message m) {
  if (!m.reacted) return;
  final mine = m.reaction;
  final n = m.reactions.length + (mine == null ? 0 : 1);
  final counts = <String, int>{};
  for (final e in [if (mine != null) mine, ...m.reactions.values]) {
    counts[e] = (counts[e] ?? 0) + 1;
  }
  final bc = context.bc;
  final s = AppState.instance;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text(n == 1 ? '1 reaction' : '$n reactions', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Wrap(spacing: 8, children: [
            ActionChip(
              label: Icon(Icons.add_reaction_outlined, size: 20, color: bc.muted),
              onPressed: () async {
                final picked = await showModalBottomSheet<String>(
                  context: sheet,
                  builder: (p) => SafeArea(
                    child: SizedBox(
                      height: 320,
                      child: EmojiPicker(
                        onEmojiSelected: (_, em) => Navigator.pop(p, em.emoji),
                        config: const Config(height: 320, bottomActionBarConfig: BottomActionBarConfig(enabled: false)),
                      ),
                    ),
                  ),
                );
                if (picked == null) return;
                if (picked != m.reaction) s.react(m, picked);
                if (sheet.mounted) Navigator.pop(sheet);
              },
            ),
            for (final e in counts.entries) Chip(label: Text('${e.key} ${e.value}'), backgroundColor: context.primary.withOpacity(0.18)),
          ]),
        ),
        if (mine != null)
          ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Avatar(initials: s.name.isEmpty ? 'Y' : s.name[0].toUpperCase(), colorIndex: 2, size: 42, photo: s.myPhoto),
          title: const Text('You', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Tap to remove'),
          trailing: Text(mine, style: const TextStyle(fontSize: 26)),
          onTap: () {
            if (m.reaction != null) s.react(m, m.reaction!);
            Navigator.pop(sheet);
          },
        ),
        for (final r in m.reactions.entries)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Builder(builder: (_) {
              final name = Messenger.instance.nameFor(r.key);
              final c = s.chats.where((c) => c.peerId == r.key).firstOrNull;
              return Avatar(initials: c?.initials ?? (name.isEmpty ? '?' : name[0].toUpperCase()), colorIndex: c?.colorIndex ?? 0, size: 42, photo: c?.photo);
            }),
            title: Text(Messenger.instance.nameFor(r.key), style: const TextStyle(fontWeight: FontWeight.w700)),
            trailing: Text(r.value, style: const TextStyle(fontSize: 26)),
          ),
        const SizedBox(height: 12),
      ]),
    ),
  );
}
