import '../call/voice_ui.dart';
import '../chat/group_links.dart';
import '../settings/bubbles_screen.dart';
import '../../widgets/common.dart';
import 'dart:ui' show ImageFilter;
import '../settings/you_tab.dart';
import '../../widgets/tour.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config.dart';
import '../../data/api.dart';
import '../../data/backup.dart';
import 'package:app_links/app_links.dart';
import '../../data/app_state.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../data/status_service.dart';
import '../../data/notifier.dart';
import '../../data/calls.dart';
import '../../data/group_calls.dart';
import '../chat/chat_screen.dart';
import '../chat/share_screen.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import 'calls_tab.dart';
import '../../data/birthdays.dart';
import '../../data/accounts.dart';
import '../settings/birthdays_screen.dart';
import '../settings/qr_screen.dart';
import 'chats_tab.dart';
import 'community_tab.dart';
import 'status_tab.dart';
import '../settings/chats_settings.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  final _pages = PageController();
  int _page = 0;

  void _go(int i) {
    setState(() => _tab = i);
    _pages.animateToPage(i, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    if (i == 1) StatusService.instance.refresh();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Notifier.instance.onOpenChat = _openFromNotification;
    Notifier.instance.onCallBack = _callBack;
    Notifier.instance.onOpenCall = (id) {
      Notifier.instance.pendingCall = null;
      CallService.instance.openIncoming(id);
    };
    if (kHasBackend && Api.instance.loggedIn) {
      Messenger.instance.start().then((_) async {
        // A call can't wait for anything else.
        final call = Notifier.instance.pendingCall;
        if (call != null) {
          Notifier.instance.pendingCall = null;
          unawaited(CallService.instance.openIncoming(call));
        }
        if (mounted) unawaited(listenShared(context));
        await BackupService.instance.load();
        unawaited(BackupService.instance.maybeAuto());
        _listenLinks();
        final restored = mounted ? offerRestore(context) : Future<void>.value();
        final p = Notifier.instance.pendingChat;
        if (p != null) _openFromNotification(p);
        final cb = Notifier.instance.pendingCallBack;
        if (cb != null) _callBack(cb.peer, cb.video);
        unawaited(CallService.instance.syncRecent());
      unawaited(Birthdays.instance.sync());
      unawaited(Accounts.instance.refresh());
        // One after another, so the tour never sits under another screen.
        unawaited(restored.catchError((_) {}).then((_) => _birthdays()).then((_) => Notifier.instance.askPermission()).then((_) => _bubbles()).then((_) => _tour()));
        unawaited(Accounts.instance.ensurePush());
      });
    } else {
      AppState.instance.startDemoActivity();
      _tour();
    }
  }

  /// Chat bubbles need one permission: explained and asked once.
  Future<void> _bubbles() async {
    if (mounted) await askForBubblesOnce(context);
  }

  void _tour() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showTourOnce(context);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Date of birth is required: ask once if it's missing (older accounts), then book birthday reminders.
  Future<void> _birthdays() async {
    final s = AppState.instance;
    if (s.myDob.isEmpty) {
      try {
        await Birthdays.instance.loadMine();
      } catch (_) {}
    }
    if (s.myDob.isEmpty && mounted) {
      await Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const DobRequiredScreen()));
    }
    unawaited(Birthdays.instance.sync());
  }

  Future<void> _callBack(String peer, bool video) async {
    Notifier.instance.pendingCallBack = null;
    final chat = await Messenger.instance.chatForUser(peer);
    if (chat != null) await CallService.instance.start(chat, video: video);
  }

  Future<void> _openFromNotification(String id) async {
    Notifier.instance.pendingChat = null;
    if (id.startsWith('acct:')) {
      final parts = id.split(':');
      final rest = parts.length >= 3 ? parts.sublist(2).join(':') : '';
      if (parts.length >= 2 && parts[1] != Api.instance.userId) {
        // Switch to that account; its home screen then opens this chat.
        Notifier.instance.pendingChat = rest.isEmpty ? null : rest;
        await Accounts.instance.switchTo(parts[1]);
        return;
      }
      id = rest;
    }
    if (id.isEmpty || id == 'test') return;
    if (id == 'backup') {
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChatBackupScreen())));
      return;
    }
    if (id.startsWith('story:')) {
      if (mounted && _tab != 1) _go(1);
      if (mounted) await openRepliedStatus(context, id.substring(6));
      return;
    }
    // Leave Updates (or any other tab) at once; the chat opens on top of Chats.
    if (mounted && _tab != 0) _go(0);
    Chat? chat = id.startsWith('u:') ? await Messenger.instance.chatForUser(id.substring(2)) : Messenger.instance.chatById(id);
    try {
      chat ??= await Messenger.instance.chatForUser(id);
    } catch (_) {}
    // Their first message may still be coming in: wait a moment, then make the chat.
    for (var t = 0; chat == null && t < 8; t++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      chat = Messenger.instance.chatById(id);
    }
    chat ??= await Messenger.instance.chatForUser(id);
    if (chat == null || !mounted) return;
    AppState.instance.openChat(chat);
    final c = chat;
    Navigator.of(context).popUntil((r) => r.isFirst);
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: c)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _links?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Messenger.instance.active) return;
    if (state == AppLifecycleState.paused) {
      CallService.instance.onScreen(false);
      GroupCallService.instance.onScreen(false);
      Messenger.instance.pause();
    }
    if (state == AppLifecycleState.resumed) {
      CallService.instance.onScreen(true);
      GroupCallService.instance.onScreen(true);
      Messenger.instance.resume();
      unawaited(Notifier.instance.recheckAnswer());
      unawaited(Notifier.instance.resumed());
      unawaited(BackupService.instance.maybeAuto());
      unawaited(CallService.instance.syncRecent());
    }
  }

  static const _items = [
    (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded, 'Chats'),
    (Icons.amp_stories_outlined, Icons.amp_stories_rounded, 'Stories'),
    (Icons.call_outlined, Icons.call_rounded, 'Calls'),
    (Icons.groups_outlined, Icons.groups_rounded, 'Community'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'You'),
  ];

  StreamSubscription<Uri>? _links;
  String? _lastLink;

  /// Call links: baatly://call/<user id>?v=1 → call that person.
  void _listenLinks() {
    _links ??= AppLinks().uriLinkStream.listen((u) async {
      if (u.scheme != 'baatly' || u.pathSegments.isEmpty) return;
      final key = u.toString();
      if (key == _lastLink) return;
      _lastLink = key;
      if (u.host == 'u') {
        if (mounted) openUserFromQr(context, u.pathSegments.first);
        return;
      }
      if (u.host == 'j') {
        if (mounted) unawaited(openInvite(context, u.pathSegments.first));
        return;
      }
      if (u.host != 'call') return;
      final id = u.pathSegments.first;
      if (id == Messenger.instance.myId) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This is your own call link')));
        return;
      }
      final chat = await Messenger.instance.chatForUser(id);
      if (chat == null) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't open this call link")));
        return;
      }
      CallService.instance.start(chat, video: u.queryParameters['v'] == '1');
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    const pages = [ChatsTab(), StatusTab(), CallsTab(), CommunityTab(), YouTab()];
    // Back button on any other tab goes to Chats first; on Chats it leaves the app.
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tab != 0) _go(0);
      },
      child: Scaffold(
      extendBody: true,
      body: PageView(
        controller: _pages,
        onPageChanged: (i) {
          setState(() => _tab = i);
          // Opening or leaving Updates clears its dot.
          if (i == 1 || _page == 1) StatusService.instance.noticeAll();
          _page = i;
          if (i == 1) StatusService.instance.refresh().then((_) => StatusService.instance.noticeAll());
        },
        children: pages,
      ),
      bottomNavigationBar: DecoratedBox(
        // Lists fade out behind the bar instead of being cut off by it.
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bc.bg.withOpacity(0), bc.bg], stops: const [0, 0.85])),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [ValueListenableBuilder(valueListenable: GroupCallService.instance.roomNow, builder: (_, r, __) => r == null ? const SizedBox.shrink() : const Padding(padding: EdgeInsets.only(bottom: 10), child: RoomPill())), Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(32),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Container(
                      height: 64,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: bc.glass,
                        borderRadius: BorderRadius.circular(32),
                        border: Border.all(color: context.isDark ? const Color(0x24FFFFFF) : bc.line, width: 0.8),
                      ),
                      child: Row(children: [for (var i = 0; i < _items.length; i++) Expanded(child: _navItem(context, i))]),
                    ),
                  ),
                ),
              ),
            )]),
          ),
        ),
      ),
    ),
    );
  }

  Widget _navItem(BuildContext context, int i) {
    final bc = context.bc;
    final on = i == _tab;
    final it = _items[i];
    return Semantics(
      button: true,
      selected: on,
      label: it.$3,
      child: GestureDetector(
        key: tourNav[i],
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.heavyImpact(); // Android's short, crisp click
          _go(i);
        },
        child: AnimatedContainer(
          duration: Mitti.medium,
          curve: Curves.easeOutCubic,
          alignment: Alignment.center,
          decoration: BoxDecoration(gradient: on && i != 4 ? bc.brand : null, borderRadius: BorderRadius.circular(26)),
          child: ListenableBuilder(
            listenable: AppState.instance,
            builder: (context, _) {
              final s = AppState.instance;
              if (i == 4 && s.myPhoto != null) {
                return Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? bc.text : Colors.transparent, width: 2)),
                  child: Avatar(initials: s.name.isEmpty ? 'Y' : s.name[0].toUpperCase(), colorIndex: 2, photo: s.myPhoto, size: 32),
                );
              }
              final unread = i == 0 ? s.chats.where((c) => c.unread > 0 && !c.archived).length : 0;
              return Stack(clipBehavior: Clip.none, children: [
                Icon(on ? it.$2 : it.$1, color: on && i != 4 ? bc.onBrand : bc.text, size: 24),
                if (i == 1 && !on && StatusService.instance.hasNew) Positioned(top: -2, right: -4, child: CircleAvatar(radius: 4.5, backgroundColor: bc.accent)),
                if (unread > 0 && !on) Positioned(top: -6, right: -10, child: CountBadge(unread, small: true)),
              ]);
            },
          ),
        ),
      ),
    );
  }
}
