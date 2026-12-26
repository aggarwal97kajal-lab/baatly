import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/app_state.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

class WallpaperScreen extends StatelessWidget {
  /// Set: change only this chat's wallpaper.
  final Chat? chat;
  const WallpaperScreen({super.key, this.chat});

  /// Copies a gallery photo into the app and uses it as the wallpaper.
  Future<void> _pick(BuildContext context) async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1440, imageQuality: 85);
      if (x == null) return;
      final dir = await getApplicationDocumentsDirectory();
      final file = await File(x.path).copy('${dir.path}/wallpaper_${DateTime.now().millisecondsSinceEpoch}.jpg');
      final s = AppState.instance;
      if (chat != null) {
        s.toggle(() {
          chat!.themeWallpaper = Wallpaper.custom.index;
          chat!.themePhoto = file.path;
        });
      } else {
        s.customWallpaper = file.path;
        s.setWallpaper(Wallpaper.custom);
        // Chats may still point at the old photo, so it is kept.
      }
    } catch (_) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't use that photo")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final bc = context.bc;
        return Scaffold(
          backgroundColor: bc.bg,
          appBar: AppBar(backgroundColor: bc.bg, title: const Text('Chat wallpaper')),
          body: GridView.count(
            crossAxisCount: 3,
            padding: const EdgeInsets.all(16),
            mainAxisSpacing: 14,
            crossAxisSpacing: 12,
            childAspectRatio: 0.52,
            children: [
              for (final w in Wallpaper.values)
                GestureDetector(
                  // My photo: first tap selects the saved one, tapping again changes it.
                  onTap: () {
                    if (chat == null) {
                      w == Wallpaper.custom && (s.customWallpaper == null || s.wallpaper == w) ? _pick(context) : s.setWallpaper(w);
                    } else if (w == Wallpaper.custom) {
                      _pick(context);
                    } else {
                      s.toggle(() => chat!.themeWallpaper = w.index);
                      Navigator.pop(context);
                    }
                  },
                  child: Column(children: [
                    Expanded(
                      child: AnimatedContainer(
                        duration: Mitti.fast,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: s.wallpaper == w ? context.primary : bc.line, width: s.wallpaper == w ? 3 : 1.5),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(fit: StackFit.expand, children: [
                            if (w == Wallpaper.custom && s.customWallpaper != null)
                              Image.file(File(s.customWallpaper!), cacheWidth: 400, fit: BoxFit.cover)
                            else if (w == Wallpaper.custom)
                              Container(color: bc.raised, child: Icon(Icons.add_photo_alternate_outlined, color: bc.text, size: 34))
                            else if (w.asset != null)
                              Image.asset(w.asset!, fit: BoxFit.cover)
                            else
                              Container(
                                color: bc.bg,
                                child: w == Wallpaper.mittiDots
                                    ? Center(child: Icon(Icons.more_horiz_rounded, color: bc.muted))
                                    : null,
                              ),
                            Positioned(
                              left: 8,
                              top: 30,
                              child: Container(width: 50, height: 14, decoration: BoxDecoration(color: w == Wallpaper.raat ? Mitti.nightRaised : (w.asset == null ? bc.inBubble : Colors.white), borderRadius: BorderRadius.circular(7))),
                            ),
                            Positioned(
                              right: 8,
                              top: 52,
                              child: Container(width: 50, height: 14, decoration: BoxDecoration(color: w.asset == null ? bc.outBubble : (w == Wallpaper.raat ? Colors.white : Colors.black), borderRadius: BorderRadius.circular(7))),
                            ),
                            if (s.wallpaper == w)
                              Positioned(
                                right: 6,
                                top: 6,
                                child: CircleAvatar(radius: 11, backgroundColor: bc.accent, child: Icon(Icons.check_rounded, size: 15, color: bc.onAccent)),
                              ),
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(w.label, style: TextStyle(fontSize: 12.5, fontWeight: s.wallpaper == w ? FontWeight.w700 : FontWeight.w500, color: bc.text)),
                  ]),
                ),
            ],
          ),
        );
      },
    );
  }
}
