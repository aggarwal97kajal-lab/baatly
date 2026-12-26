import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'common.dart';

/// 0..1 with soft ends.
double ease01(double x) {
  final t = x.clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Gives a page its scroll controller. It always starts at the top, so what fades
/// with the scroll starts clear too.
class WithScroll extends StatefulWidget {
  final Widget Function(BuildContext context, ScrollController c) builder;
  const WithScroll({super.key, required this.builder});
  @override
  State<WithScroll> createState() => _WithScrollState();
}

class _WithScrollState extends State<WithScroll> {
  final _c = ScrollController(keepScrollOffset: false);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _c);
}

/// Rebuilds with how far the page is scrolled (never below 0).
class OnScroll extends StatelessWidget {
  final ScrollController c;
  final Widget? child;
  final Widget Function(BuildContext context, double offset, Widget? child) builder;
  const OnScroll({super.key, required this.c, required this.builder, this.child});
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: c,
        child: child,
        builder: (context, child) => builder(context, c.hasClients && c.offset > 0 ? c.offset : 0, child),
      );
}

/// A small thing (round photo, a name) that goes out of focus and away between [from] and [to].
class SoftAway extends StatelessWidget {
  final ScrollController c;
  final double from, to, sigma, scaleTo;
  final Widget child;
  const SoftAway({super.key, required this.c, required this.from, required this.to, required this.child, this.sigma = 12, this.scaleTo = 1});
  @override
  Widget build(BuildContext context) => OnScroll(
        c: c,
        child: child,
        builder: (context, s, child) {
          final p = ((s - from) / (to - from)).clamp(0.0, 1.0);
          final b = sigma * p * p;
          // The same widgets at every step: a photo is never loaded again half-way.
          return IgnorePointer(
            ignoring: p > 0.8,
            child: Transform.scale(
              scale: 1 + (scaleTo - 1) * p,
              child: Opacity(
                opacity: 1 - ease01((p - 0.3) / 0.7),
                child: ImageFiltered(enabled: b > 0.2, imageFilter: ui.ImageFilter.blur(sigmaX: b, sigmaY: b, tileMode: TileMode.decal), child: child),
              ),
            ),
          );
        },
      );
}

/// A large photo that goes out of focus and melts into the page while it scrolls away.
/// The blur is made once, from a small copy, so scrolling stays smooth on any phone.
class MeltingPhoto extends StatefulWidget {
  final ScrollController c;
  /// Scrolled this far, it is gone.
  final double over;
  /// How much slower than the page it moves, 0..1.
  final double lag;
  final ImageProvider? image;
  final Alignment alignment;
  /// The photo as it normally looks, with its shading.
  final Widget child;
  const MeltingPhoto({super.key, required this.c, required this.over, required this.image, required this.child, this.lag = 0, this.alignment = Alignment.center});
  @override
  State<MeltingPhoto> createState() => _MeltingPhotoState();
}

class _MeltingPhotoState extends State<MeltingPhoto> {
  ImageStream? _stream;
  late final _listener = ImageStreamListener(_got, onError: (_, __) {});
  ui.Image? _light, _heavy;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(MeltingPhoto old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _load();
  }

  void _load() {
    final i = widget.image;
    final s = i == null ? null : ResizeImage(i, width: 180, policy: ResizeImagePolicy.fit).resolve(createLocalImageConfiguration(context));
    if (s?.key != null && s?.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = s?..addListener(_listener);
    if (s == null) _set(null, null);
  }

  Future<void> _got(ImageInfo info, bool _) async {
    final src = info.image;
    try {
      final a = await _blur(src, 2.4), b = await _blur(src, 8);
      if (mounted) {
        _set(a, b);
      } else {
        a.dispose();
        b.dispose();
      }
    } catch (_) {
      // No blur then; it still fades.
    } finally {
      info.dispose();
    }
  }

  static Future<ui.Image> _blur(ui.Image src, double sigma) async {
    final r = ui.PictureRecorder();
    Canvas(r).drawImage(src, Offset.zero, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
    final p = r.endRecording();
    try {
      return await p.toImage(src.width, src.height);
    } finally {
      p.dispose();
    }
  }

  void _set(ui.Image? a, ui.Image? b) {
    final (oa, ob) = (_light, _heavy);
    setState(() {
      _light = a;
      _heavy = b;
    });
    // After this frame nothing draws the old ones.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      oa?.dispose();
      ob?.dispose();
    });
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _light?.dispose();
    _heavy?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = context.bc.bg;
    Widget layer(ui.Image? i, double o) => i == null || o <= 0
        ? const SizedBox.shrink()
        : RawImage(image: i, fit: BoxFit.cover, alignment: widget.alignment, opacity: AlwaysStoppedAnimation(o), filterQuality: FilterQuality.medium);
    return OnScroll(
      c: widget.c,
      child: widget.child,
      builder: (context, s, child) {
        final p = (s / widget.over).clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(0, s * widget.lag),
          // Gone means gone: no hair-thin edge left over.
          child: Opacity(
            opacity: p < 1 ? 1 : 0,
            child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
              Transform.scale(
                scale: 1 + 0.14 * p,
                child: Stack(fit: StackFit.expand, children: [
                  child!,
                  layer(_light, ease01(p / 0.3)),
                  layer(_heavy, ease01((p - 0.22) / 0.4)),
                ]),
              ),
              // Fading into the page's own colour costs less than making it see-through.
              if (p > 0) IgnorePointer(child: ColoredBox(color: bg.withOpacity(ease01((p - 0.35) / 0.65)))),
            ]),
          )),
        );
      },
    );
  }
}

/// A round button that belongs on the photo first and on the page later. [d]: 0 photo, 1 page.
class FadingChrome extends StatelessWidget {
  final IconData icon;
  final double d;
  const FadingChrome({super.key, required this.icon, required this.d});
  @override
  Widget build(BuildContext context) => Stack(children: [
        Opacity(opacity: 1 - d, child: RoundIconChrome(icon: icon, onPhoto: true)),
        Opacity(opacity: d, child: RoundIconChrome(icon: icon)),
      ]);
}

/// Clock and battery: white over the photo, readable on the page after it.
SystemUiOverlayStyle barsFor(BuildContext context, double d) => (d < 0.5 || context.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent);

/// The page's colour behind the clock and the small title, open at the bottom.
class TopFade extends StatelessWidget {
  const TopFade({super.key});
  @override
  Widget build(BuildContext context) {
    final bg = context.bc.bg;
    return DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [bg, bg, bg.withOpacity(0)], stops: const [0, 0.86, 1])));
  }
}
