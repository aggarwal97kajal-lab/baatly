import 'dart:math';

import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../data/calls.dart';
import '../../data/group_calls.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../data/voice_rooms.dart';
import '../../nav.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../chat/chat_screen.dart';

/// Bars that go up and down like a voice.
class VoiceBars extends StatefulWidget {
  final int count;
  final double height;
  final Color color;
  final bool still;
  const VoiceBars({super.key, this.count = 3, this.height = 12, this.color = Colors.white, this.still = false});
  @override
  State<VoiceBars> createState() => _VoiceBarsState();
}

class _VoiceBarsState extends State<VoiceBars> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  void _run() => widget.still || MediaQuery.of(context).disableAnimations ? _c.stop() : (_c.isAnimating ? null : _c.repeat());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(VoiceBars old) {
    super.didUpdateWidget(old);
    _run();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(size: Size(widget.count * 4.5 - 1.5, widget.height), painter: _Bars(_c, widget.count, widget.color, widget.still)),
      );
}

class _Bars extends CustomPainter {
  final Animation<double> t;
  final int n;
  final Color color;
  final bool still;
  _Bars(this.t, this.n, this.color, this.still) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      final k = still ? 0.0 : sin((t.value * 2 + i * 0.29) * pi).abs();
      final h = size.height * (0.3 + 0.7 * k);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i * 4.5, (size.height - h) / 2, 3, h), const Radius.circular(1.5)), p);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.color != color || old.still != still || old.n != n;
}

/// On a photo in the chat list: people are talking in there now.
class VoiceBadge extends StatelessWidget {
  final Widget child;
  final bool on;
  const VoiceBadge({super.key, required this.child, required this.on});

  @override
  Widget build(BuildContext context) {
    if (!on) return child;
    return Stack(clipBehavior: Clip.none, children: [
      child,
      Positioned(
        right: -4,
        bottom: -3,
        child: Semantics(
          label: 'Voice chat is on',
          child: Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: context.primary, border: Border.all(color: context.bc.bg, width: 2.5)),
            child: VoiceBars(height: 11, color: context.onPrimary),
          ),
        ),
      ),
    ]);
  }
}

String _whoSpeaks(Chat? chat, GroupCallSession s) {
  if (s.state == GroupCallState.joining) return 'Connecting…';
  final others = [for (final u in s.speaking) if (u != 'me') u];
  String name(String u) => (chat == null ? Messenger.instance.nameFor(u) : Messenger.instance.nameIn(chat, u)).split(' ').first;
  if (others.isNotEmpty) return others.length == 1 ? '${name(others.first)} is speaking' : '${others.length} people are speaking';
  if (s.muted) return 'Your mic is off';
  if (s.speaking.contains('me')) return 'You are speaking';
  if (s.peers.isEmpty) return 'Waiting for others';
  if (!s.peers.values.any((p) => p.connected)) return 'Connecting…';
  return s.peers.length == 1 ? '${name(s.peers.keys.first)} is here' : '${s.peers.length + 1} people';
}

class _Round extends StatelessWidget {
  final IconData icon;
  final String tip;
  final Color bg, fg;
  final VoidCallback onTap;
  const _Round(this.icon, this.tip, this.bg, this.fg, this.onTap);

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 21, color: fg))),
        ),
      );
}

const _red = Color(0xFFC63D2F);

/// On top of a chat that has a voice chat open: who is in it, and Join. Once in: mic and leave.
class VoiceBar extends StatelessWidget {
  final Chat chat;
  const VoiceBar({super.key, required this.chat});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([AppState.instance, GroupCallService.instance.roomNow]),
        builder: (context, _) {
          final r = GroupCallService.instance.room;
          final mine = r != null && r.chatKey == VoiceRooms.keyOf(chat) ? r : null;
          final people = VoiceRooms.instance.inside(chat);
          final show = mine != null || people.isNotEmpty;
          return AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !show ? const SizedBox(width: double.infinity) : (mine == null ? _bar(context, null, people) : ListenableBuilder(listenable: mine, builder: (context, _) => _bar(context, mine, people))),
          );
        },
      );

  Widget _bar(BuildContext context, GroupCallSession? s, List<String> people) {
    final bc = context.bc;
    final me = Messenger.instance.myId;
    // Me first, once I'm in.
    final faces = [if (s != null) 'me', if (s != null) ...s.peers.keys else for (final p in people) if (p != me) p];
    Widget face(String u) {
      final two = u != 'me' && !chat.isRealGroup;
      final name = u == 'me' ? AppState.instance.name : two ? chat.name : Messenger.instance.nameIn(chat, u);
      return Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(shape: BoxShape.circle, color: s?.speaking.contains(u) == true ? context.primary : bc.surface),
        child: Avatar(initials: Messenger.initialsOf(name), colorIndex: two ? chat.colorIndex : u.codeUnits.fold<int>(0, (a, b) => a + b) % 7, photo: u == 'me' ? AppState.instance.myPhoto : (chat.isRealGroup ? Messenger.instance.photoIn(chat, u) : chat.photo), size: 34),
      );
    }

    final wide = MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1);
    final shown = faces.take(wide < 350 ? 2 : wide < 385 || s == null ? 3 : 4).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 7, 8, 7),
        decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(26)),
        child: Row(children: [
          SizedBox(
            width: 38 + 28.0 * (max(1, shown.length) - 1),
            height: 38,
            child: Stack(children: [for (var i = shown.length - 1; i >= 0; i--) Positioned(left: i * 28.0, child: face(shown[i]))]),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s == null ? 'Voice chat' : "You're in", maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: bc.text)),
              Text(
                s != null
                    ? _whoSpeaks(chat, s)
                    : !chat.isRealGroup
                        ? '${chat.name.split(' ').first} is here'
                        : people.length == 1
                            ? '1 person'
                            : '${people.length} people',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, color: bc.muted),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          if (s == null)
            FilledButton(
              // The app's theme makes these full width, which a Row can't lay out.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 20)),
              onPressed: () => GroupCallService.instance.joinRoom(chat),
              child: const Text('Join'),
            )
          else ...[
            _Round(s.muted ? Icons.mic_off_rounded : Icons.mic_rounded, s.muted ? 'Turn mic on' : 'Turn mic off', s.muted ? bc.raised : context.primary, s.muted ? bc.text : context.onPrimary, GroupCallService.instance.muteRoom),
            const SizedBox(width: 7),
            _Round(Icons.call_end_rounded, 'Leave', _red, Colors.white, () => GroupCallService.instance.leaveRoom()),
          ],
        ]),
      ),
    );
  }
}

/// Call button in a group: ring everyone, or just open a voice chat.
Future<void> talkSheet(BuildContext context, Chat chat) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        final bc = sheet.bc;
        Widget row(IconData i, Color c, String t, String sub, VoidCallback go) => ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              leading: CircleAvatar(radius: 23, backgroundColor: c, child: Icon(i, color: Colors.white, size: 23)),
              title: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(sub, style: TextStyle(color: bc.muted)),
              onTap: () {
                Navigator.pop(sheet);
                go();
              },
            );
        final open = VoiceRooms.instance.inside(chat).isNotEmpty;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                child: Text('Talk with ${chat.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: bc.text)),
              ),
              Material(
                color: bc.surface,
                borderRadius: BorderRadius.circular(26),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  row(Icons.call_rounded, const Color(0xFF2E7D55), 'Voice call', "Rings everyone's phone", () => GroupCallService.instance.start(chat, video: false)),
                  row(Icons.videocam_rounded, const Color(0xFF2F6F8F), 'Video call', "Rings everyone's phone", () => GroupCallService.instance.start(chat, video: true)),
                  row(Icons.graphic_eq_rounded, sheet.primary, 'Voice chat', open ? 'Join the one that is open' : 'No ringing. Join when you want', () => GroupCallService.instance.joinRoom(chat)),
                ]),
              ),
            ]),
          ),
        );
      },
    );

/// While I'm in a voice chat and somewhere else in the app: who speaks, mic, leave. Tap: back to the chat.
class RoomPill extends StatelessWidget {
  const RoomPill({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<GroupCallSession?>(
        valueListenable: GroupCallService.instance.roomNow,
        builder: (context, s, _) => s == null
            ? const SizedBox.shrink()
            : ListenableBuilder(
                listenable: s,
                builder: (context, _) {
                  final chat = Messenger.instance.chatById(s.chatKey);
                  return Material(
                    color: context.isDark ? context.bc.raised : const Color(0xFF2A211C),
                    borderRadius: BorderRadius.circular(29),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: chat == null
                          ? null
                          : () {
                              AppState.instance.openChat(chat);
                              navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
                            },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 7, 7, 7),
                        child: Row(children: [
                          VoiceBars(count: 5, height: 20, color: const Color(0xFFFFB59A), still: s.speaking.isEmpty),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s.groupName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                              Text(_whoSpeaks(chat, s), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                            ]),
                          ),
                          const SizedBox(width: 8),
                          _Round(s.muted ? Icons.mic_off_rounded : Icons.mic_rounded, s.muted ? 'Turn mic on' : 'Turn mic off', Colors.white24, Colors.white, GroupCallService.instance.muteRoom),
                          const SizedBox(width: 7),
                          _Round(Icons.call_end_rounded, 'Leave', _red, Colors.white, () => GroupCallService.instance.leaveRoom()),
                        ]),
                      ),
                    ),
                  );
                },
              ),
      );
}

/// Knows whether a page lies over the home screen, for [RoomTop].
class RoomPlace extends NavigatorObserver {
  RoomPlace._();
  static final instance = RoomPlace._();

  int _pages = 0;
  final over = ValueNotifier<int>(0);
  bool get home => _pages <= 1;

  void _count(Route<dynamic>? r, int by) {
    if (r is! PageRoute) return;
    _pages += by;
    // After the page itself is there, and once more when the one before it is really gone.
    WidgetsBinding.instance.addPostFrameCallback((_) => over.value++);
    if (by < 0) Future<void>.delayed(const Duration(milliseconds: 450), () => over.value++);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, 1);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, -1);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _count(route, -1);
}

/// The pill on top of every page that has none of its own: not on home, not in the voice chat's own chat.
class RoomTop extends StatelessWidget {
  final Widget child;
  const RoomTop({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([GroupCallService.instance.roomNow, RoomPlace.instance.over, CallService.instance.active]),
        builder: (context, _) {
          final s = GroupCallService.instance.room;
          final here = AppState.instance.activeChatId;
          final show = s != null && !RoomPlace.instance.home && CallService.instance.current == null && (here == null || Messenger.instance.chatById(s.chatKey)?.id != here);
          return Column(children: [
            // The tree keeps its shape, so the app's navigator keeps its state.
            if (show)
              ColoredBox(color: context.bc.bg, child: Padding(padding: EdgeInsets.fromLTRB(10, MediaQuery.of(context).padding.top + 4, 10, 4), child: const RoomPill()))
            else
              const SizedBox.shrink(),
            Expanded(child: MediaQuery.removePadding(context: context, removeTop: show, child: child)),
          ]);
        },
      );
}
