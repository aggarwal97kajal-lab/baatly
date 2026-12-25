import '../../widgets/tour.dart';
import 'dart:async';
import 'package:flutter/material.dart';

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
import '../chat/chat_screen.dart';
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
        unawaited(restored.catchError((_) {}).then((_) => _birthdays()).then((_) => Notifier.instance.askPermission()).then((_) => _tour()));
        unawaited(Accounts.instance.ensurePush());
      });
    } else {
      AppState.instance.startDemoActivity();
      _tour();
    }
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
    if (state == AppLifecycleState.paused) Messenger.instance.pause();
    if (state == AppLifecycleState.resumed) {
      Messenger.instance.resume();
      unawaited(Notifier.instance.recheckAnswer());
      unawaited(BackupService.instance.maybeAuto());
      unawaited(CallService.instance.syncRecent());
    }
  }

  static const _items = [
    (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded, 'Chats'),
    (Icons.blur_circular_outlined, Icons.blur_circular_rounded, 'Updates'),
    (Icons.call_outlined, Icons.call_rounded, 'Calls'),
    (Icons.groups_outlined, Icons.groups_rounded, 'Community'),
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
    const pages = [ChatsTab(), StatusTab(), CallsTab(), CommunityTab()];
    // Back button on any other tab goes to Chats first; on Chats it leaves the app.
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _tab != 0) _go(0);
      },
      child: Scaffold(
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
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Container(
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: Color.alphaBlend(bc.surface.withOpacity(0.94), bc.bg),
              borderRadius: BorderRadius.circular(31),
              border: Border.all(color: bc.line),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(context.isDark ? 0.45 : 0.12), blurRadius: 24, offset: const Offset(0, 8))],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(_items.length, (i) {
                final on = i == _tab;
                final it = _items[i];
                final icon = Stack(clipBehavior: Clip.none, children: [
                  Icon(on ? it.$2 : it.$1, color: on ? Colors.white : bc.muted, size: on ? 20 : 23),
                  if (i == 1 && !on)
                    ListenableBuilder(
                      listenable: AppState.instance,
                      builder: (context, _) => StatusService.instance.hasNew
                          ? const Positioned(top: -3, right: -5, child: CircleAvatar(radius: 5, backgroundColor: Color(0xFF40D07C)))
                          : const SizedBox.shrink(),
                    ),
                  if (i == 0 && !on)
                    ListenableBuilder(
                      listenable: AppState.instance,
                      builder: (context, _) {
                        final n = AppState.instance.chats.where((c) => c.unread > 0 && !c.archived).length;
                        if (n == 0) return const SizedBox.shrink();
                        return Positioned(
                          top: -5,
                          right: -10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            constraints: const BoxConstraints(minWidth: 17),
                            decoration: BoxDecoration(gradient: bc.brand, borderRadius: BorderRadius.circular(9)),
                            child: Text('$n', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
                          ),
                        );
                      },
                    ),
                ]);
                return GestureDetector(
                  key: tourNav[i],
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _go(i),
                  child: AnimatedContainer(
                    duration: Mitti.medium,
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.symmetric(horizontal: on ? 16 : 12, vertical: 10),
                    decoration: BoxDecoration(
                      gradient: on ? bc.brand : null,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: on ? [BoxShadow(color: bc.accent.withOpacity(0.35), blurRadius: 14, offset: const Offset(0, 5))] : null,
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      icon,
                      if (on) ...[
                        const SizedBox(width: 7),
                        Text(it.$3, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                      ],
                    ]),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    ),
    );
  }
}
