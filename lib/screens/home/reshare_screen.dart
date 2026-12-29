import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../data/status_service.dart';
import '../../theme/palettes.dart';
import 'status_privacy_screen.dart';
import 'status_tab.dart';

/// A story I'm mentioned in, about to go into mine.
class ReshareScreen extends StatefulWidget {
  final StatusSlide slide;
  const ReshareScreen({super.key, required this.slide});
  @override
  State<ReshareScreen> createState() => _ReshareScreenState();
}

class _ReshareScreenState extends State<ReshareScreen> {
  late final _caption = TextEditingController(text: widget.slide.caption ?? '');
  bool _busy = false;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await StatusService.instance.reshare(widget.slide, caption: _caption.text.trim());
    if (!mounted) return;
    if (ok) return Navigator.pop(context, true);
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't load the video. Check your internet and try again.")));
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.slide;
    final who = switch (AppState.instance.statusAudience) { 1 => 'My contacts except…', 2 => 'Only some people', 3 => 'Close friends', _ => 'My contacts' };
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
              child: Stack(fit: StackFit.expand, children: [
                if (st.isPhoto) ...[
                  ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36, tileMode: TileMode.clamp),
                    child: Image.file(File(st.imagePath!), fit: BoxFit.cover, cacheWidth: 90),
                  ),
                  const ColoredBox(color: Color(0x59000000)),
                  Image.file(File(st.imagePath!), fit: BoxFit.contain, filterQuality: FilterQuality.high),
                  if (st.isVideo) const Center(child: Icon(Icons.play_circle_fill_rounded, size: 72, color: Colors.white70)),
                ] else
                  Container(
                    decoration: BoxDecoration(gradient: storyGradient(Color(st.bg))),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(28),
                    child: Text(st.text ?? '', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w600, letterSpacing: -1, height: 1.2)),
                  ),
                Positioned(
                  left: 14,
                  right: 14,
                  top: MediaQuery.of(context).padding.top + 10,
                  child: Row(children: [
                    IconButton.filled(
                      tooltip: 'Close',
                      style: IconButton.styleFrom(backgroundColor: const Color(0x73000000), foregroundColor: Colors.white, fixedSize: const Size(48, 48)),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                        decoration: BoxDecoration(color: const Color(0x73000000), borderRadius: BorderRadius.circular(20)),
                        child: const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.repeat_rounded, size: 18, color: Colors.white),
                          SizedBox(width: 7),
                          Flexible(child: Text('Reshared from mention', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w500))),
                        ]),
                      ),
                    ),
                  ]),
                ),
                if (st.isPhoto)
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 14,
                    child: TextField(
                      controller: _caption,
                      maxLength: 200,
                      minLines: 1,
                      maxLines: 3,
                      textCapitalization: TextCapitalization.sentences,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'Add a caption…',
                        hintStyle: const TextStyle(color: Colors.white60),
                        filled: true,
                        fillColor: const Color(0xE61D1815),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(27), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Row(children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.donut_large_rounded, size: 18, color: Colors.white),
                    backgroundColor: const Color(0xFF2A211E),
                    side: BorderSide.none,
                    label: Text('Story · $who', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StatusPrivacyScreen()));
                      if (mounted) setState(() {});
                    },
                  ),
                ),
              ),
              const SizedBox(width: 12),
              FloatingActionButton(
                heroTag: 'reshare-send',
                tooltip: 'Add to my story',
                backgroundColor: brandColor,
                foregroundColor: Colors.white,
                onPressed: _post,
                child: _busy ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)) : const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
