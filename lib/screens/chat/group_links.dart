import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../config.dart';
import '../../data/api.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/states.dart';
import 'chat_screen.dart';
import 'message_tools.dart';

/// Code inside an invite link (https://…/j/<code> or baatly://j/<code>), or null.
String? inviteCode(String link) {
  final u = Uri.tryParse(link.trim());
  if (u == null) return null;
  final code = u.scheme == 'baatly' && u.host == 'j' && u.pathSegments.isNotEmpty
      ? u.pathSegments.first
      : u.host == Uri.parse(kDefaultApiBase).host && u.pathSegments.length == 2 && u.pathSegments.first == 'j'
          ? u.pathSegments[1]
          : null;
  return code != null && RegExp(r'^[\w-]{8,64}$').hasMatch(code) ? code : null;
}

String inviteLink(String code) => '$kDefaultApiBase/j/$code';

/// Someone tapped an invite link: the group, and a Join button.
Future<void> openInvite(BuildContext context, String code) async {
  final chat = await showModalBottomSheet<Chat>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => InviteSheet(load: () => Messenger.instance.groupBehind(code), join: () => Messenger.instance.joinByLink(code)),
  );
  if (chat != null && context.mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
}

class InviteSheet extends StatefulWidget {
  final Future<Map<String, dynamic>> Function() load;
  final Future<Chat> Function() join;
  const InviteSheet({super.key, required this.load, required this.join});
  @override
  State<InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<InviteSheet> {
  Map<String, dynamic>? _g;
  String? _error;
  bool _over = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _failed(Object e) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _over = e is ApiException && e.code == 'LINK_OVER';
      _error = e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't open this link. Check your internet.";
    });
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final g = await widget.load();
      if (mounted) setState(() => _g = g);
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _join() async {
    setState(() => _busy = true);
    try {
      final c = await widget.join();
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      _failed(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final g = _g;
    final name = '${g?['name'] ?? ''}';
    Widget text(String t, double s, {bool strong = false}) =>
        Text(t, textAlign: TextAlign.center, style: TextStyle(fontSize: s, height: 1.4, fontWeight: strong ? FontWeight.w700 : FontWeight.w400, color: strong ? bc.text : bc.muted));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 4, 26, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_error != null) ...[
            Center(child: CircleAvatar(radius: 36, backgroundColor: bc.raised, child: Icon(_over ? Icons.link_off_rounded : Icons.error_outline_rounded, size: 32, color: context.primary))),
            const SizedBox(height: 14),
            text(_over ? 'This link is no longer active' : "Can't join", 20, strong: true),
            const SizedBox(height: 6),
            text(_over ? 'Ask an admin of the group for a new one.' : _error!, 15),
            const SizedBox(height: 22),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ] else if (g == null)
            const Padding(padding: EdgeInsets.symmetric(vertical: 60), child: Center(child: CircularProgressIndicator()))
          else ...[
            Center(child: Avatar(initials: Messenger.initialsOf(name), colorIndex: name.length % 7, photo: g['path'] as String?, size: 84)),
            const SizedBox(height: 14),
            text(name, 22, strong: true),
            const SizedBox(height: 2),
            text('Group, ${g['members']} ${g['members'] == 1 ? 'member' : 'members'}', 15),
            if ('${g['about'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: text('${g['about']}', 15)),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: _busy ? null : _join,
              child: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4)) : Text(g['joined'] == true ? 'Open group' : 'Join group'),
            ),
            if (g['joined'] != true) ...[
              const SizedBox(height: 10),
              text('Members will see your name and photo.', 13),
            ],
          ],
        ]),
      ),
    );
  }
}

/// Admin: links that let people join this group.
class InviteLinksScreen extends StatefulWidget {
  final Chat chat;
  final Future<List<Map<String, dynamic>>> Function({String? off})? source;
  const InviteLinksScreen({super.key, required this.chat, this.source});
  @override
  State<InviteLinksScreen> createState() => _InviteLinksScreenState();
}

class _InviteLinksScreenState extends State<InviteLinksScreen> {
  List<Map<String, dynamic>>? _links;
  bool _failed = false;

  Future<List<Map<String, dynamic>>> _ask({String? off}) => widget.source?.call(off: off) ?? Messenger.instance.groupLinks(widget.chat, off: off);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? off}) async {
    try {
      final l = await _ask(off: off);
      if (mounted) setState(() {
          _links = l;
          _failed = false;
        });
    } catch (e) {
      if (!mounted) return;
      if (_links == null) {
        setState(() => _failed = true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't change it. Check your internet.")));
      }
    }
  }

  Future<void> _new() async {
    final l = await Navigator.of(context).push<List<Map<String, dynamic>>>(MaterialPageRoute(builder: (_) => NewLinkScreen(chat: widget.chat)));
    if (l != null && mounted) setState(() => _links = l);
  }

  @override
  Widget build(BuildContext context) {
    final l = _links;
    return Scaffold(
      backgroundColor: context.bc.bg,
      appBar: AppBar(title: const Text('Invite links')),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 16), child: FilledButton(onPressed: _new, child: const Text('New link')))),
      body: _failed
          ? EmptyState(icon: Icons.wifi_off_rounded, title: "Couldn't load the links", hint: 'Check your internet and open this again.')
          : l == null
              ? const Center(child: CircularProgressIndicator())
              : l.isEmpty
                  ? const EmptyState(icon: Icons.link_rounded, title: 'No links yet', hint: 'Make a link and choose how long it works and how many people can join.')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 16), children: [for (final x in l) Padding(padding: const EdgeInsets.only(bottom: 14), child: _LinkCard(chat: widget.chat, l: x, onOff: () => _load(off: x['code'] as String)))]),
                    ),
    );
  }
}

class _LinkCard extends StatelessWidget {
  final Chat chat;
  final Map<String, dynamic> l;
  final VoidCallback onOff;
  const _LinkCard({required this.chat, required this.l, required this.onOff});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final code = l['code'] as String;
    final uses = (l['uses'] as num?)?.toInt() ?? 0, max = (l['max_uses'] as num?)?.toInt();
    final end = l['expires_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch((l['expires_at'] as num).toInt());
    final full = max != null && uses >= max, late = end != null && !end.isAfter(DateTime.now()), off = l['off'] == 1;
    final dead = full || late || off;
    final joined = [for (final x in (l['joined'] as List? ?? [])) (x as Map).cast<String, dynamic>()];
    final state = off
        ? 'Turned off'
        : late
            ? 'Expired'
            : full
                ? 'Full, no one else can join'
                : end == null
                    ? 'No end date'
                    : 'Expires ${dayTime(end).replaceFirst('To', 'to')} ${end.hour < 12 ? 'AM' : 'PM'}';
    return Material(
      color: bc.surface,
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(15)),
              child: Icon(dead ? Icons.link_off_rounded : Icons.link_rounded, color: dead ? bc.muted : context.primary),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('…/j/$code', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: dead ? bc.muted : bc.text)),
                const SizedBox(height: 1),
                Text(state, style: TextStyle(fontSize: 14, color: dead ? context.primary : bc.muted)),
              ]),
            ),
            if (!dead)
              IconButton(
                tooltip: 'Copy link',
                icon: Icon(Icons.content_copy_rounded, size: 20, color: bc.muted),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: inviteLink(code)));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
                },
              ),
          ]),
          if (max != null) ...[
            const SizedBox(height: 16),
            ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: uses / max, minHeight: 8, color: dead ? bc.muted : context.primary, backgroundColor: bc.raised)),
          ],
          const SizedBox(height: 9),
          Text(max == null ? (uses == 1 ? '1 person joined' : '$uses people joined') : '$uses of $max joined', style: TextStyle(fontSize: 14.5, color: bc.muted)),
          if (joined.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                [for (final x in joined.take(4)) Messenger.instance.nameIn(chat, x['id'] as String), if (joined.length > 4) 'and ${joined.length - 4} more'].join(', '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, color: bc.text),
              ),
            ),
          const SizedBox(height: 14),
          Row(children: [
            if (!dead) ...[
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
                  onPressed: () => SharePlus.instance.share(ShareParams(text: 'Join "${chat.name}" on BAATLY: ${inviteLink(code)}')),
                  child: const Text('Share'),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 46), backgroundColor: bc.raised, foregroundColor: bc.text),
                onPressed: onOff,
                child: Text(dead ? 'Remove from list' : 'Turn off'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class NewLinkScreen extends StatefulWidget {
  final Chat chat;
  const NewLinkScreen({super.key, required this.chat});
  @override
  State<NewLinkScreen> createState() => _NewLinkScreenState();
}

class _NewLinkScreenState extends State<NewLinkScreen> {
  static const _times = [(3600, '1 hour'), (86400, '1 day'), (604800, '7 days'), (0, 'No end date')];
  static const _counts = [(1, '1'), (10, '10'), (50, '50'), (0, 'No limit')];
  int _sec = 86400, _max = 0;
  bool _busy = false;

  Future<void> _make() async {
    setState(() => _busy = true);
    try {
      final l = await Messenger.instance.newGroupLink(widget.chat, seconds: _sec, max: _max);
      if (mounted) Navigator.pop(context, l);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't make the link. Check your internet.")));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    Widget chips(List<(int, String)> l, int now, ValueChanged<int> pick) => Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (v, t) in l)
            Semantics(
              selected: v == now,
              button: true,
              child: Material(
                color: v == now ? context.primary : bc.surface,
                borderRadius: BorderRadius.circular(21),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => pick(v),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 11), child: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: v == now ? context.onPrimary : bc.text))),
                ),
              ),
            ),
        ]);
    Widget label(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 26, 4, 11), child: Text(t, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.muted)));
    final time = _sec == 0 ? null : _times.firstWhere((x) => x.$1 == _sec).$2;
    final people = _max == 0 ? null : (_max == 1 ? '1 person joins' : '$_max people join');
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('New invite link')),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 16), child: FilledButton(onPressed: _busy ? null : _make, child: const Text('Create link')))),
      body: ListView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 20), children: [
        Row(children: [
          Avatar(initials: widget.chat.initials, colorIndex: widget.chat.colorIndex, photo: widget.chat.photo, size: 52),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: bc.text)),
              Text('${widget.chat.members.length} members', style: TextStyle(fontSize: 14.5, color: bc.muted)),
            ]),
          ),
        ]),
        label('Link works for'),
        chips(_times, _sec, (v) => setState(() => _sec = v)),
        label('How many people can join'),
        chips(_counts, _max, (v) => setState(() => _max = v)),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 0),
          child: Text(
            time == null && people == null
                ? 'Anyone who has this link can join until you turn it off.'
                : time != null && people != null
                    ? 'The link stops working after $time, or after $people, whichever comes first.'
                    : 'The link stops working after ${time ?? people}.',
            style: TextStyle(fontSize: 14.5, height: 1.5, color: bc.muted),
          ),
        ),
      ]),
    );
  }
}
