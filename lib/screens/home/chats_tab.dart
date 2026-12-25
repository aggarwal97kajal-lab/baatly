import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/services.dart';
import '../../data/secure_screen.dart';
import 'status_tab.dart';
import 'package:flutter/material.dart';
import '../settings/you_tab.dart';
import '../settings/busy_mode.dart';
import '../settings/birthdays_screen.dart';
import '../settings/qr_screen.dart';
import '../settings/accounts_ui.dart';
import 'package:local_auth/local_auth.dart';

import '../../data/app_state.dart';
import '../chat/camera_screen.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/chat_dialogs.dart';
import '../../widgets/common.dart';
import 'search_screen.dart';
import '../../widgets/tour.dart';
import '../chat/broadcast.dart';
import '../chat/chat_screen.dart';
import '../chat/new_chat_screen.dart';

class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key});
  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> {
  int _filter = 0;

  @override
  void initState() {
    super.initState();
    Messenger.instance.watchListPresence(true);
  }

  @override
  void dispose() {
    Messenger.instance.watchListPresence(false);
    super.dispose();
  }

  void _setFilter(int i) => setState(() => _filter = i);
  String _q = '';
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final s = AppState.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        // A chat opened but never used (no messages) doesn't show, like WhatsApp.
        var list = s.chats
            .where((c) => c.archived == _showArchived && !c.locked && (c.isGroup || c.messages.isNotEmpty || c.draft != null || c.pinned || _filter >= 3))
            .toList();
        final lockedCount = s.chats.where((c) => c.locked).length;
        if (_filter == 1) list = list.where((c) => c.unread > 0).toList();
        if (_filter == 2) list = list.where((c) => c.isGroup).toList();
        if (_filter == 3) list = list.where((c) => c.favourite).toList();
        if (_filter >= 4) {
          final i = _filter - 4;
          if (i >= s.chatLists.length) {
            _filter = 0;
          } else {
            final name = s.chatLists[i];
            list = list.where((c) => c.lists.contains(name)).toList();
          }
        }
        if (_q.isNotEmpty) {
          final q = _q.toLowerCase();
          list = list.where((c) => c.name.toLowerCase().contains(q) || c.messages.any((m) => m.text.toLowerCase().contains(q))).toList();
        }
        list.sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          return b.sortTime.compareTo(a.sortTime);
        });
        final unreadCount = s.chats.where((c) => c.unread > 0 && !c.archived).length;
        final archivedCount = s.chats.where((c) => c.archived).length;

        return Scaffold(
          backgroundColor: bc.bg,
          floatingActionButton: GradientFab(
            key: tourNewChat,
            icon: Icons.add_comment_rounded,
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
          ),
          body: SafeArea(
            child: CustomScrollView(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 14, 0),
                  child: Row(children: [
                    if (_showArchived)
                      IconButton(onPressed: () => setState(() => _showArchived = false), icon: const Icon(Icons.arrow_back_rounded)),
                    if (_showArchived)
                      Text('Archived', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: bc.text))
                    else
                      LargeTitle(kicker: 'BAATLY', title: 'Chats'),
                    const Spacer(),
                    RoundIconButton(key: tourCamera, icon: Icons.photo_camera_outlined, onTap: () => cameraToChats(context)),
                    const SizedBox(width: 8),
                    const AccountSwitchButton(),
                    PopupMenuButton<String>(
                      key: tourMenu,
                      icon: RoundIconChrome(icon: Icons.more_vert_rounded),
                      padding: EdgeInsets.zero,
                      onSelected: (v) async {
                        if (v == 'bc') {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BroadcastEditor()));
                        } else if (v == 'qr') {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QrScreen(scan: true)));
                        } else if (v == 'settings') {
                          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
                        } else if (v == 'list') {
                          final saved = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ChatListEditor()));
                          if (saved != null && mounted) setState(() => _filter = 4 + s.chatLists.indexOf(saved));
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'bc', child: Text('New broadcast')),
                        PopupMenuItem(value: 'list', child: Text('New list')),
                        PopupMenuItem(value: 'qr', child: Text('Scan QR code')),
                        PopupMenuItem(value: 'settings', child: Text('Settings')),
                      ],
                    ),
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SearchScreen())),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(16), border: Border.all(color: bc.line)),
                      child: Row(children: [
                        Icon(Icons.search_rounded, color: bc.muted),
                        const SizedBox(width: 10),
                        Text('Search chats, messages…', style: TextStyle(color: bc.muted, fontSize: 15)),
                      ]),
                    ),
                  ),
                ),
              ),
              if (!_showArchived && s.busyOn)
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                    decoration: BoxDecoration(color: context.primary.withOpacity(0.13), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      Icon(Icons.do_not_disturb_on_outlined, color: context.primary, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BusyModeScreen())),
                          child: Text(s.busyNow ? 'Busy mode is on' : 'Busy mode · ${busySummary()}',
                              style: TextStyle(color: context.primary, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      TextButton(onPressed: () => s.toggle(() => s.busyOn = false), child: const Text('Turn off')),
                    ]),
                  ),
                ),
              if (!_showArchived) const SliverToBoxAdapter(child: BirthdayTodayCard()),
              if (!_showArchived)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 52,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                      children: [
                        for (final (i, label) in ['All', 'Unread $unreadCount', 'Groups', 'Favourites'].indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Pill(label: label, selected: _filter == i, onTap: () => setState(() => _filter = i)),
                          ),
                        for (final (i, name) in s.chatLists.indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onLongPress: () => _listMenu(context, name),
                              child: Pill(
                                label: () {
                                  final n = s.chats.where((c) => c.lists.contains(name) && c.unread > 0).length;
                                  return n > 0 ? '$name $n' : name;
                                }(),
                                selected: _filter == 4 + i,
                                onTap: () => setState(() => _filter = 4 + i),
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Pill(
                            label: '+',
                            onTap: () async {
                              final saved = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ChatListEditor()));
                              if (saved != null && mounted) setState(() => _filter = 4 + s.chatLists.indexOf(saved));
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (!_showArchived && lockedCount > 0 && _q.isEmpty && _filter == 0)
                SliverToBoxAdapter(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: Icon(Icons.lock_outline_rounded, color: bc.text),
                    title: Text('Locked chats', style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
                    trailing: Text('$lockedCount', style: TextStyle(color: context.primary, fontWeight: FontWeight.w700)),
                    onTap: () async {
                      if (!await unlockWithFingerprint('Open locked chats')) return;
                      if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LockedChatsScreen()));
                    },
                  ),
                ),
              if (!_showArchived && archivedCount > 0 && _q.isEmpty && _filter == 0)
                SliverToBoxAdapter(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                    leading: Icon(Icons.archive_outlined, color: bc.text),
                    title: Text('Archived', style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
                    trailing: Text('$archivedCount', style: TextStyle(color: context.primary, fontWeight: FontWeight.w700)),
                    onTap: () => setState(() => _showArchived = true),
                  ),
                ),
              if (list.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.forum_outlined, size: 56, color: bc.muted.withOpacity(0.5)),
                      const SizedBox(height: 10),
                      Text(_q.isEmpty ? 'No chats here yet' : 'No results for "$_q"', style: TextStyle(color: bc.muted)),
                    ]),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) => _ChatRow(chat: list[i]),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 90)),
            ]),
          ),
        );
      },
    );
  }
}

extension _Lists on _ChatsTabState {
  Future<void> _listMenu(BuildContext context, String name) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.edit_outlined), title: Text('Edit "$name"'), onTap: () => Navigator.pop(sh, 'edit')),
          ListTile(leading: const Icon(Icons.arrow_back_rounded), title: const Text('Move left'), onTap: () => Navigator.pop(sh, 'left')),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE5484D)),
            title: const Text('Delete list', style: TextStyle(color: Color(0xFFE5484D))),
            subtitle: const Text('Chats stay, only the list goes'),
            onTap: () => Navigator.pop(sh, 'del'),
          ),
        ]),
      ),
    );
    final s = AppState.instance;
    if (v == 'edit' && context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatListEditor(name: name)));
    } else if (v == 'del') {
      s.deleteList(name);
      _setFilter(0);
    } else if (v == 'left') {
      final i = s.chatLists.indexOf(name);
      if (i > 0) {
        s.chatLists
          ..removeAt(i)
          ..insert(i - 1, name);
        s.saveList(name, name, {for (final c in s.chats) if (c.lists.contains(name)) c.id});
        _setFilter(4 + i - 1);
      }
    }
  }
}

/// Create / edit one of my chat lists: name + which chats are in it.
class ChatListEditor extends StatefulWidget {
  final String? name;
  const ChatListEditor({super.key, this.name});

  @override
  State<ChatListEditor> createState() => _ChatListEditorState();
}

class _ChatListEditorState extends State<ChatListEditor> {
  late final _name = TextEditingController(text: widget.name ?? '');
  late final Set<String> _picked = {
    for (final c in AppState.instance.chats)
      if (widget.name != null && c.lists.contains(widget.name)) c.id,
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final n = _name.text.trim();
    if (n.isEmpty) return;
    final s = AppState.instance;
    if (n != widget.name && s.chatLists.contains(n)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You already have a list with this name')));
      return;
    }
    s.saveList(widget.name, n, _picked);
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final chats = AppState.instance.chats.where((c) => !c.locked && (c.isGroup || c.messages.isNotEmpty || c.isNotes)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(
        title: Text(widget.name == null ? 'New list' : 'Edit list'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: TextField(
            controller: _name,
            autofocus: widget.name == null,
            maxLength: 24,
            decoration: const InputDecoration(labelText: 'List name', hintText: 'e.g. Family, Office, Dosto'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Text('Included chats · ${_picked.length}', style: TextStyle(color: context.primary, fontWeight: FontWeight.w600)),
        ),
        for (final c in chats)
          CheckboxListTile(
            value: _picked.contains(c.id),
            onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
            secondary: Avatar(initials: c.initials, colorIndex: c.colorIndex, photo: c.photo, size: 42),
            title: Text(c.name, style: TextStyle(color: bc.text)),
          ),
      ]),
    );
  }
}

class _ChatRow extends StatelessWidget {
  final Chat chat;
  const _ChatRow({required this.chat});

  void _menu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        minimum: const EdgeInsets.only(bottom: 32),
        child: Column(mainAxisSize: MainAxisSize.min, children: _options(context)),
      ),
    );
  }

  /// Holding the photo: read the latest messages without marking them read,
  /// with the same options as the menu underneath.
  Future<void> _preview(BuildContext context) async {
    HapticFeedback.vibrate();
    final secure = chat.vanishKeep != null;
    if (secure) unawaited(SecureScreen.hold());
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: true,
      barrierLabel: 'Close preview',
      barrierColor: const Color(0x73000000),
      transitionDuration: const Duration(milliseconds: 180),
      transitionBuilder: (_, a, __, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)), child: child),
      ),
      pageBuilder: (page, _, __) => _ChatPreview(
        chat: chat,
        options: _options(context),
        onOpen: () {
          Navigator.pop(page);
          _open(context);
        },
      ),
    );
    if (secure) unawaited(SecureScreen.release());
  }

  void _open(BuildContext context) {
    AppState.instance.openChat(chat);
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
  }

  Widget _avatar(double size) => Hero(tag: 'av-${chat.id}', child: Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: size, online: chat.online || chat.presence == 'online'));

  List<Widget> _options(BuildContext context) {
    final s = AppState.instance;
    return [
        ListTile(
          leading: Icon(chat.favourite ? Icons.favorite_rounded : Icons.favorite_border_rounded),
          title: Text(chat.favourite ? 'Remove from favourites' : 'Add to favourites'),
          onTap: () {
            Navigator.pop(context);
            s.toggle(() => chat.favourite = !chat.favourite);
          },
        ),
        ListTile(
          leading: Icon(chat.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
          title: Text(chat.pinned ? 'Unpin' : 'Pin'),
          onTap: () {
            s.toggle(() => chat.pinned = !chat.pinned);
            Navigator.pop(context);
          },
        ),
        ListTile(
          leading: Icon(chat.muted ? Icons.volume_up_rounded : Icons.volume_off_rounded),
          title: Text(chat.muted ? 'Unmute' : 'Mute'),
          subtitle: chat.muted ? Text(muteLabel(chat)) : null,
          onTap: () {
            Navigator.pop(context);
            showMuteDialog(context, chat);
          },
        ),
        ListTile(
          leading: Icon(chat.locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded),
          title: Text(chat.locked ? 'Unlock chat' : 'Lock chat'),
          subtitle: chat.locked ? null : const Text('Hide it in Locked chats, open with fingerprint'),
          onTap: () async {
            Navigator.pop(context);
            if (!await unlockWithFingerprint(chat.locked ? 'Unlock this chat' : 'Lock this chat')) return;
            s.toggle(() => chat.locked = !chat.locked);
          },
        ),
        ListTile(
          leading: const Icon(Icons.archive_outlined),
          title: Text(chat.archived ? 'Unarchive' : 'Archive'),
          onTap: () {
            s.toggle(() => chat.archived = !chat.archived);
            Navigator.pop(context);
          },
        ),
        ListTile(
          leading: const Icon(Icons.mark_chat_unread_outlined),
          title: const Text('Mark as unread'),
          onTap: () {
            s.toggle(() => chat.unread = chat.unread == 0 ? 1 : chat.unread);
            Navigator.pop(context);
          },
        ),
        if (!chat.isRealGroup || chat.left)
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFB3261E)),
            title: Text(chat.isRealGroup ? 'Delete group' : 'Delete chat', style: const TextStyle(color: Color(0xFFB3261E))),
            onTap: () async {
              Navigator.pop(context);
              final ok = await showDialog<bool>(
                context: context,
                builder: (d) => AlertDialog(
                  title: Text(chat.isRealGroup ? 'Delete "${chat.name}"?' : 'Delete chat with ${chat.name}?'),
                  content: const Text('Messages will be removed from this phone.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                    TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete', style: TextStyle(color: Color(0xFFB3261E)))),
                  ],
                ),
              );
              if (ok == true) s.deleteChat(chat);
            },
          ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final m = chat.last;
    final unread = chat.unread > 0;
    final status = chat.isGroup ? null : statusOf(chat.peerId);
    var (pIcon, preview) = messagePreview(m);
    if (m != null && chat.isGroup && m.from != null && !m.fromMe && m.kind != MsgKind.system && !m.deleted) {
      preview = '${Messenger.instance.nameFor(m.from!)}: $preview';
    }
    return InkWell(
      onTap: () => _open(context),
      onLongPress: () => _menu(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        child: Row(children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Has a status: open it. Otherwise the photo, as before.
            onTap: () {
              if (status == null) {
                showProfilePeek(context, chat);
              } else {
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => StatusViewer(item: status)));
              }
            },
            onLongPress: () => _preview(context),
            child: status == null ? _avatar(54) : statusRing(status, _avatar(46)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(chat.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: bc.text)),
                ),
                Text(chat.draft != null && chat.draftAt != null && chat.sortTime == chat.draftAt ? chatTime(chat.draftAt!) : (m == null ? '' : chatTime(m.time)),
                    style: TextStyle(fontSize: 12, color: unread ? context.primary : bc.muted, fontWeight: unread ? FontWeight.w700 : FontWeight.w400)),
              ]),
              const SizedBox(height: 3),
              if (chat.typing)
                Text(chat.typingName != null ? '${chat.typingName} is typing…' : 'typing…', style: TextStyle(fontSize: 13, color: context.primary, fontWeight: FontWeight.w700))
              else if (chat.draft != null)
                Row(children: [
                  Text('Draft: ', style: TextStyle(fontSize: 13, color: context.primary, fontWeight: FontWeight.w700)),
                  Expanded(
                    child: Text(chat.draft!.replaceAll('\n', ' '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: bc.muted)),
                  ),
                  if (chat.muted) Icon(Icons.volume_off_rounded, size: 16, color: bc.muted),
                  if (chat.pinned) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.push_pin_rounded, size: 15, color: bc.muted)),
                  if (unread)
                    Container(
                      margin: const EdgeInsets.only(left: 6),
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: chat.muted ? bc.muted : null, gradient: chat.muted ? null : bc.brand, borderRadius: BorderRadius.circular(10)),
                      child: Text('${chat.unread}', style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                ])
              else
              Row(children: [
                if (m != null && m.fromMe && !m.deleted) ...[Ticks(status: m.status, color: bc.muted), const SizedBox(width: 3)],
                if (pIcon != null) ...[Icon(pIcon, size: 15, color: context.primary), const SizedBox(width: 3)],
                Expanded(
                  child: Text(preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: unread ? bc.text : bc.muted, fontWeight: unread ? FontWeight.w500 : FontWeight.w400)),
                ),
                if (chat.muted) Icon(Icons.volume_off_rounded, size: 16, color: bc.muted),
                if (chat.pinned) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.push_pin_rounded, size: 15, color: bc.muted)),
                if (unread)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    constraints: const BoxConstraints(minWidth: 20),
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: chat.muted ? bc.muted : null, gradient: chat.muted ? null : bc.brand, borderRadius: BorderRadius.circular(10)),
                    child: Text('${chat.unread}', style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}


/// Fingerprint / screen lock check. Phones without a lock pass straight through.
Future<bool> unlockWithFingerprint(String reason) async {
  try {
    final auth = LocalAuthentication();
    if (!await auth.isDeviceSupported()) return true;
    return await auth.authenticate(localizedReason: reason, options: const AuthenticationOptions(biometricOnly: false, stickyAuth: true));
  } catch (_) {
    return false;
  }
}

class LockedChatsScreen extends StatelessWidget {
  const LockedChatsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final list = s.chats.where((c) => c.locked).toList()
          ..sort((a, b) => (b.last?.time ?? DateTime(0)).compareTo(a.last?.time ?? DateTime(0)));
        return Scaffold(
          appBar: AppBar(title: const Text('Locked chats')),
          body: list.isEmpty
              ? const Center(child: Text('No locked chats'))
              : ListView.builder(itemCount: list.length, itemBuilder: (_, i) => _ChatRow(chat: list[i])),
        );
      },
    );
  }
}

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
    preview = m.fromMe ? 'You mentioned them in your status' : 'Mentioned you in their status';
  } else if (m != null && m.kind == MsgKind.call) {
    final v = m.media?['v'] == true;
    final missed = m.media?['missed'] == true;
    pIcon = v ? Icons.videocam_rounded : Icons.call_rounded;
    preview = !m.fromMe && missed ? (v ? 'Missed video call' : 'Missed voice call') : (v ? 'Video call' : 'Voice call');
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
    } else if (m.kind == MsgKind.voice) {
      pIcon = Icons.mic_rounded;
      preview = 'Voice message · ${MediaFiles.fmtDur(m.voiceSeconds)}';
    } else {
      preview = m.text.replaceAll('\n', ' ');
    }
  }
  return (pIcon, preview);
}

class _ChatPreview extends StatelessWidget {
  final Chat chat;
  final List<Widget> options;
  final VoidCallback onOpen;
  const _ChatPreview({required this.chat, required this.options, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    // Newest first, for the reversed list. Nothing here marks anything as read.
    final list = [for (final m in chat.messages.reversed) if (m.media?['sched'] == null) m].take(40).toList();
    // The "unread" line goes above the oldest unread message.
    var left = chat.unread;
    var line = -1;
    for (var i = 0; i < list.length && left > 0; i++) {
      if (!list[i].fromMe) {
        left--;
        line = i;
      }
    }
    final sub = chat.isRealGroup ? Messenger.instance.memberLine(chat) : (chat.presence ?? '');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.pop(context),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: GestureDetector(
                onTap: onOpen,
                child: Material(
                  color: bc.bg,
                  borderRadius: BorderRadius.circular(22),
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    Container(
                      color: bc.surface,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(children: [
                        Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 38),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
                            if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: bc.muted)),
                          ]),
                        ),
                      ]),
                    ),
                    Expanded(
                      child: ChatBackground(
                        photoPath: chat.themePhoto,
                        wallpaper: chat.themeWallpaper == null ? null : Wallpaper.values[chat.themeWallpaper!.clamp(0, Wallpaper.values.length - 1)],
                        child: list.isEmpty
                            ? Center(child: Text('No messages yet', style: TextStyle(color: bc.muted)))
                            : ListView.builder(
                                reverse: true,
                                padding: const EdgeInsets.all(12),
                                itemCount: list.length,
                                itemBuilder: (context, i) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  if (i == line)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Text(
                                        chat.unread == 1 ? '1 unread message' : '${chat.unread} unread messages',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.primary),
                                      ),
                                    ),
                                  _bubble(context, list[i]),
                                ]),
                              ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 280, maxHeight: MediaQuery.of(context).size.height * 0.5),
              child: Material(
                color: bc.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: ListTileTheme.merge(
                    dense: true,
                    child: Column(mainAxisSize: MainAxisSize.min, children: options),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, Message m) {
    final bc = context.bc;
    final (icon, text) = messagePreview(m);
    final plain = !m.deleted && m.kind == MsgKind.text && m.media?['mention'] == null;
    final photo = !m.deleted && m.kind == MsgKind.image && m.media?['once'] != true && m.mediaPath != null && File(m.mediaPath!).existsSync();
    final fg = m.fromMe ? Colors.white : bc.text;
    return Align(
      alignment: m.fromMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 250),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(13, 8, 13, 6),
        decoration: BoxDecoration(color: m.fromMe ? context.primary : bc.surface, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (chat.isGroup && !m.fromMe && m.from != null)
            Text(Messenger.instance.nameFor(m.from!), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.primary)),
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
