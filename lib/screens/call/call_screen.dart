import 'dart:async';
import 'call_about_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:share_plus/share_plus.dart';

import '../../config.dart';
import '../../data/app_state.dart';
import '../../data/calls.dart';
import '../../data/messenger.dart';
import '../../nav.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../chat/chat_screen.dart';
import 'add_to_call.dart';
import 'reactions.dart';

/// Full-screen voice / video call, laid out like WhatsApp.
class CallScreen extends StatefulWidget {
  final CallSession session;
  const CallScreen({super.key, required this.session});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  bool _controls = true;
  /// The row of emoji is open.
  bool _bar = false;
  Offset? _selfPos;
  bool _swap = false;
  bool _encNote = true;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _encNote = false);
    });
  }

  CallSession get s => widget.session;
  CallService get cs => CallService.instance;

  String get _status {
    if (s.state == CallState.calling && _encNote) return 'End-to-end encrypted';
    return s.stateText;
  }

  Future<void> _share() async {
    final me = Messenger.instance.myId;
    if (me == null) return;
    final link = '$kApiBase/c/$me${s.video ? '?v=1' : ''}';
    await SharePlus.instance.share(ShareParams(text: 'Join my BAATLY ${s.video ? 'video' : 'voice'} call: $link'));
  }

  Future<void> _message() async {
    final chat = await Messenger.instance.chatForUser(s.peerId);
    if (chat == null) return;
    cs.minimise();
    AppState.instance.openChat(chat);
    navigatorKey.currentState?.push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
  }

  Future<void> _more() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF241C18),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          if (s.state == CallState.connected) _sheetItem(sh, Icons.add_reaction_outlined, 'React', () => setState(() => _bar = true)),
          if (s.video && s.local?.getVideoTracks().isNotEmpty == true)
            _sheetItem(sh, Icons.cameraswitch_rounded, 'Flip camera', cs.switchCamera),
          _sheetItem(sh, s.speaker ? Icons.phone_in_talk_rounded : Icons.volume_up_rounded, s.speaker ? 'Use phone earpiece' : 'Use speaker',
              () => cs.speaker(s, !s.speaker)),
          if (s.state == CallState.connected)
            _sheetItem(sh, s.sharing ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded, s.sharing ? 'Stop sharing screen' : 'Share screen', () async {
              if (s.sharing) {
                await cs.stopScreenShare();
                return;
              }
              final ok = await cs.startScreenShare();
              if (!ok && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't start screen sharing")));
              }
            }),
          _sheetItem(sh, Icons.chat_bubble_outline_rounded, 'Message', _message),
          _sheetItem(sh, Icons.link_rounded, 'Share call link', _share),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Widget _sheetItem(BuildContext sh, IconData i, String t, VoidCallback f) => ListTile(
        leading: Icon(i, color: Colors.white70),
        title: Text(t, style: const TextStyle(color: Colors.white)),
        onTap: () {
          Navigator.pop(sh);
          f();
        },
      );

  Widget _round(IconData i, String? label, VoidCallback? onTap, {bool on = false, Color? bg, double size = 64}) {
    final b = Column(mainAxisSize: MainAxisSize.min, children: [
      Material(
        color: bg ?? (on ? Colors.white : Colors.white.withOpacity(0.13)),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: size, height: size, child: Icon(i, color: on && bg == null ? Colors.black : Colors.white, size: size * 0.42)),
        ),
      ),
      if (label != null) ...[
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
      ],
    ]);
    return b;
  }

  Widget _topBar({required bool overVideo}) {
    final secure = s.state == CallState.connected || _status == 'End-to-end encrypted';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        RoundIconButton(
          tooltip: 'Minimise',
          onPhoto: true,
          icon: overVideo ? Icons.close_fullscreen_rounded : Icons.expand_more_rounded,
          onTap: s.state == CallState.incoming || s.state == CallState.ended ? null : cs.minimise,
        ),
        Expanded(
          child: overVideo
              ? Column(children: [
                  Text(s.peerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 19, letterSpacing: -0.5, fontWeight: FontWeight.w600, shadows: [Shadow(blurRadius: 8, color: Colors.black54)])),
                  const SizedBox(height: 2),
                  Text(_status, style: const TextStyle(color: Colors.white, fontSize: 14, shadows: [Shadow(blurRadius: 8, color: Colors.black54)])),
                ])
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (secure) ...const [
                    Icon(Icons.lock_rounded, size: 14, color: Colors.white70),
                    SizedBox(width: 5),
                    Text('Encrypted', style: TextStyle(color: Colors.white70, fontSize: 14)),
                  ],
                ]),
        ),
        RoundIconButton(
          tooltip: 'Add person',
          onPhoto: true,
          icon: Icons.person_add_alt_1_rounded,
          onTap: s.state == CallState.connected ? () => addPersonToCall(context, s) : null,
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: s.state == CallState.ended,
      onPopInvokedWithResult: (did, _) {
        if (!did) cs.minimise();
      },
      child: ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final hasLocalVideo = s.local?.getVideoTracks().isNotEmpty == true && !s.cameraOff;
          final videoLayout = (s.video || s.remoteVideo) && s.state != CallState.incoming && s.state != CallState.ended;
          return Scaffold(
            backgroundColor: const Color(0xFF120E0C),
            body: Stack(children: [
              Positioned.fill(child: videoLayout ? _video(hasLocalVideo) : _voice()),
              Positioned.fill(child: FlyingEmoji(stream: s.reactions.stream, size: 46)),
              if (_bar && s.state == CallState.connected)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: MediaQuery.of(context).padding.bottom + (videoLayout ? 104 : 262),
                  child: Row(children: [
                    Expanded(child: ReactionBar(onPick: cs.react)),
                    IconButton(tooltip: 'Close', onPressed: () => setState(() => _bar = false), icon: const Icon(Icons.close_rounded, color: Colors.white)),
                  ]),
                ),
              if (s.sharing)
                Positioned(
                  left: 12,
                  right: 12,
                  top: MediaQuery.of(context).padding.top + 64,
                  child: Material(
                    color: const Color(0xFFE5484D),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                      child: Row(children: [
                        const Icon(Icons.screen_share_rounded, color: Colors.white, size: 20),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text("You're sharing your screen", style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFFE5484D), minimumSize: const Size(56, 32)),
                          onPressed: cs.stopScreenShare,
                          child: const Text('Stop', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ]),
                    ),
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ voice layout
  Widget _voice() {
    final incoming = s.state == CallState.incoming;
    final photo = Messenger.instance.photoOf(s.peerId);
    final color = s.peerId.length % 7;
    final initials = Messenger.initialsOf(s.peerName);
    return Stack(fit: StackFit.expand, children: [
      PersonBackdrop(photo: photo, colorIndex: color, initials: initials, blurred: true),
      SafeArea(
        child: Column(children: [
          const SizedBox(height: 10),
          _topBar(overVideo: false),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              // What it is about matters more than a big photo.
              final face = s.about != null ? (box.maxHeight * 0.26).clamp(44.0, 160.0) : (box.maxHeight * 0.48).clamp(64.0, 200.0);
              return Center(
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    DecoratedBox(
                      decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x80000000), blurRadius: 60, offset: Offset(0, 24))]),
                      child: Avatar(initials: initials, colorIndex: color, photo: photo, size: face),
                    ),
                    SizedBox(height: face * 0.16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(s.peerName,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: s.about != null && box.maxHeight < 420 ? 28 : 38, height: 1.1, letterSpacing: -1.5, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(height: 10),
                    Text(_status == 'End-to-end encrypted' ? s.stateText : _status, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 17)),
                    if (s.about != null) AboutCard(about: s.about!, incoming: !s.outgoing && s.state == CallState.incoming),
                  ]),
                ),
              );
            }),
          ),
          if (incoming && s.about != null && !s.share)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 42),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final b in [
                  _round(s.video ? Icons.videocam_rounded : Icons.call_rounded, 'Accept', cs.accept, bg: Mitti.callGreen),
                  _round(Icons.call_end_rounded, 'Call later', () => unawaited(callLater(s)), bg: Mitti.error),
                  _round(Icons.chat_bubble_rounded, 'Reply', () => unawaited(replyToCall(s))),
                  _round(Icons.event_rounded, 'Schedule', () => unawaited(scheduleCall(s))),
                ])
                  Expanded(child: Center(child: b)),
              ]),
            )
          else if (incoming)
            Padding(
              padding: const EdgeInsets.fromLTRB(40, 0, 40, 50),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _round(Icons.call_end_rounded, 'Decline', cs.decline, bg: Mitti.error, size: 72),
                _round(s.video ? Icons.videocam_rounded : Icons.call_rounded, 'Accept', cs.accept, bg: Mitti.callGreen, size: 72),
              ]),
            )
          else if (s.state != CallState.ended)
            Container(
              margin: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              padding: const EdgeInsets.fromLTRB(10, 24, 10, 20),
              decoration: BoxDecoration(
                color: const Color(0x66101012),
                borderRadius: BorderRadius.circular(38),
                border: Border.all(color: const Color(0x24FFFFFF), width: 0.8),
              ),
              child: Column(children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  _round(Icons.volume_up_rounded, 'Speaker', () => cs.speaker(s, !s.speaker), on: s.speaker),
                  _round(Icons.videocam_rounded, 'Video', cs.toggleVideo),
                  _round(s.muted ? Icons.mic_off_rounded : Icons.mic_rounded, 'Mute', cs.toggleMute, on: s.muted),
                ]),
                const SizedBox(height: 18),
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  _round(Icons.more_horiz_rounded, 'More', _more),
                  _round(Icons.chat_bubble_rounded, 'Message', _message),
                  _round(Icons.call_end_rounded, 'End', () => cs.hangUp(reason: 'Call ended'), bg: Mitti.error),
                ]),
              ]),
            )
          else
            const SizedBox(height: 150),
        ]),
      ),
    ]);
  }

  /// They left BAATLY during a video call.
  Widget _onHold() {
    final photo = Messenger.instance.photoOf(s.peerId);
    final color = s.peerId.length % 7;
    final initials = Messenger.initialsOf(s.peerName);
    return Stack(fit: StackFit.expand, children: [
      PersonBackdrop(photo: photo, colorIndex: color, initials: initials, blurred: true),
      Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(alignment: Alignment.center, children: [
            Avatar(initials: initials, colorIndex: color, photo: photo, size: 132),
            SizedBox.square(
              dimension: 132,
              child: DecoratedBox(
                // Over initials it would be a jumble: only a photo shows through.
                decoration: BoxDecoration(shape: BoxShape.circle, color: photo == null ? const Color(0xFF241C18) : const Color(0x8C000000)),
                child: const Icon(Icons.pause_rounded, color: Colors.white, size: 56),
              ),
            ),
          ]),
          const SizedBox(height: 22),
          const Text('Call on hold', style: TextStyle(color: Colors.white, fontSize: 24, letterSpacing: -0.6, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text('${s.peerName} will be back in a moment', textAlign: TextAlign.center, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 15)),
          ),
        ]),
      ),
    ]);
  }

  // ------------------------------------------------------------ video layout
  Widget _video(bool hasLocalVideo) {
    final size = MediaQuery.of(context).size;
    final pad = MediaQuery.of(context).padding;
    final away = s.peerHeld && s.state == CallState.connected;
    final showRemote = s.remoteVideo && s.state == CallState.connected && !away;
    final big = away
        ? _onHold()
        : _swap && hasLocalVideo && showRemote
        ? RTCVideoView(s.localView, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
        : showRemote
            ? RTCVideoView(s.remoteView, objectFit: s.remoteScreen ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
            : hasLocalVideo
                ? RTCVideoView(s.localView, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
                : Center(child: Avatar(initials: Messenger.initialsOf(s.peerName), colorIndex: s.peerId.length % 7, photo: Messenger.instance.photoOf(s.peerId), size: 120));
    final small = (showRemote || away) && hasLocalVideo
        ? (_swap && !away
            ? RTCVideoView(s.remoteView, objectFit: s.remoteScreen ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)
            : RTCVideoView(s.localView, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))
        : null;
    const w = 112.0, h = 158.0;
    final pos = _selfPos ?? Offset(size.width - w - 16, size.height - h - pad.bottom - 118);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _controls = !_controls),
      child: Stack(children: [
        Positioned.fill(child: ColoredBox(color: const Color(0xFF120E0C), child: big)),
        if (small != null)
          Positioned(
            left: pos.dx,
            top: pos.dy,
            width: w,
            height: h,
            child: GestureDetector(
              onTap: () => setState(() => _swap = !_swap),
              onPanUpdate: (d) => setState(() {
                final n = pos + d.delta;
                _selfPos = Offset(n.dx.clamp(8, size.width - w - 8), n.dy.clamp(pad.top + 8, size.height - h - 120));
              }),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(border: Border.all(color: Colors.white24), borderRadius: BorderRadius.circular(24)),
                  child: small,
                ),
              ),
            ),
          ),
        AnimatedOpacity(
          opacity: _controls ? 1 : 0,
          duration: Mitti.fast,
          child: IgnorePointer(
            ignoring: !_controls,
            child: Stack(children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.only(top: pad.top + 6, bottom: 18),
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xA6000000), Color(0x00000000)])),
                  child: Column(children: [
                    _topBar(overVideo: true),
                    if (s.state == CallState.connected)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 10, 16, 0),
                          child: RoundIconButton(tooltip: 'React', onPhoto: true, icon: Icons.add_reaction_outlined, onTap: () => setState(() => _bar = !_bar)),
                        ),
                      ),
                    if (hasLocalVideo)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 10, 16, 0),
                          child: RoundIconButton(tooltip: 'Flip camera', onPhoto: true, icon: Icons.cameraswitch_rounded, onTap: cs.switchCamera),
                        ),
                      ),
                  ]),
                ),
              ),
              Positioned(
                left: 18,
                right: 18,
                bottom: pad.bottom + 28,
                child: LayoutBuilder(builder: (context, box) {
                  final d = ((box.maxWidth - 32) / 5).clamp(44.0, 62.0);
                  const dark = Color(0xB33A302A);
                  final cam = !s.cameraOff && hasLocalVideo;
                  // White is on, dark is off, like the buttons in a voice call.
                  Widget b(IconData i, VoidCallback f, bool on) => _round(i, null, f, on: on, bg: on ? null : dark, size: d);
                  return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    b(Icons.more_horiz_rounded, _more, false),
                    b(Icons.volume_up_rounded, () => cs.speaker(s, !s.speaker), s.speaker),
                    b(cam ? Icons.videocam_rounded : Icons.videocam_off_rounded, cs.toggleVideo, cam),
                    b(s.muted ? Icons.mic_off_rounded : Icons.mic_rounded, cs.toggleMute, !s.muted),
                    _round(Icons.call_end_rounded, null, () => cs.hangUp(reason: 'Call ended'), bg: Mitti.error, size: d),
                  ]);
                }),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Green bar at the top of the app while a minimised call is going on.
class ActiveCallBar extends StatelessWidget {
  const ActiveCallBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CallSession?>(
      valueListenable: CallService.instance.active,
      builder: (context, s, _) {
        if (s == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: s,
          builder: (context, _) {
            if (!s.minimised || s.state == CallState.ended) return const SizedBox.shrink();
            final top = MediaQuery.of(context).padding.top;
            return Material(
              color: Mitti.callGreen,
              child: InkWell(
                onTap: CallService.instance.restore,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, top + 6, 16, 8),
                  child: Row(children: [
                    Icon(s.video ? Icons.videocam_rounded : Icons.call_rounded, color: Colors.white, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('${s.peerName} · ${s.stateText}',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5)),
                    ),
                    const Text('Tap to return', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                  ]),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Puts [ActiveCallBar] above the whole app while a call is minimised.
/// The tree shape never changes, so the app's navigator keeps its state.
class CallBarHost extends StatelessWidget {
  final Widget child;
  const CallBarHost({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CallSession?>(
      valueListenable: CallService.instance.active,
      builder: (context, s, _) => ListenableBuilder(
        listenable: s ?? CallService.instance.active,
        builder: (context, _) {
          final show = s != null && s.minimised && s.state != CallState.ended;
          return Column(children: [
            if (show) const ActiveCallBar() else const SizedBox.shrink(),
            Expanded(child: MediaQuery.removePadding(context: context, removeTop: show, child: child)),
          ]);
        },
      ),
    );
  }
}
