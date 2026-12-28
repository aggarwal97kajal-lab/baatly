import '../../widgets/states.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/app_state.dart';
import '../../data/api.dart';
import '../../data/channels.dart';
import '../../data/media.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import '../../widgets/dust.dart';
import '../chat/links.dart';

String _when(DateTime? t) {
  if (t == null) return '';
  final now = DateTime.now();
  final d = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  if (d == today) return hhmm(t);
  if (today.difference(d).inDays == 1) return 'Yesterday';
  return '${t.day}/${t.month}/${t.year % 100}';
}

String _count(int n) => n >= 1000000 ? '${(n / 1000000).toStringAsFixed(1)}M' : n >= 1000 ? '${(n / 1000).toStringAsFixed(1)}K' : '$n';

class _ChannelAvatar extends StatelessWidget {
  final String name;
  final double size;
  const _ChannelAvatar({required this.name, this.size = 50});

  @override
  Widget build(BuildContext context) {
    final i = name.codeUnits.fold<int>(0, (a, b) => a + b) % Mitti.avatarColors.length;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: Mitti.avatarColors[i], borderRadius: BorderRadius.circular(size * 0.3)),
      alignment: Alignment.center,
      child: Text(name.isEmpty ? '#' : name.characters.first.toUpperCase(), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.4)),
    );
  }
}

/// "Channels" block under statuses in the Updates tab.
class ChannelsSection extends StatefulWidget {
  const ChannelsSection({super.key});

  @override
  State<ChannelsSection> createState() => _ChannelsSectionState();
}

class _ChannelsSectionState extends State<ChannelsSection> {
  @override
  void initState() {
    super.initState();
    unawaited(ChannelService.instance.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return ListenableBuilder(
      listenable: ChannelService.instance,
      builder: (context, _) {
        final list = ChannelService.instance.mine;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 8, 4),
            child: Row(children: [
              Expanded(child: Text('Channels', style: TextStyle(fontSize: 21, letterSpacing: -0.5, fontWeight: FontWeight.w600, color: bc.text))),
              TextButton(
                style: TextButton.styleFrom(backgroundColor: bc.raised, foregroundColor: bc.text, shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 18)),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExploreChannelsScreen())),
                child: const Text('Explore'),
              ),
              IconButton(
                tooltip: 'Create channel',
                icon: Icon(Icons.add_rounded, color: bc.text),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChannelScreen())),
              ),
            ]),
          ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 24, 8),
              child: Text('Follow channels to get updates on topics you care about.', style: TextStyle(color: bc.muted, fontSize: 13.5)),
            ),
          for (final c in list)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
              leading: _ChannelAvatar(name: c.name),
              title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
              subtitle: Text(c.lastText.isEmpty ? (c.mine ? 'Your channel · ${_count(c.followers)} followers' : '${_count(c.followers)} followers') : c.lastText.replaceAll('\n', ' '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: bc.muted)),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(_when(c.lastPost), style: TextStyle(fontSize: 12, color: ChannelService.instance.unread(c) > 0 ? context.primary : bc.muted)),
                if (ChannelService.instance.unread(c) > 0)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: context.primary, shape: BoxShape.circle),
                  ),
              ]),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChannelScreen(id: c.id, name: c.name))),
            ),
        ]);
      },
    );
  }
}

class ExploreChannelsScreen extends StatefulWidget {
  const ExploreChannelsScreen({super.key});

  @override
  State<ExploreChannelsScreen> createState() => _ExploreChannelsScreenState();
}

class _ExploreChannelsScreenState extends State<ExploreChannelsScreen> {
  List<Channel>? _list;
  Timer? _deb;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _load(next: true);
    });
  }

  final _scroll = ScrollController();
  int _page = 0, _gen = 0;
  bool _more = false, _loading = false, _failed = false;

  /// The first page, or with [next] the one after what's shown.
  Future<void> _load({bool next = false}) async {
    if (next && (_loading || !_more)) return;
    final gen = next ? _gen : ++_gen;
    _loading = true;
    try {
      final (l, more) = await ChannelService.instance.explore(_q, next ? _page + 1 : 0);
      if (!mounted || gen != _gen) return; // typed on meanwhile
      setState(() {
        _page = next ? _page + 1 : 0;
        final have = {if (next) for (final c in _list ?? <Channel>[]) c.id};
        _list = [if (next) ...?_list, ...l.where((c) => !have.contains(c.id))];
        _more = more;
        _failed = false;
      });
    } catch (_) {
      if (mounted && gen == _gen && !next) setState(() => _failed = true);
    } finally {
      if (gen == _gen) _loading = false;
    }
  }

  /// Shown as followed right away; undone if the server didn't get it.
  Future<void> _follow(Channel c) async {
    setState(() => c.following = true);
    try {
      await ChannelService.instance.follow(c.id, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => c.following = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't follow. Check your internet.")));
    }
  }

  @override
  void dispose() {
    _deb?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Explore channels'), actions: [
        TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SimilarChannelsScreen())), child: const Text('For you')),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            onChanged: (v) {
              _q = v.trim();
              _deb?.cancel();
              _deb = Timer(const Duration(milliseconds: 350), _load);
            },
            decoration: InputDecoration(
              hintText: 'Search channels',
              prefixIcon: const Icon(Icons.search_rounded),
              filled: true,
              fillColor: bc.raised,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        Expanded(
          child: _failed && (_list ?? []).isEmpty
              ? EmptyState(icon: Icons.cloud_off_rounded, title: "Couldn't load channels", hint: 'Check your internet.', action: 'Try again', onAction: _load)
              : _list == null
              ? const SkeletonList()
              : _list!.isEmpty
                  ? EmptyState(
                      icon: Icons.campaign_outlined,
                      title: _q.isEmpty ? 'No channels yet' : 'No channels found',
                      hint: _q.isEmpty ? 'Be the first: share updates with anyone who follows.' : 'Try another name.',
                      action: _q.isEmpty ? 'Create a channel' : null,
                      onAction: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NewChannelScreen())),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: _list!.length,
                      itemBuilder: (_, i) {
                        final c = _list![i];
                        return ListTile(
                          leading: _ChannelAvatar(name: c.name, size: 46),
                          title: Text(c.name, style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)),
                          subtitle: Text('${_count(c.followers)} followers${c.description.isEmpty ? '' : ' · ${c.description}'}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: bc.muted)),
                          trailing: c.following
                              ? Icon(Icons.check_circle_rounded, color: context.primary)
                              : FilledButton.tonal(
                                  style: FilledButton.styleFrom(minimumSize: const Size(80, 36)),
                                  onPressed: () => _follow(c),
                                  child: const Text('Follow'),
                                ),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChannelScreen(id: c.id, name: c.name))),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

/// What a channel is like, in one line.
String _about(Channel c) => '${c.followers == 1 ? '1 follower' : '${_count(c.followers)} followers'}${channelTopics[c.topic] == null ? (c.description.isEmpty ? '' : ' · ${c.description}') : ' · ${channelTopics[c.topic]}'}';

class _TopicChip extends StatelessWidget {
  final String name;
  final bool on;
  final VoidCallback onTap;
  const _TopicChip(this.name, {required this.on, required this.onTap});
  @override
  Widget build(BuildContext context) => ChoiceChip(
        label: Text(name),
        labelStyle: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: on ? context.bc.bg : context.bc.text),
        showCheckmark: false,
        selectedColor: context.bc.text,
        color: WidgetStatePropertyAll(on ? context.bc.text : context.bc.raised),
        side: BorderSide.none,
        shape: const StadiumBorder(),
        selected: on,
        onSelected: (_) => onTap(),
      );
}

class _FollowButton extends StatelessWidget {
  final Channel c;
  final VoidCallback onTap;
  final bool wide;
  const _FollowButton({required this.c, required this.onTap, this.wide = false});
  @override
  Widget build(BuildContext context) {
    final style = FilledButton.styleFrom(minimumSize: Size(wide ? double.infinity : 84, 40), padding: const EdgeInsets.symmetric(horizontal: 14));
    return c.following
        ? FilledButton.tonal(style: style, onPressed: null, child: const Text('Following'))
        : FilledButton(style: style, onPressed: onTap, child: const Text('Follow'));
  }
}

/// Follows at once on screen; back if the server didn't get it.
Future<void> _followNow(BuildContext context, Channel c, VoidCallback changed) async {
  final bar = ScaffoldMessenger.of(context);
  c.following = true;
  changed();
  try {
    await ChannelService.instance.follow(c.id, true);
  } catch (e) {
    c.following = false;
    changed();
    bar.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't follow. Check your internet.")));
  }
}

/// In a channel, right after following it: others like it.
class SimilarStrip extends StatefulWidget {
  final String of;
  final VoidCallback onClose;
  /// For tests: what to show, instead of asking the server.
  final List<Channel>? list;
  const SimilarStrip({super.key, required this.of, required this.onClose, this.list});
  @override
  State<SimilarStrip> createState() => _SimilarStripState();
}

class _SimilarStripState extends State<SimilarStrip> {
  late List<Channel> _list = widget.list ?? const [];

  @override
  void initState() {
    super.initState();
    if (widget.list == null) {
      ChannelService.instance.similar(of: widget.of).then((r) {
        if (mounted) setState(() => _list = r.$1);
      }, onError: (_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return AnimatedSize(
      duration: Mitti.medium,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: _list.isEmpty
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              decoration: BoxDecoration(color: bc.surface, border: Border(bottom: BorderSide(color: bc.line, width: 0.8))),
              padding: const EdgeInsets.fromLTRB(0, 6, 0, 14),
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 6, 2),
                  child: Row(children: [
                    Expanded(child: Text('Similar channels', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.3, color: bc.text))),
                    TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SimilarChannelsScreen(of: widget.of))), child: const Text('See all')),
                    IconButton(tooltip: 'Close', onPressed: widget.onClose, icon: Icon(Icons.close_rounded, size: 20, color: bc.muted)),
                  ]),
                ),
                SizedBox(
                  height: 176 + 22 * (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0, 2) * 3,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _list.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (_, i) {
                      final c = _list[i];
                      return Material(
                        color: bc.raised,
                        borderRadius: BorderRadius.circular(22),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChannelScreen(id: c.id, name: c.name))),
                          child: Container(
                            width: 148,
                            padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                            child: Column(children: [
                              _ChannelAvatar(name: c.name, size: 46),
                              const SizedBox(height: 9),
                              Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.text)),
                              Text(c.followers == 1 ? '1 follower' : '${_count(c.followers)} followers', maxLines: 1, style: TextStyle(fontSize: 13, color: bc.muted)),
                              const Spacer(),
                              _FollowButton(c: c, wide: true, onTap: () => _followNow(context, c, () => mounted ? setState(() {}) : null)),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ]),
            ),
    );
  }
}

/// Channels like the ones I follow, or like one of them.
class SimilarChannelsScreen extends StatefulWidget {
  final String? of;
  /// For tests: what to show, instead of asking the server.
  final (List<Channel>, List<String>)? start;
  const SimilarChannelsScreen({super.key, this.of, this.start});
  @override
  State<SimilarChannelsScreen> createState() => _SimilarChannelsScreenState();
}

class _SimilarChannelsScreenState extends State<SimilarChannelsScreen> {
  (List<Channel>, List<String>)? _got;
  String? _topic;
  bool _failed = false;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _got = widget.start;
      _failed = false;
    });
    if (widget.start != null) return;
    try {
      final r = await ChannelService.instance.similar(of: _topic == null ? widget.of : null, topic: _topic);
      if (mounted && gen == _gen) setState(() => _got = r);
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final got = _got;
    final why = _topic != null || got == null || got.$2.isEmpty ? null : 'Because you follow ${got.$2.join(' and ')}';
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Similar channels')),
      body: Column(children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            children: [
              for (final (id, name) in [(null, widget.of == null ? 'For you' : 'Like this one'), for (final e in channelTopics.entries) (e.key, e.value)])
                Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: _TopicChip(name, on: _topic == id, onTap: () {
                    _topic = id;
                    _load();
                  }),
                ),
            ],
          ),
        ),
        Expanded(
          child: _failed
              ? EmptyState(icon: Icons.cloud_off_rounded, title: "Couldn't load channels", hint: 'Check your internet.', action: 'Try again', onAction: _load)
              : got == null
                  ? const SkeletonList()
                  : got.$1.isEmpty
                      ? EmptyState(icon: Icons.campaign_outlined, title: 'Nothing here yet', hint: _topic == null ? 'Follow a few channels and others like them show up here.' : 'No other channels about ${channelTopics[_topic]!.toLowerCase()} yet.')
                      : ListView(padding: const EdgeInsets.fromLTRB(0, 6, 0, 24), children: [
                          if (why != null) Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), child: Text(why, style: TextStyle(fontSize: 14.5, height: 1.4, color: bc.muted))),
                          for (final c in got.$1)
                            ListTile(
                              contentPadding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
                              leading: _ChannelAvatar(name: c.name),
                              title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: bc.text)),
                              subtitle: Text(_about(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: bc.muted)),
                              trailing: _FollowButton(c: c, onTap: () => _followNow(context, c, () => mounted ? setState(() {}) : null)),
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChannelScreen(id: c.id, name: c.name))),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                            child: Text('Chosen only from the public channels you follow. Your chats are never read for this.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
                          ),
                        ]),
        ),
      ]),
    );
  }
}

class NewChannelScreen extends StatefulWidget {
  const NewChannelScreen({super.key});

  @override
  State<NewChannelScreen> createState() => _NewChannelScreenState();
}

class _NewChannelScreenState extends State<NewChannelScreen> {
  final _name = TextEditingController();
  final _desc = TextEditingController();
  String? _topic;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_name.text.trim().length < 2) return;
    setState(() => _busy = true);
    try {
      final c = await ChannelService.instance.create(_name.text.trim(), _desc.text.trim(), topic: _topic);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChannelScreen(id: c.id, name: c.name)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't create. Check your connection.")));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('New channel')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text('Anyone can find and follow your channel. Only you can post. Followers see your posts but not each other.',
            style: TextStyle(color: bc.muted, height: 1.4)),
        const SizedBox(height: 18),
        TextField(controller: _name, maxLength: 60, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Channel name')),
        TextField(controller: _desc, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'Description (optional)')),
        const SizedBox(height: 10),
        Text('What is it about?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: bc.text)),
        const SizedBox(height: 3),
        Text('Helps the right people find it (optional)', style: TextStyle(fontSize: 13.5, color: bc.muted)),
        const SizedBox(height: 10),
        Wrap(spacing: 7, runSpacing: 2, children: [
          for (final e in channelTopics.entries)
            _TopicChip(e.value, on: _topic == e.key, onTap: () => setState(() => _topic = _topic == e.key ? null : e.key)),
        ]),
        const SizedBox(height: 20),
        FilledButton(onPressed: _busy || _name.text.trim().length < 2 ? null : _create, child: Text(_busy ? 'Creating…' : 'Create channel')),
      ]),
    );
  }
}

class ChannelScreen extends StatefulWidget {
  final String id;
  final String name;
  const ChannelScreen({super.key, required this.id, required this.name});

  @override
  State<ChannelScreen> createState() => _ChannelScreenState();
}

class _ChannelScreenState extends State<ChannelScreen> {
  Channel? _ch;
  List<ChannelPost> _posts = [];
  String? _error;
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    ChannelService.instance.listen(widget.id, _load, onSent: _sent);
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _loadOlder();
    });
  }

  @override
  void dispose() {
    ChannelService.instance.unlisten(widget.id);
    _scroll.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (c, p) = await ChannelService.instance.open(widget.id);
      if (!mounted) return;
      setState(() {
        _ch = c;
        // Older pages that were already loaded stay.
        final oldest = p.isEmpty ? null : p.last.at;
        final kept = oldest == null ? <ChannelPost>[] : _posts.where((x) => x.at.isBefore(oldest)).toList();
        _posts = [...p, ...kept];
        if (kept.isEmpty) _older = p.length >= ChannelService.pageSize;
        _error = null;
      });
      unawaited(ChannelService.instance.markSeen(widget.id));
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : "Couldn't load. Pull to try again.");
    }
  }

  final _scroll = ScrollController();
  bool _older = false, _loadingOlder = false;

  Future<void> _loadOlder() async {
    if (!_older || _loadingOlder || _posts.isEmpty) return;
    _loadingOlder = true;
    try {
      final (_, p) = await ChannelService.instance.open(widget.id, before: _posts.last.at);
      if (mounted) {
        setState(() {
          _posts = [..._posts, ...p];
          _older = p.length >= ChannelService.pageSize;
        });
      }
    } catch (_) {
      // The next scroll tries again.
    } finally {
      _loadingOlder = false;
    }
  }

  /// Changes the screen at once, tells the server, and puts it back if that failed.
  Future<void> _now(void Function() change, void Function() undo, Future<void> Function() send) async {
    setState(change);
    try {
      await send();
    } catch (e) {
      if (!mounted) return;
      setState(undo);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "That didn't work. Check your internet.")));
    }
  }

  /// Just followed: others like it, above the posts.
  bool _similar = false;

  Future<void> _follow(Channel c, bool on) => _now(() {
        _similar = on;
        c.following = on;
        c.followers += on ? 1 : -1;
      }, () {
        c.following = !on;
        c.followers += on ? -1 : 1;
      }, () => ChannelService.instance.follow(c.id, on));

  Future<void> _delete(ChannelPost p) async {
    final dust = Dust.burst('ch:${p.id}');
    void gone() {
      p.leaving = false;
      if (p.going != null) {
        Messenger.instance.cancelTransfer(p.going!);
        ChannelService.instance.drop(widget.id, p);
      }
    }

    if (p.going != null) {
      if (!dust) return gone();
      setState(() => p.leaving = true);
      Timer(Dust.gone, gone);
      return;
    }
    if (dust) {
      // The server at once, the gap closes meanwhile.
      setState(() => p.leaving = true);
      final asked = ChannelService.instance.deletePost(widget.id, p.id).then((_) => null, onError: (Object e) => e);
      await Future<void>.delayed(Dust.gone);
      final e = await asked;
      if (!mounted) return;
      setState(() {
        p.leaving = false;
        if (e == null) _posts = [..._posts]..remove(p);
      });
      if (e != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "That didn't work. Check your internet.")));
      return;
    }
    final i = _posts.indexOf(p);
    await _now(() => _posts = [..._posts]..remove(p), () => _posts = [..._posts]..insert(i.clamp(0, _posts.length), p), () => ChannelService.instance.deletePost(widget.id, p.id));
  }

  /// The reactions of a post after I choose [e] (null = take mine back).
  static List<({String e, int n, bool mine})> _reacted(List<({String e, int n, bool mine})> l, String? e) {
    final out = [
      for (final r in l)
        if (r.mine ? r.n > 1 : true) (e: r.e, n: r.mine ? r.n - 1 : r.n, mine: false)
    ];
    if (e == null) return out;
    final i = out.indexWhere((r) => r.e == e);
    i < 0 ? out.add((e: e, n: 1, mine: true)) : out[i] = (e: e, n: out[i].n + 1, mine: true);
    return out;
  }

  /// On the screen at once; it goes out in the background.
  Future<void> _post({String? photo}) async {
    final text = _ctrl.text.trim();
    if (text.isEmpty && photo == null) return;
    _ctrl.clear();
    int? w, h;
    if (photo != null) {
      try {
        final d = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(await File(photo).readAsBytes()));
        (w, h) = (d.width, d.height);
        d.dispose();
      } catch (_) {}
    }
    ChannelService.instance.post(widget.id, text, photo: photo, width: w, height: h);
    if (_scroll.hasClients) unawaited(_scroll.animateTo(0, duration: Mitti.medium, curve: Curves.easeOut));
  }

  void _sent(ChannelPost p) {
    if (mounted && !_posts.any((x) => x.id == p.id)) setState(() => _posts = [p, ..._posts]);
  }

  Future<void> _react(ChannelPost p) async {
    final mine = p.reactions.where((r) => r.mine).map((r) => r.e).firstOrNull;
    final e = await showModalBottomSheet<String>(
      context: context,
      builder: (sh) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (final x in const ['👍', '❤️', '😂', '😮', '😢', '🙏', '🔥'])
              GestureDetector(
                onTap: () => Navigator.pop(sh, x),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: x == mine ? context.primary.withOpacity(0.2) : null, shape: BoxShape.circle),
                  child: Text(x, style: const TextStyle(fontSize: 30)),
                ),
              ),
          ]),
        ),
      ),
    );
    if (e == null) return;
    if (!mounted) return;
    final before = p.reactions;
    final now = e == mine ? null : e;
    await _now(() => p.reactions = _reacted(before, now), () => p.reactions = before, () => ChannelService.instance.react(widget.id, p.id, now));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final c = _ch;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          _ChannelAvatar(name: c?.name ?? widget.name, size: 38),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c?.name ?? widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: bc.text)),
              if (c != null) Text('${_count(c.followers)} followers', style: TextStyle(fontSize: 12, color: bc.muted)),
            ]),
          ),
        ]),
        actions: [
          if (c != null)
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'info') {
                  await showDialog<void>(
                    context: context,
                    builder: (d) => AlertDialog(
                      title: Text(c.name),
                      content: Text(c.description.isEmpty ? 'No description' : c.description),
                      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
                    ),
                  );
                } else if (v == 'similar') {
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SimilarChannelsScreen(of: c.id)));
                } else if (v == 'unfollow') {
                  await _follow(c, false);
                } else if (v == 'delete') {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (d) => AlertDialog(
                      title: const Text('Delete this channel?'),
                      content: const Text('All posts are removed for everyone. This can\'t be undone.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                        TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
                      ],
                    ),
                  );
                  if (ok == true) {
                    await ChannelService.instance.delete(c.id);
                    if (context.mounted) Navigator.pop(context);
                  }
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'info', child: Text('Channel info')),
                const PopupMenuItem(value: 'similar', child: Text('Similar channels')),
                if (c.following && !c.mine) const PopupMenuItem(value: 'unfollow', child: Text('Unfollow')),
                if (c.mine) const PopupMenuItem(value: 'delete', child: Text('Delete channel')),
              ],
            ),
        ],
      ),
      body: ChatBackground(
        child: Column(children: [
          if (_similar) SimilarStrip(of: widget.id, onClose: () => setState(() => _similar = false)),
          Expanded(
            child: _error != null && c == null
                ? EmptyState(icon: Icons.cloud_off_rounded, title: "Couldn't open this channel", hint: _error, action: 'Try again', onAction: _load)
                : c == null
                    ? const SkeletonList()
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListenableBuilder(
                          listenable: ChannelService.instance,
                          builder: (context, _) {
                            final posts = [...?ChannelService.instance.waiting[widget.id], ..._posts];
                            return posts.isEmpty
                                ? ListView(children: [
                                    const SizedBox(height: 120),
                                    EmptyState(icon: Icons.campaign_outlined, title: 'No updates yet', hint: c.mine ? 'Write your first one below.' : 'New posts show up here.'),
                                  ])
                                : ListView.builder(
                                    controller: _scroll,
                                    reverse: true,
                                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                                    itemCount: posts.length,
                                    itemBuilder: (_, i) {
                                      final p = posts[i];
                                      if (p.leaving) return DustSettle(key: ValueKey('gap_${p.id}'), id: 'ch:${p.id}');
                                      return _PostBubble(
                                        key: ValueKey(p.id),
                                        post: p,
                                        owner: c.mine,
                                        onReact: () => _react(p),
                                        onDelete: () => _delete(p),
                                        onRetry: () => ChannelService.instance.retry(widget.id, p),
                                      );
                                    },
                                  );
                          },
                        ),
                      ),
          ),
          if (c != null && c.mine)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(26)),
                      child: Row(children: [
                        const SizedBox(width: 16),
                        Expanded(
                          child: TextField(
                            controller: _ctrl,
                            minLines: 1,
                            maxLines: 5,
                            decoration: const InputDecoration(hintText: 'Update', border: InputBorder.none),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.photo_outlined, color: bc.muted),
                          onPressed: () async {
                            final x = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2000);
                            if (x != null) await _post(photo: x.path);
                          },
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _post,
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(color: context.primary, gradient: bc.accentGradient, shape: BoxShape.circle),
                      child: Icon(Icons.send_rounded, color: Theme.of(context).colorScheme.onPrimary),
                    ),
                  ),
                ]),
              ),
            )
          else if (c != null && !c.following)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                child: FilledButton(
                  onPressed: () => _follow(c, true),
                  child: const Text('Follow'),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _PostBubble extends StatefulWidget {
  final ChannelPost post;
  final bool owner;
  final VoidCallback onReact;
  final VoidCallback onDelete, onRetry;
  const _PostBubble({super.key, required this.post, required this.owner, required this.onReact, required this.onDelete, required this.onRetry});

  @override
  State<_PostBubble> createState() => _PostBubbleState();
}

class _PostBubbleState extends State<_PostBubble> {
  late String? _photo = widget.post.localPhoto;

  @override
  void initState() {
    super.initState();
    final md = widget.post.media;
    if (_photo == null && md != null && md['id'] != null) _get(md);
  }

  Future<void> _get(Map<String, dynamic> md) async {
    final name = (md['name'] as String?) ?? 'photo.jpg';
    final ext = MediaFiles.ext(name);
    final f = File('${(await MediaFiles.dir()).path}/ch-${widget.post.id}${ext.isEmpty ? '' : '.$ext'}');
    if (await f.exists()) {
      if (mounted) setState(() => _photo = f.path);
      return;
    }
    final m = Message(id: 'ch-${widget.post.id}', text: '', fromMe: false, time: widget.post.at, kind: MsgKind.image, media: Map<String, dynamic>.from(md));
    final p = await Messenger.instance.downloadMedia(m);
    if (mounted && p != null) setState(() => _photo = p);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final p = widget.post;
    final md = p.media;
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: widget.owner
            ? () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: const Text('Delete this update?'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                      TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
                    ],
                  ),
                );
                if (ok == true) widget.onDelete();
              }
            : null,
        onDoubleTap: p.going == null ? widget.onReact : null,
        child: Dustable(id: 'ch:${p.id}', child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          constraints: BoxConstraints(maxWidth: chatWidth(context, 0.82)),
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          decoration: BoxDecoration(color: bc.inBubble, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (md != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                // Its size is known before it is here, so the posts don't jump.
                child: AspectRatio(
                  aspectRatio: (((md['w'] as num?) ?? 4) / ((md['h'] as num?) ?? 3)).clamp(0.6, 2.2).toDouble(),
                  child: _photo != null
                      ? Stack(fit: StackFit.expand, children: [
                          Image.file(File(_photo!), fit: BoxFit.cover, cacheWidth: 1000, width: double.infinity),
                          if (p.going != null && !p.failed)
                            Center(
                              child: Container(
                                padding: const EdgeInsets.all(9),
                                decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                                child: ValueListenableBuilder<double?>(
                                  valueListenable: p.going!.transfer,
                                  builder: (_, v, __) => SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white, value: v, backgroundColor: Colors.white24)),
                                ),
                              ),
                            ),
                        ])
                      : Container(color: bc.raised, child: const Center(child: CircularProgressIndicator(strokeWidth: 2))),
                ),
              ),
            if (p.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: LinkText(p.text, style: TextStyle(fontSize: 15, color: bc.text, height: 1.35), linkColor: context.primary),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
              child: p.failed ? InkWell(
                onTap: widget.onRetry,
                child: Text('Not sent. Tap to try again', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.error)),
              ) : Row(mainAxisSize: MainAxisSize.min, children: [
                if (p.going == null) InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: widget.onReact,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(12)),
                    child: Text(
                      p.reactions.isEmpty ? '🙂 +' : p.reactions.map((r) => '${r.e} ${_count(r.n)}').join('  '),
                      style: TextStyle(fontSize: 12.5, color: bc.text),
                    ),
                  ),
                ),
                if (p.going == null) const SizedBox(width: 12),
                Text(_when(p.at), style: TextStyle(fontSize: 11, color: bc.muted)),
                if (p.going != null) ...[const SizedBox(width: 4), Icon(Icons.schedule_rounded, size: 13, color: bc.muted)],
              ]),
            ),
          ]),
        )),
      ),
    );
  }
}
