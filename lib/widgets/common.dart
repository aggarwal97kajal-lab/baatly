import '../data/messenger.dart';
import 'dart:io';

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../data/app_state.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// The two ends of the gradient behind someone's initials: rich, never loud.
(Color, Color) avatarShades(int i) => (
      Color.lerp(Mitti.avatarColors[i % Mitti.avatarColors.length], Colors.black, 0.18)!,
      Color.lerp(Mitti.avatarDeep[i % Mitti.avatarDeep.length], Colors.black, 0.5)!,
    );

class Avatar extends StatelessWidget {
  final String initials;
  final int colorIndex;
  final double size;
  final bool online;
  /// Profile photo file; falls back to initials.
  final String? photo;
  const Avatar({super.key, required this.initials, required this.colorIndex, this.size = 50, this.online = false, this.photo});

  @override
  Widget build(BuildContext context) {
    final (c, deep) = avatarShades(colorIndex);
    // Material ancestor so the Hero flight never renders debug text styling.
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (photo != null)
            ClipOval(
              child: Image.file(
                File(photo!),
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: (size * 3).round(),
                errorBuilder: (_, __, ___) => Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c, deep])),
                  alignment: Alignment.center,
                  child: Text(initials,
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.34, fontFamily: 'Geist', decoration: TextDecoration.none)),
                ),
              ),
            )
          else
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c, deep]),
            ),
            alignment: Alignment.center,
            child: Text(
              initials,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: size * 0.36,
                fontFamily: 'Geist',
                decoration: TextDecoration.none,
              ),
            ),
          ),
          if (online)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: size * 0.28,
                height: size * 0.28,
                decoration: BoxDecoration(
                  color: const Color(0xFF3ED07C),
                  shape: BoxShape.circle,
                  border: Border.all(color: context.bc.bg, width: 2.5),
                ),
              ),
            ),
        ],
      ),
      ),
    );
  }
}

class BaatlyMark extends StatelessWidget {
  final double size;
  final bool white;
  const BaatlyMark({super.key, this.size = 32, this.white = false});

  @override
  Widget build(BuildContext context) {
    final asset = white
        ? 'assets/brand/mark_white.png'
        : (context.isDark ? 'assets/brand/mark_white.png' : 'assets/brand/mark_terracotta.png');
    return Image.asset(asset, width: size, height: size, filterQuality: FilterQuality.high);
  }
}

/// Read ticks in the chat list; bubbles use [BaatlyColors.readTick].
const kReadBlue = Color(0xFF3B9DF5);

class Ticks extends StatelessWidget {
  final MsgStatus status;
  final Color color;
  final Color readColor;
  final bool failed;
  const Ticks({super.key, required this.status, required this.color, this.readColor = kReadBlue, this.failed = false});

  @override
  Widget build(BuildContext context) {
    if (failed) return Icon(Icons.error_outline_rounded, size: 14, color: color);
    switch (status) {
      case MsgStatus.sending:
        return Icon(Icons.schedule_rounded, size: 13, color: color.withOpacity(0.8));
      case MsgStatus.sent:
        return Icon(Icons.done_rounded, size: 15, color: color.withOpacity(0.85));
      case MsgStatus.delivered:
        return Icon(Icons.done_all_rounded, size: 15, color: color.withOpacity(0.7));
      case MsgStatus.read:
        if (!AppState.instance.readReceipts) {
          return Icon(Icons.done_all_rounded, size: 15, color: color.withOpacity(0.7));
        }
        return Icon(Icons.done_all_rounded, size: 15, color: readColor);
    }
  }
}

/// The tick to show for [m]. With internet a message is on its way the moment it is written, so it has
/// its tick at once. The clock is for one that really waits: no internet, or it didn't get through.
MsgStatus tickOf(Message m) {
  if (m.status != MsgStatus.sending || m.late || m.error != null || m.media?['un'] != null) return m.status;
  final upload = m.media?['id'] == null && const {MsgKind.image, MsgKind.video, MsgKind.voice, MsgKind.doc}.contains(m.kind) && m.media?['stk'] != true;
  return !upload && Messenger.instance.live && DateTime.now().difference(m.time).inSeconds.abs() < 30 ? MsgStatus.sent : MsgStatus.sending;
}

/// Animated three-dot typing indicator.
class TypingDots extends StatefulWidget {
  final Color color;
  const TypingDots({super.key, required this.color});
  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final t = (_c.value * 3 - i).clamp(0.0, 1.0);
          final y = math.sin(t * math.pi) * -4;
          return Transform.translate(
            offset: Offset(0, y),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: widget.color.withOpacity(0.4 + 0.6 * math.sin(t * math.pi)), shape: BoxShape.circle),
            ),
          );
        }),
      ),
    );
  }
}

/// Static waveform used for voice notes.
class VoiceWave extends StatelessWidget {
  final Color color;
  final double progress;
  const VoiceWave({super.key, required this.color, this.progress = 0.35});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 26,
      child: Row(
        children: List.generate(26, (i) {
          final h = 6 + 18 * (math.sin(i * 0.9) * math.cos(i * 0.37)).abs();
          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 1.2),
            width: 3,
            height: h,
            decoration: BoxDecoration(
              color: color.withOpacity(i / 26 < progress ? 1 : 0.45),
              borderRadius: BorderRadius.circular(2),
            ),
          );
        }),
      ),
    );
  }
}

/// Chat background: Mitti dots, a doodle image, or plain.
class ChatBackground extends StatelessWidget {
  final Widget child;
  /// This chat's own wallpaper (Chat theme), if set.
  final Wallpaper? wallpaper;
  /// This chat's own gallery photo, if it has one.
  final String? photoPath;
  const ChatBackground({super.key, required this.child, this.wallpaper, this.photoPath});
  @override
  Widget build(BuildContext context) {
    final w = wallpaper ?? AppState.instance.wallpaper;
    final dark = context.isDark;
    Widget bg;
    String? asset = w.asset;
    if (dark && asset != null && w != Wallpaper.raat) asset = Wallpaper.raat.asset;
    final photo = photoPath ?? AppState.instance.customWallpaper;
    if (w == Wallpaper.custom && photo != null && File(photo).existsSync()) {
      bg = Image.file(File(photo), cacheWidth: 1080, fit: BoxFit.cover, width: double.infinity, height: double.infinity, color: dark ? Colors.black38 : null, colorBlendMode: BlendMode.darken);
    } else if (asset != null) {
      bg = Image.asset(asset, fit: BoxFit.cover, width: double.infinity, height: double.infinity);
    } else if (w == Wallpaper.mittiDots) {
      bg = CustomPaint(painter: _DotsPainter(context.primary.withOpacity(dark ? 0.10 : 0.16)), child: const SizedBox.expand());
    } else {
      bg = const SizedBox.expand();
    }
    return Container(
      color: context.bc.bg,
      child: Stack(children: [Positioned.fill(child: bg), Positioned.fill(child: child)]),
    );
  }
}

class _DotsPainter extends CustomPainter {
  final Color color;
  _DotsPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (double x = 11; x < size.width; x += 22) {
      for (double y = 11; y < size.height; y += 22) {
        canvas.drawCircle(Offset(x, y), 1.6, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotsPainter old) => old.color != color;
}

/// A tappable pill used in lists of options.
class Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  const Pill({super.key, required this.label, this.selected = false, this.onTap});
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: Mitti.fast,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? context.bc.text : context.bc.raised,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? context.bc.text : context.bc.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? context.bc.bg : context.bc.text,
          ),
        ),
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        child: Text(text,
            style: TextStyle(fontSize: 17, letterSpacing: -0.4, fontWeight: FontWeight.w600, color: context.bc.text)),
      );
}

void showComingSoon(BuildContext context, String what) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('$what — coming in a future update'),
      duration: const Duration(seconds: 2),
    ));
}


// ===================================================================== premium building blocks

/// Unread count.
class CountBadge extends StatelessWidget {
  final int n;
  final bool quiet, small;
  const CountBadge(this.n, {super.key, this.quiet = false, this.small = false});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final h = small ? 17.0 : 22.0;
    return Container(
      constraints: BoxConstraints(minWidth: h, minHeight: h),
      padding: EdgeInsets.symmetric(horizontal: small ? 5 : 6.5),
      decoration: BoxDecoration(color: quiet ? bc.raised : bc.accent, borderRadius: BorderRadius.circular(h)),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(n > 999 ? '999+' : '$n', style: TextStyle(fontSize: small ? 10.5 : 12.5, height: 1.2, color: quiet ? bc.muted : bc.onAccent, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

/// The big name at the top of a tab.
class LargeTitle extends StatelessWidget {
  final String title;
  const LargeTitle(this.title, {super.key});
  @override
  Widget build(BuildContext context) => Text(title,
      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 34, height: 1.15, fontWeight: FontWeight.w600, letterSpacing: -1.3, color: context.bc.text));
}

/// BAATLY, big, with the name of the tab under it.
class BrandTitle extends StatelessWidget {
  final String tab;
  const BrandTitle(this.tab, {super.key});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('BAATLY', maxLines: 1, style: TextStyle(fontSize: 33, height: 1.1, fontWeight: FontWeight.w600, letterSpacing: -0.8, color: bc.text)),
      ),
      const SizedBox(height: 2),
      Text(tab, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, height: 1.25, fontWeight: FontWeight.w500, letterSpacing: -0.2, color: bc.muted)),
    ]);
  }
}

/// Brand, tab name and round buttons at the top of a tab.
class TabHeader extends StatelessWidget {
  final String title;
  final List<Widget> actions;
  const TabHeader(this.title, {super.key, this.actions = const []});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
        child: Row(children: [
          Expanded(child: BrandTitle(title)),
          for (final a in actions) Padding(padding: const EdgeInsets.only(left: 8), child: a),
        ]),
      );
}

/// A round button with a soft top light. [strong] is the one main action on a screen.
class RoundIconChrome extends StatelessWidget {
  final IconData icon;
  final double size;
  final bool strong;
  /// Sits on a photo or video.
  final bool onPhoto;
  const RoundIconChrome({super.key, required this.icon, this.size = 44, this.strong = false, this.onPhoto = false});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final dark = context.isDark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: onPhoto ? const Color(0x80101012) : (strong ? context.primary : (dark ? null : bc.raised)),
        gradient: dark && !strong && !onPhoto ? bc.lit : null,
        border: strong ? null : Border.all(color: onPhoto || dark ? const Color(0x24FFFFFF) : bc.line, width: 0.8),
      ),
      child: Icon(icon, size: size * 0.5, color: onPhoto ? Colors.white : (strong ? context.onPrimary : bc.text)),
    );
  }
}

class RoundIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final bool strong, onPhoto;
  const RoundIconButton({super.key, required this.icon, this.onTap, this.tooltip, this.size = 44, this.strong = false, this.onPhoto = false});
  @override
  Widget build(BuildContext context) {
    final b = Material(
      type: MaterialType.transparency,
      child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: RoundIconChrome(icon: icon, size: size, strong: strong, onPhoto: onPhoto)),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

/// Someone's photo as the whole background. Without a photo: their own colours,
/// so the screen never looks unfinished.
class PersonBackdrop extends StatelessWidget {
  final String? photo;
  final int colorIndex;
  final String initials;
  /// Blurred, for sitting behind other things.
  final bool blurred;
  const PersonBackdrop({super.key, required this.photo, required this.colorIndex, required this.initials, this.blurred = false});
  @override
  Widget build(BuildContext context) {
    final (c, deep) = avatarShades(colorIndex);
    final plain = DecoratedBox(
      decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(-0.35, -0.75), radius: 1.5, colors: [c, deep, Colors.black], stops: const [0, 0.5, 1])),
      child: blurred
          ? const SizedBox.expand()
          : Center(child: Text(initials, style: TextStyle(fontSize: 120, height: 1, fontWeight: FontWeight.w600, letterSpacing: -6, color: Colors.white.withOpacity(0.92)))),
    );
    if (photo == null) return plain;
    if (!blurred) return Image.file(File(photo!), fit: BoxFit.cover, alignment: const Alignment(0, -0.4), filterQuality: FilterQuality.high, errorBuilder: (_, __, ___) => plain);
    // Decoded tiny, so the blur costs next to nothing.
    return Stack(fit: StackFit.expand, children: [
      ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.clamp),
        child: Image.file(File(photo!), fit: BoxFit.cover, cacheWidth: 90, errorBuilder: (_, __, ___) => plain),
      ),
      const ColoredBox(color: Color(0x73000000)),
    ]);
  }
}

/// Grouped settings card (rounded, hairline border).
class GroupCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsets margin;
  const GroupCard({super.key, required this.children, this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 14)});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final out = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) out.add(Divider(height: 1, indent: 54, color: bc.line));
      out.add(children[i]);
    }
    return Container(
      margin: margin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(26), border: Border.all(color: bc.line, width: 0.8)),
      child: Material(type: MaterialType.transparency, child: Column(mainAxisSize: MainAxisSize.min, children: out)),
    );
  }
}

/// The icon at the start of a settings row.
class IconTile extends StatelessWidget {
  final IconData icon;
  const IconTile({super.key, required this.icon});
  @override
  Widget build(BuildContext context) => SizedBox(width: 26, child: Icon(icon, color: context.bc.text, size: 23));
}
