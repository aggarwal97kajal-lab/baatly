import '../../widgets/states.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../data/models.dart';
import '../../data/screen_share.dart';
import '../../nav.dart';

const _red = Color(0xFFE5484D);

class _Live extends StatelessWidget {
  const _Live();
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: _red, borderRadius: BorderRadius.circular(7)),
        child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
      );
}

/// "Share screen" in a chat: the warning, then Android's own question.
Future<void> shareScreenInChat(BuildContext context, Chat chat) async {
  final messenger = ScaffoldMessenger.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Share your screen?'),
      content: Text('${chat.name} will see everything on your screen, including notifications, OTPs and bank apps. No call is made and no sound is sent. It stops by itself if nobody watches for 10 minutes.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Start sharing')),
      ],
    ),
  );
  if (ok != true) return;
  final problem = await ScreenShare.instance.start(chat);
  if (problem != null) messenger.showSnackBar(SnackBar(content: Text(problem)));
}

/// The card in the chat.
class ScreenContent extends StatelessWidget {
  final Chat chat;
  final Message m;
  final Color fg;
  final Color accent;
  const ScreenContent({super.key, required this.chat, required this.m, required this.fg, required this.accent});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ScreenShare.instance,
        builder: (context, _) {
          final s = ScreenShare.instance;
          final over = m.media?['stopped'] == true;
          final secs = (m.media?['secs'] as num?)?.toInt() ?? 0;
          final watching = s.watching?.id == m.id;
          final line = over
              ? (secs > 0 ? 'Ended · ${secs < 60 ? '$secs sec' : '${(secs / 60).round()} min'}' : 'Ended')
              : m.fromMe
                  ? (s.isMine(m) && s.watched ? '${chat.name} is watching' : 'Waiting for ${chat.name}…')
                  : 'Sharing now';
          return SizedBox(
            width: chatWidth(context, 0.62),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Icon(over ? Icons.stop_screen_share_outlined : Icons.screen_share_rounded, color: accent, size: 28),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.fromMe ? 'Screen share' : "${chat.name}'s screen", maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: fg)),
                    Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: fg.withOpacity(0.75))),
                  ]),
                ),
                if (!over) const _Live(),
              ]),
              if (!over && !m.fromMe) ...[
                const SizedBox(height: 10),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
                  onPressed: () {
                    if (watching) {
                      s.setMini(false);
                    } else {
                      unawaited(s.watch(chat, m));
                    }
                    _openPage();
                  },
                  child: Text(watching ? 'Open' : 'Watch'),
                ),
              ],
              const SizedBox(height: 4),
            ]),
          );
        },
      );
}

void _openPage() => unawaited(navigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const ScreenWatchPage())));

/// Their screen, full page. Closing it with ⤡ keeps a small window.
class ScreenWatchPage extends StatelessWidget {
  const ScreenWatchPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ScreenShare.instance,
        builder: (context, _) {
          final s = ScreenShare.instance;
          final view = s.view;
          void shrink() {
            if (s.connected) {
              s.setMini(true);
            } else {
              unawaited(s.leave());
            }
          }

          return PopScope(
            onPopInvokedWithResult: (popped, _) {
              if (popped && s.watching != null && !s.mini) shrink();
            },
            child: Scaffold(
              backgroundColor: Colors.black,
              appBar: AppBar(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                leading: IconButton(tooltip: 'Small window', icon: const Icon(Icons.close_fullscreen_rounded), onPressed: () => Navigator.maybePop(context)),
                title: Row(children: [
                  Flexible(child: Text("${s.watchingName}'s screen", overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
                  const SizedBox(width: 10),
                  if (s.connected) const _Live(),
                ]),
                actions: [
                  IconButton(
                    tooltip: 'Stop watching',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () {
                      unawaited(s.leave());
                      Navigator.pop(context);
                    },
                  ),
                ],
              ),
              body: SafeArea(
                child: s.problem.isNotEmpty || s.watching == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.stop_screen_share_outlined, size: 48, color: Colors.white54),
                            const SizedBox(height: 14),
                            Text(s.problem.isEmpty ? 'Not watching any more' : s.problem, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
                            const SizedBox(height: 18),
                            OutlinedButton(
                              onPressed: () {
                                unawaited(s.leave());
                                Navigator.pop(context);
                              },
                              child: const Text('Back to chat'),
                            ),
                          ]),
                        ),
                      )
                    : !s.connected || view == null
                        ? const Center(
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              CircularProgressIndicator(),
                              SizedBox(height: 16),
                              Text('Connecting…', style: TextStyle(color: Colors.white70)),
                            ]),
                          )
                        : InteractiveViewer(
                            maxScale: 5,
                            child: SizedBox.expand(child: RTCVideoView(view, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain)),
                          ),
              ),
            ),
          );
        },
      );
}

/// Around the whole app: the "Sharing your screen" bar and the small window.
class ScreenShareHost extends StatefulWidget {
  final Widget child;
  const ScreenShareHost({super.key, required this.child});
  @override
  State<ScreenShareHost> createState() => _ScreenShareHostState();
}

class _ScreenShareHostState extends State<ScreenShareHost> {
  Offset _at = const Offset(double.infinity, 220); // starts on the right

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ScreenShare.instance,
        builder: (context, _) {
          final s = ScreenShare.instance;
          final bar = s.sharing;
          final view = s.view;
          return Column(children: [
            if (bar) _bar(context, s) else const SizedBox.shrink(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: bar,
                child: Stack(children: [
                  Positioned.fill(child: widget.child),
                  if (s.mini && s.connected && view != null) _window(context, s, view),
                ]),
              ),
            ),
          ]);
        },
      );

  Widget _bar(BuildContext context, ScreenShare s) => Material(
        color: const Color(0xFF3A1F1C),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
            child: Row(children: [
              const Icon(Icons.screen_share_rounded, color: Color(0xFFFF8A80), size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Sharing your screen', style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  Text(s.watched ? '${s.sharingWith} is watching' : 'Waiting for ${s.sharingWith}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFD8C3B8), fontSize: 12)),
                ]),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _red, foregroundColor: Colors.white, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 18)),
                onPressed: () => unawaited(s.stop()),
                child: const Text('Stop'),
              ),
            ]),
          ),
        ),
      );

  Widget _window(BuildContext context, ScreenShare s, RTCVideoRenderer view) {
    const w = 132.0, h = 250.0;
    final size = MediaQuery.of(context).size;
    final x = _at.dx.clamp(8.0, size.width - w - 8), y = _at.dy.clamp(60.0, size.height - h - 90);
    return Positioned(
      left: x,
      top: y,
      width: w,
      height: h,
      child: GestureDetector(
        onPanUpdate: (d) => setState(() => _at = Offset(x + d.delta.dx, y + d.delta.dy)),
        onTap: () {
          s.setMini(false);
          _openPage();
        },
        child: Material(
          color: Colors.black,
          elevation: 10,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            Positioned.fill(child: RTCVideoView(view, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain)),
            const Positioned(left: 7, top: 7, child: _Live()),
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => unawaited(s.leave()),
                child: const Padding(padding: EdgeInsets.all(8), child: CircleAvatar(radius: 12, backgroundColor: Colors.black54, child: Icon(Icons.close_rounded, size: 16, color: Colors.white))),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
