import '../home/status_tab.dart';
import 'notif_style.dart';
import '../../widgets/scroll_blur.dart';
import 'dart:io';
import 'photo_screen.dart';
import 'package:flutter/services.dart';
import '../settings/identities_screen.dart';
import 'package:flutter/material.dart';
import '../../data/birthdays.dart';
import '../settings/birthdays_screen.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/chat_dialogs.dart';
import '../../widgets/common.dart';
import '../../widgets/photo_viewer.dart';
import 'starred_screen.dart';
import 'chat_tools.dart';
import 'safety_screens.dart';
import 'contact_actions.dart';
import 'group_screens.dart';
import 'chat_screen.dart';
import '../../data/contacts.dart';
import '../settings/privacy_screen.dart';
import '../../data/messenger.dart';
import '../../data/calls.dart';
import '../../data/group_calls.dart';
import '../settings/wallpaper_screen.dart';

class ChatInfoScreen extends StatelessWidget {
  final Chat chat;
  /// Opened from the chat list: Message opens the chat. From inside the chat it goes back.
  final bool outside;
  const ChatInfoScreen({super.key, required this.chat, this.outside = false});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final s = AppState.instance;
    void call(bool video) {
      if (chat.peerId != null) {
        CallService.instance.start(chat, video: video);
      } else if (chat.isRealGroup) {
        GroupCallService.instance.start(chat, video: video);
      } else {
        showComingSoon(context, video ? 'Video call' : 'Audio call');
      }
    }

    Widget action(IconData i, String l, VoidCallback onTap, {bool strong = false}) {
      final fg = strong ? context.onPrimary : bc.text;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.5),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: strong ? context.primary : (context.isDark ? null : bc.raised),
              gradient: strong || !context.isDark ? null : bc.lit,
              border: strong ? null : Border.all(color: context.isDark ? const Color(0x1FFFFFFF) : bc.line, width: 0.8),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(children: [
                  Icon(i, color: fg, size: 24),
                  const SizedBox(height: 5),
                  Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: fg)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    final media = [
      for (final m in chat.messages.reversed)
        if (m.kind == MsgKind.image && !m.deleted && !m.hidden && m.media?['stk'] != true && m.media?['once'] != true && m.mediaPath != null && File(m.mediaPath!).existsSync()) m,
    ];
    final heroH = (MediaQuery.of(context).size.height * 0.52).clamp(300.0, 520.0);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        return WithScroll(builder: (context, scroll) {
        final cover = chat.peerId == null || chat.isGroup || chat.isNotes ? null : Messenger.instance.coverOf(chat.peerId!);
        // With a story, their photo is round with the ring around it, also without a cover.
        final story = chat.isGroup || chat.isNotes ? null : statusOf(chat.peerId);
        final round = cover != null || story != null;
        return Scaffold(
        backgroundColor: bc.bg,
        extendBodyBehindAppBar: true,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: OnScroll(c: scroll, builder: (context, at, _) {
          // When the photo is nearly gone, and when the name has gone under the bar.
          final d = ease01((at - (round ? 130 : heroH * 0.47)) / 70);
          final title = ease01((at - (round ? 320 : heroH - 150)) / 50);
          return AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          shape: const Border(), // no line across the photo
          scrolledUnderElevation: 0,
          systemOverlayStyle: barsFor(context, d),
          flexibleSpace: Opacity(opacity: title, child: const SizedBox.expand(child: TopFade())),
          centerTitle: true,
          title: Opacity(opacity: title, child: Text(chat.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          leadingWidth: 64,
          leading: Center(child: Tooltip(message: 'Back', child: GestureDetector(onTap: () => Navigator.of(context).maybePop(), child: FadingChrome(icon: Icons.arrow_back_rounded, d: d)))),
          actions: [
            if (chat.peerId != null && (chat.phone ?? '').isNotEmpty)
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                child: FadingChrome(icon: Icons.more_horiz_rounded, d: d),
                onSelected: (v) {
                  switch (v) {
                    case 'share':
                      shareContactCard(context, chat);
                    case 'edit':
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => EditContactScreen(chat: chat)));
                    case 'book':
                      viewInAddressBook(context, chat);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'share', child: Text('Share')),
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'book', child: Text('View in address book')),
                ],
              ),
            const SizedBox(width: 12),
          ],
        );
          }),
        ),
        body: ListView(
          controller: scroll,
          padding: EdgeInsets.zero,
          children: [
            if (round) CoverHero(chat: chat, cover: cover, story: story, scroll: scroll) else
            GestureDetector(
              onTap: chat.photo == null ? null : () => PhotoViewerScreen.open(context, chat.photo, chat.name),
              child: SizedBox(
                height: heroH,
                child: Stack(fit: StackFit.expand, children: [
                  MeltingPhoto(
                    c: scroll,
                    over: heroH * 0.75,
                    lag: 0.14,
                    image: chat.photo == null ? null : FileImage(File(chat.photo!)),
                    alignment: const Alignment(0, -0.4),
                    child: Stack(fit: StackFit.expand, children: [
                  PersonBackdrop(photo: chat.photo, colorIndex: chat.colorIndex, initials: chat.initials),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [const Color(0x73000000), const Color(0x00000000), const Color(0x00000000), context.isDark ? bc.bg : const Color(0xCC000000)],
                        stops: const [0, 0.25, 0.5, 1],
                      ),
                    ),
                  ),
                    ]),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 20,
                    child: SoftAway(c: scroll, from: heroH * 0.25, to: heroH * 0.55, sigma: 8, child: Column(children: [
                      Text(chat.name,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 40, height: 1.08, letterSpacing: -1.7, fontWeight: FontWeight.w600, color: Colors.white)),
                      if (!chat.isGroup && ((chat.phone ?? '').isNotEmpty || chat.username.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text((chat.phone ?? '').isNotEmpty ? ContactBook.pretty(chat.phone!) : '@${chat.username}', style: const TextStyle(fontSize: 16, color: Color(0xE6FFFFFF))),
                        ),
                      if (chat.isGroup || chat.about.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(chat.isGroup ? 'Group, ${chat.about}' : chat.about,
                              textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 1.3, color: Color(0xBFFFFFFF))),
                        ),
                    ])),
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11.5, 12, 11.5, 0),
              child: Material(
                type: MaterialType.transparency,
                child: Row(children: [
                  action(Icons.chat_bubble_rounded, 'Message', () {
                    final nav = Navigator.of(context);
                    if (!outside) return nav.pop();
                    s.openChat(chat);
                    nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => ChatScreen(chat: chat)));
                  }, strong: true),
                  action(Icons.call_rounded, 'Call', () => call(false)),
                  action(Icons.videocam_rounded, 'Video', () => call(true)),
                  action(Icons.search_rounded, 'Search', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatSearchScreen(chat: chat)))),
                ]),
              ),
            ),
            if (media.isNotEmpty) ...[
              InkWell(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatMediaScreen(chat: chat))),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 11),
                  child: Row(children: [
                    Expanded(child: Text('Media', style: TextStyle(fontSize: 17, letterSpacing: -0.4, fontWeight: FontWeight.w600, color: bc.text))),
                    Text('${media.length}', style: TextStyle(color: bc.muted)),
                    Icon(Icons.chevron_right_rounded, size: 20, color: bc.muted),
                  ]),
                ),
              ),
              SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: media.length.clamp(0, 20),
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => GestureDetector(
                    onTap: () => ChatPhotoScreen.open(context, chat, media[i], onReply: (_) {}),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.file(File(media[i].mediaPath!), width: 112, height: 112, cacheWidth: 336, fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            _Card(children: [
              if (!chat.isGroup && chat.peerId != null && !chat.isNotes) IdentityTile(chat: chat),
              if (!chat.isGroup && chat.peerId != null)
                ListTile(
                  leading: Icon(Icons.cake_outlined, color: bc.text),
                  title: const Text('Birthday'),
                  subtitle: Text(s.birthdayOf(chat.peerId!) == null
                      ? 'Add their birthday to get a reminder'
                      : '${Birthdays.fmt(s.birthdayOf(chat.peerId!)!)}${s.manualBirthdays.containsKey(chat.peerId) ? ' · added by you' : ''}'),
                  trailing: s.knownBirthdays.containsKey(chat.peerId) && !s.manualBirthdays.containsKey(chat.peerId)
                      ? null
                      : Icon(Icons.edit_outlined, color: bc.muted, size: 20),
                  onTap: s.knownBirthdays.containsKey(chat.peerId) && !s.manualBirthdays.containsKey(chat.peerId)
                      ? null
                      : () => editManualBirthday(context, chat.peerId!, chat.name),
                ),
              ListTile(
                leading: Icon(Icons.perm_media_outlined, color: bc.text),
                title: const Text('Media, links and docs'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatMediaScreen(chat: chat))),
              ),
              ListTile(
                leading: Icon(Icons.star_outline_rounded, color: bc.text),
                title: const Text('Starred messages'),
                trailing: Text('${chat.messages.where((m) => m.starred).length}', style: TextStyle(color: bc.muted)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StarredScreen(only: chat))),
              ),
              ListTile(
                leading: Icon(Icons.notifications_off_outlined, color: bc.text),
                title: const Text('Mute notifications'),
                subtitle: Text(muteLabel(chat)),
                trailing: Switch(value: chat.muted, onChanged: (_) => showMuteDialog(context, chat)),
                onTap: () => showMuteDialog(context, chat),
              ),
              if (chat.isReal && !chat.isNotes)
                ListTile(
                  leading: Icon(Icons.palette_outlined, color: bc.text),
                  title: const Text('Notification style'),
                  trailing: chat.notif == null ? (s.notifAll == null ? null : Text('Like all chats', style: TextStyle(color: bc.muted))) : Text('Own style', style: TextStyle(color: bc.muted)),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NotifStyleScreen(chat: chat))),
                ),
              SwitchListTile(
                secondary: Icon(Icons.push_pin_outlined, color: bc.text),
                title: const Text('Pin chat'),
                value: chat.pinned,
                onChanged: (v) => s.toggle(() => chat.pinned = v),
              ),
              ListTile(
                leading: Icon(Icons.wallpaper_rounded, color: bc.text),
                title: const Text('Wallpaper'),
                trailing: Text(s.wallpaper.label, style: TextStyle(color: bc.muted)),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WallpaperScreen(chat: chat))),
              ),
              ListTile(
                leading: Icon(Icons.timer_outlined, color: bc.text),
                title: const Text('Disappearing messages'),
                trailing: Text(PrivacyScreen.timerLabel(chat.disappear), style: TextStyle(color: bc.muted)),
                onTap: () async {
                  var v = chat.disappear;
                  final r = await showDialog<int>(
                    context: context,
                    builder: (d) => StatefulBuilder(
                      builder: (d, setD) => AlertDialog(
                        title: const Text('Disappearing messages'),
                        content: RadioGroup<int>(
                          groupValue: v,
                          onChanged: (x) => setD(() => v = x ?? 0),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            for (final o in const [86400, 604800, 7776000, 0])
                              RadioListTile<int>(value: o, contentPadding: EdgeInsets.zero, title: Text(PrivacyScreen.timerLabel(o))),
                          ]),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                          TextButton(onPressed: () => Navigator.pop(d, v), child: const Text('OK')),
                        ],
                      ),
                    ),
                  );
                  if (r != null) s.toggle(() => chat.disappear = r);
                },
              ),
              if (chat.isReal && chat.peerId != null && !chat.isNotes && !chat.request)
                SwitchListTile(
                  secondary: Icon(Icons.block_rounded, color: bc.text),
                  title: const Text('Stop sharing'),
                  subtitle: Text(chat.noShareTheirs
                      ? '${chat.name.split(' ').first} turned it on. Only they can turn it off.'
                      : chat.noShareMine
                          ? 'Forward, copy, save and screenshots are off for both of you'
                          : 'No one can forward, copy or save from this chat'),
                  value: chat.noShare,
                  onChanged: (v) async {
                    if (!chat.noShareMine && chat.noShareTheirs) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Only ${chat.name} can turn this off')));
                      return;
                    }
                    var ok = false;
                    try {
                      ok = await Messenger.instance.setNoShare(chat, v);
                    } catch (_) {}
                    if (!ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't change it. Check your internet.")));
                  },
                ),
              ListTile(
                leading: Icon(Icons.lock_outline_rounded, color: bc.text),
                title: const Text('Encryption'),
                subtitle: Text(chat.isReal ? 'Messages and calls are end-to-end encrypted. Tap to verify.' : 'Demo chat'),
                onTap: chat.peerId == null ? null : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SafetyNumberScreen(chat: chat))),
              ),
            ]),
            if (chat.peerId != null) ...[
              const SizedBox(height: 12),
              Builder(builder: (context) {
                final common = [
                  for (final g in s.chats)
                    if (g.isRealGroup && !g.left && g.members.contains(chat.peerId)) g
                ];
                return _Card(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(common.isEmpty ? 'No groups in common' : '${common.length} group${common.length == 1 ? '' : 's'} in common',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: bc.muted)),
                    ),
                  ),
                  ListTile(
                    leading: CircleAvatar(backgroundColor: context.primary, child: Icon(Icons.group_add_rounded, color: context.onPrimary)),
                    title: Text('Create group with ${chat.name.split(' ').first}'),
                    onTap: () => startNewGroup(context, preselected: {chat.peerId!}),
                  ),
                  for (final g in common)
                    ListTile(
                      leading: Avatar(initials: g.initials, colorIndex: g.colorIndex, photo: g.photo, size: 40),
                      title: Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        g.members.map((u) => u == Messenger.instance.myId ? 'You' : Messenger.instance.nameFor(u)).take(6).join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: g))),
                    ),
                ]);
              }),
            ],
            const SizedBox(height: 12),
            _Card(children: [
              ListTile(
                leading: const Icon(Icons.block_rounded, color: Color(0xFFE5392F)),
                title: Text('${Messenger.instance.isBlocked(chat.peerId) ? 'Unblock' : 'Block'} ${chat.name}', style: const TextStyle(color: Color(0xFFE5392F))),
                onTap: chat.peerId == null ? () => showComingSoon(context, 'Block') : () => confirmBlock(context, chat),
              ),
              if (chat.peerId != null)
                ListTile(
                  leading: const Icon(Icons.thumb_down_alt_outlined, color: Color(0xFFE5392F)),
                  title: Text('Report ${chat.name}', style: const TextStyle(color: Color(0xFFE5392F))),
                  onTap: () => showReportDialog(context, chat),
                ),
              ListTile(
                leading: const Icon(Icons.delete_sweep_outlined, color: Color(0xFFE5392F)),
                title: const Text('Clear chat', style: TextStyle(color: Color(0xFFE5392F))),
                onTap: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (d) => AlertDialog(
                      title: const Text('Clear this chat?'),
                      content: const Text('All messages in this chat will be deleted from this phone.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                        TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Clear chat')),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  s.toggle(() => chat.messages.clear());
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ]),
            const SizedBox(height: 30),
          ],
        ),
      );
        });
      },
    );
  }
}

/// Cover on top, the round photo half over it, name below.
class CoverHero extends StatelessWidget {
  final Chat chat;
  /// Null: their photo, out of focus, is behind it.
  final String? cover;
  final StatusItem? story;
  final ScrollController scroll;
  const CoverHero({super.key, required this.chat, required this.cover, this.story, required this.scroll});

  /// The photo or the story: with both, they choose.
  Future<void> _open(BuildContext context) async {
    void photo() => PhotoViewerScreen.open(context, chat.photo, chat.name);
    if (story == null) return chat.photo == null ? null : photo();
    final what = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (chat.photo != null) ListTile(leading: const Icon(Icons.account_circle_outlined), title: const Text('View profile picture'), onTap: () => Navigator.pop(s, 'photo')),
          ListTile(leading: const Icon(Icons.donut_large_rounded), title: const Text('View story'), onTap: () => Navigator.pop(s, 'story')),
          const SizedBox(height: 10),
        ]),
      ),
    );
    if (!context.mounted) return;
    if (what == 'photo') photo();
    // Asked again: it may have ended while the choice was open.
    final now = statusOf(chat.peerId);
    if (what == 'story' && now != null) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StatusViewer(item: now)));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Column(children: [
      SizedBox(
        height: 366,
        child: Stack(children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 290,
            child: GestureDetector(
              onTap: cover == null ? null : () => PhotoViewerScreen.open(context, cover, chat.name),
              child: MeltingPhoto(c: scroll, over: 235, lag: 0.45, image: cover == null ? null : FileImage(File(cover!)), child: Stack(fit: StackFit.expand, children: [
                if (cover == null) PersonBackdrop(photo: chat.photo, colorIndex: chat.colorIndex, initials: '', blurred: true) else Image.file(File(cover!), fit: BoxFit.cover, cacheWidth: 1080, errorBuilder: (_, __, ___) => ColoredBox(color: bc.raised)),
                const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x80000000), Color(0x00000000)], stops: [0, 0.45]))),
              ])),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Center(
              child: GestureDetector(
                onTap: chat.photo == null && story == null ? null : () => _open(context),
                child: SoftAway(c: scroll, from: 90, to: 290, scaleTo: 0.68, child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: bc.bg, shape: BoxShape.circle),
                  child: Semantics(
                    button: true,
                    label: story == null ? 'Profile picture' : 'Profile picture, has a story',
                    child: story == null ? Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 132) : statusRing(story!, Avatar(initials: chat.initials, colorIndex: chat.colorIndex, photo: chat.photo, size: 126)),
                  ),
                )),
              ),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
        child: Column(children: [
          Text(chat.name,
              textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 35, height: 1.1, letterSpacing: -1.5, fontWeight: FontWeight.w600, color: bc.text)),
          if ((chat.phone ?? '').isNotEmpty || chat.username.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 5), child: Text((chat.phone ?? '').isNotEmpty ? ContactBook.pretty(chat.phone!) : '@${chat.username}', style: TextStyle(fontSize: 15.5, color: bc.muted))),
          if (chat.about.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(chat.about, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, height: 1.3, color: bc.muted)),
            ),
        ]),
      ),
    ]);
  }
}

class _Card extends StatelessWidget {
  final List<Widget> children;
  const _Card({required this.children});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          color: context.bc.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: context.bc.line, width: 0.8)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      );
}
