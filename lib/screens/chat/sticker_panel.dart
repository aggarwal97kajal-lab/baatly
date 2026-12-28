import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/sticker_packs.dart';
import '../../data/stickers.dart';
import '../../theme/app_theme.dart';

/// Stickers under the keyboard: still ones, animated ones, and Baatu & Lyra. In each: recent, favourites, mine, then the packs.
/// Tap a pack above, or swipe.
class StickerPanel extends StatefulWidget {
  /// [pack]: the file's name in the app, if it is one of its own.
  final void Function(String path, {String? pack}) onSend;
  final VoidCallback onCreate;
  const StickerPanel({super.key, required this.onSend, required this.onCreate});
  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  static const _tab = 54.0;
  final _packs = StickerPacks.instance;
  final _strip = ScrollController();
  PageController? _pages;
  int _at = 0;
  static StickerSet _set = StickerSet.still; // where I was, until BAATLY is closed
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    StickerStore.instance.load();
    _packs.load().then((_) {
      if (!mounted) return;
      // Where people start: what they used last, or the first pack.
      _at = _packs.recents.isNotEmpty ? 0 : 3;
      setState(() => _pages = PageController(initialPage: _at));
    });
  }

  @override
  void dispose() {
    _pages?.dispose();
    _strip.dispose();
    super.dispose();
  }

  Future<void> _send(Stk s) async {
    if (_busy) return;
    _busy = true;
    try {
      final path = await _packs.fileOf(s);
      if (path == null || !mounted) return;
      widget.onSend(path, pack: s.inApp ? s.name : null);
      // Not while Recent is open: the stickers would jump under the finger.
      if (_at != 0) {
        await _packs.used(s);
      } else {
        _later = s;
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("Couldn't send this sticker. Free up some space on your phone.")));
    } finally {
      _busy = false;
    }
  }

  Stk? _later;

  void _pick(StickerSet x) {
    if (_set == x) return;
    final at = _at;
    setState(() => _set = x);
    // Recent, favourites and mine are the same everywhere.
    if (at > 2) _pages!.jumpToPage(3);
    if (_strip.hasClients) _strip.jumpTo(0);
  }

  void _show(int i) {
    if (_later != null) _packs.used(_later!);
    _later = null;
    setState(() => _at = i);
    if (!_strip.hasClients) return;
    final p = _strip.position;
    _strip.animateTo((i * _tab - p.viewportDimension / 2 + _tab / 2).clamp(0.0, p.maxScrollExtent), duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  Widget _picture(Stk s, {int size = 240}) => s.inApp
      ? Image.asset(s.asset, fit: BoxFit.contain, cacheWidth: size, semanticLabel: s.label)
      : Image.file(File(_packs.pathOf(s) ?? ''), fit: BoxFit.contain, cacheWidth: size, semanticLabel: s.label, errorBuilder: (_, __, ___) => const SizedBox());

  Future<void> _preview(Stk s) async {
    HapticFeedback.mediumImpact();
    final what = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black.withOpacity(0.55),
      transitionDuration: const Duration(milliseconds: 180),
      transitionBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutBack)), child: child)),
      pageBuilder: (d, _, __) => StatefulBuilder(builder: (d, redraw) {
        final liked = _packs.liked(s);
        return Center(
          child: Material(
            type: MaterialType.transparency,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 250, height: 250, child: _picture(s, size: 512)),
              const SizedBox(height: 22),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: context.bc.menu, borderRadius: BorderRadius.circular(30)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: liked ? 'Remove from favourites' : 'Add to favourites',
                    iconSize: 27,
                    onPressed: () {
                      _packs.like(s, !liked);
                      redraw(() {});
                    },
                    icon: Icon(liked ? Icons.star_rounded : Icons.star_outline_rounded, color: liked ? const Color(0xFFE0A02C) : context.bc.text),
                  ),
                  if (s.mine) IconButton(tooltip: 'Remove this sticker', iconSize: 25, onPressed: () => Navigator.pop(d, 'remove'), icon: Icon(Icons.delete_outline_rounded, color: context.bc.text)),
                  const SizedBox(width: 4),
                  FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(96, 46)), onPressed: () => Navigator.pop(d, 'send'), child: const Text('Send')),
                ]),
              ),
            ]),
          ),
        );
      }),
    );
    if (!mounted) return;
    if (what == 'send') await _send(s);
    if (what == 'remove') {
      final p = _packs.pathOf(s);
      if (p != null) await StickerStore.instance.remove(p);
    }
  }

  Widget _tile(Stk s) => InkWell(
        key: ValueKey(s.id),
        borderRadius: BorderRadius.circular(18),
        onTap: () => _send(s),
        onLongPress: () => _preview(s),
        child: Padding(padding: const EdgeInsets.all(6), child: _picture(s)),
      );

  Widget _page(String title, List<Stk> l, {Widget? first, String? empty}) {
    final bc = context.bc;
    return CustomScrollView(key: PageStorageKey(title), slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        sliver: SliverToBoxAdapter(child: Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: bc.muted))),
      ),
      if (l.isEmpty && first == null)
        SliverFillRemaining(hasScrollBody: false, child: Center(child: Padding(padding: const EdgeInsets.fromLTRB(36, 0, 36, 30), child: Text(empty ?? '', textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, height: 1.4, color: bc.muted)))))
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 104),
            itemCount: l.length + (first == null ? 0 : 1),
            itemBuilder: (_, i) => first != null && i == 0 ? first : _tile(l[i - (first == null ? 0 : 1)]),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return ColoredBox(
      color: bc.bg,
      child: ListenableBuilder(
        listenable: Listenable.merge([StickerStore.instance, _packs]),
        builder: (context, _) {
          if (_pages == null) return const SizedBox.expand();
          final packs = _packs.packsOf(_set), still = _set == StickerSet.still;
          final tabs = <(String, Widget)>[
            ('Recent', Icon(Icons.schedule_rounded, size: 25, color: _at == 0 ? context.primary : bc.muted)),
            ('Favourites', Icon(_at == 1 ? Icons.star_rounded : Icons.star_outline_rounded, size: 27, color: _at == 1 ? context.primary : bc.muted)),
            ('My stickers', Icon(Icons.add_photo_alternate_outlined, size: 25, color: _at == 2 ? context.primary : bc.muted)),
            for (final p in packs) (p.name, StillSticker(StickerPacks.assetOf(p.files.first), size: 38)),
            if (still) ('Emoji', const Text('😂', style: TextStyle(fontSize: 26))),
          ];
          return Column(children: [
            SizedBox(
              height: 48,
              child: Row(children: [
                const SizedBox(width: 10),
                for (final x in StickerSet.values)
                  Semantics(
                    selected: x == _set,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        backgroundColor: x == _set ? context.primary.withOpacity(0.14) : null,
                        foregroundColor: x == _set ? context.primary : bc.muted,
                        textStyle: const TextStyle(fontFamily: 'Geist', fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () => _pick(x),
                      child: Text(x.title),
                    ),
                  ),
              ]),
            ),
            SizedBox(
              height: 52,
              child: ListView.builder(
                controller: _strip,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                itemExtent: _tab,
                itemCount: tabs.length,
                itemBuilder: (_, i) => Semantics(
                  key: ValueKey('tab_${tabs[i].$1}'),
                  container: true,
                  selected: i == _at,
                  button: true,
                  label: tabs[i].$1,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(17),
                    onTap: () => _pages!.jumpToPage(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: i == _at ? bc.raised : bc.raised.withOpacity(0), borderRadius: BorderRadius.circular(17)),
                      child: ExcludeSemantics(child: tabs[i].$2),
                    ),
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: bc.line),
            Expanded(
              child: PageView.builder(
                controller: _pages,
                onPageChanged: _show,
                itemCount: tabs.length,
                itemBuilder: (_, i) => switch (i) {
                  0 => _page('Recent', _packs.recents, empty: 'Stickers you send appear here'),
                  1 => _page('Favourites', _packs.favourites, empty: 'Hold a sticker, then tap the star'),
                  2 => _page('My stickers', _packs.mine, first: _create()),
                  _ when i - 3 < packs.length => _page(packs[i - 3].name, _packs.of(packs[i - 3])),
                  _ => _page('Emoji', _packs.emoji),
                },
              ),
            ),
          ]);
        },
      ),
    );
  }

  Widget _create() {
    final bc = context.bc;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: widget.onCreate,
      child: Container(
        margin: const EdgeInsets.all(6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: bc.raised),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.add_photo_alternate_outlined, color: context.primary),
          const SizedBox(height: 4),
          Text('Create', style: TextStyle(fontSize: 13, color: bc.text)),
        ]),
      ),
    );
  }
}

/// The first picture of a sticker, also of one that moves: a row of small moving ones would be too much.
class StillSticker extends StatefulWidget {
  final String asset;
  final double size;
  const StillSticker(this.asset, {super.key, required this.size});
  static final _done = <String, ui.Image>{};
  @override
  State<StillSticker> createState() => _StillStickerState();
}

class _StillStickerState extends State<StillSticker> {
  @override
  void initState() {
    super.initState();
    if (StillSticker._done[widget.asset] == null) _load();
  }

  @override
  void didUpdateWidget(StillSticker old) {
    super.didUpdateWidget(old);
    if (StillSticker._done[widget.asset] == null) _load();
  }

  Future<void> _load() async {
    try {
      final b = await rootBundle.load(widget.asset);
      final codec = await ui.instantiateImageCodec(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes), targetWidth: 114);
      StillSticker._done[widget.asset] = (await codec.getNextFrame()).image;
      codec.dispose();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: widget.size, child: RawImage(image: StillSticker._done[widget.asset], fit: BoxFit.contain));
}
