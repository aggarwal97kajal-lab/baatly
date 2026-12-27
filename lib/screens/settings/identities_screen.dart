import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../data/contacts.dart';
import '../../data/identities.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/common.dart';
import 'profile_photo.dart';

IconData identityIcon(String? kind) => switch (kind) {
      'family' => Icons.family_restroom_rounded,
      'friends' => Icons.groups_rounded,
      'office' => Icons.work_rounded,
      'unknown' => Icons.person_off_rounded,
      _ => Icons.person_rounded,
    };

Color identityColor(BuildContext context, String? kind) => switch (kind) {
      'family' => const Color(0xFFE08A3C),
      'friends' => const Color(0xFF4C8FD9),
      'office' => const Color(0xFF4E9A6B),
      'unknown' => context.bc.muted,
      _ => context.primary,
    };

/// My picture as one circle sees it (null = main profile).
Widget identityAvatar(String? kind, double size) {
  final s = AppState.instance;
  final i = Identities.instance.mine[kind];
  final name = i?.name ?? s.name;
  return Avatar(initials: Messenger.initialsOf(name.isEmpty ? 'You' : name), colorIndex: 2, size: size, photo: i == null ? s.myPhoto : i.photo);
}

String _nameOf(String? kind) {
  final n = Identities.instance.mine[kind]?.name ?? AppState.instance.name;
  return n.isEmpty ? 'You' : n;
}

void _toast(BuildContext context, Object e) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't save. Check your internet.")));

/// Settings → Split Identity.
class SplitIdentityScreen extends StatefulWidget {
  const SplitIdentityScreen({super.key});
  @override
  State<SplitIdentityScreen> createState() => _SplitIdentityScreenState();
}

class _SplitIdentityScreenState extends State<SplitIdentityScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(Identities.instance.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      appBar: AppBar(title: const Text('Split Identity')),
      body: ListenableBuilder(
        listenable: Listenable.merge([Identities.instance, AppState.instance]),
        builder: (context, _) {
          final ids = Identities.instance;
          Widget card(String? kind) {
            final i = ids.mine[kind];
            final ready = kind == null || i != null;
            final count = ids.people.values.where((k) => k == kind).length;
            final sub = switch (kind) {
              null => "Contacts who aren't in a circle",
              Identities.unknown => i == null ? "Choose what numbers you haven't saved see" : (i.about.isEmpty ? 'No about' : i.about),
              _ => i == null ? 'Set a photo, name and about' : (i.about.isEmpty ? 'No about' : i.about),
            };
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: bc.surface,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: kind == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EditIdentityScreen(kind: kind))),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(children: [
                      if (ready)
                        identityAvatar(kind, 56)
                      else
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: bc.muted, width: 1.5)),
                          child: Icon(Icons.add_rounded, color: bc.muted),
                        ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Icon(identityIcon(kind), size: 17, color: identityColor(context, kind)),
                            const SizedBox(width: 6),
                            Flexible(child: Text(Identities.label(kind), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: bc.muted))),
                          ]),
                          if (ready) Text(_nameOf(kind), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: bc.text)),
                          Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: bc.muted)),
                        ]),
                      ),
                      if (i != null && kind != Identities.unknown) ...[
                        const SizedBox(width: 8),
                        Text(count == 1 ? '1 person' : '$count people', style: TextStyle(fontSize: 12.5, color: bc.muted)),
                      ],
                    ]),
                  ),
                ),
              ),
            );
          }

          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
              child: Text('One number, a different you for each circle. People only see the one you put them in.', style: TextStyle(fontSize: 14.5, height: 1.45, color: bc.muted)),
            ),
            card(null),
            for (final k in Identities.kinds) card(k),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                'Good to know: anyone who saved your number sees the name they saved, not the one you set here. Only people you saved can see your phone number, and your Privacy settings for photo and about still apply.',
                style: TextStyle(fontSize: 13, height: 1.45, color: bc.muted),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

/// Photo, name, about and people of one identity.
class EditIdentityScreen extends StatefulWidget {
  final String kind;
  const EditIdentityScreen({super.key, required this.kind});
  @override
  State<EditIdentityScreen> createState() => _EditIdentityScreenState();
}

class _EditIdentityScreenState extends State<EditIdentityScreen> {
  late final Identity? _was = Identities.instance.mine[widget.kind];
  late final _name = TextEditingController(text: _was?.name ?? _suggested);
  late final _about = TextEditingController(text: _was?.about ?? '');
  late String? _photo = _was?.photo;
  /// Null: picture not touched.
  String? _newPhoto;
  late String? _cover = _was?.cover;
  String? _newCover;
  late final Set<String> _in = {
    for (final e in Identities.instance.people.entries)
      if (e.value == widget.kind) e.key
  };
  List<(String, String)>? _people;
  String _q = '';
  bool _busy = false;

  bool get _circle => widget.kind != Identities.unknown;

  /// Strangers only get the first letter unless I choose otherwise.
  String get _suggested {
    final n = AppState.instance.name.trim();
    return _circle || n.isEmpty ? n : n.characters.first;
  }

  @override
  void initState() {
    super.initState();
    if (_circle) unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final all = <String, String>{
      for (final c in AppState.instance.chats)
        if (c.peerId != null && !c.isNotes && !c.isBroadcast && c.peerId != Messenger.instance.myId) c.peerId!: c.name
    };
    for (final u in _in) {
      all.putIfAbsent(u, () => Messenger.instance.nameFor(u));
    }
    void show() {
      final l = [for (final e in all.entries) (e.key, e.value)]..sort((a, b) => a.$2.toLowerCase().compareTo(b.$2.toLowerCase()));
      // The ones already in it first.
      _people = [...l.where((x) => _in.contains(x.$1)), ...l.where((x) => !_in.contains(x.$1))];
    }

    show();
    try {
      final r = await ContactBook.instance.load();
      for (final c in r.onBaatly) {
        all[c.userId] = c.name;
      }
    } catch (_) {}
    if (mounted) setState(show);
  }

  Future<void> _pickCover() async {
    final main = AppState.instance.myCover;
    final c = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: Icon(Icons.photo_library_outlined, color: sh.primary), title: const Text('Gallery'), onTap: () => Navigator.pop(sh, 'gallery')),
          ListTile(leading: Icon(Icons.photo_camera_outlined, color: sh.primary), title: const Text('Camera'), onTap: () => Navigator.pop(sh, 'camera')),
          if (main != null && File(main).existsSync())
            ListTile(leading: Icon(Icons.person_outline_rounded, color: sh.primary), title: const Text('Same as my main profile'), onTap: () => Navigator.pop(sh, 'main')),
          if (_cover != null) ListTile(leading: Icon(Icons.hide_image_outlined, color: sh.primary), title: const Text('No cover'), onTap: () => Navigator.pop(sh, 'none')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (c == null || !mounted) return;
    if (c == 'none') {
      setState(() {
        _cover = null;
        _newCover = '';
      });
      return;
    }
    final p = c == 'main'
        ? main
        : await pickCoverPhoto(c == 'camera' ? ImageSource.camera : ImageSource.gallery, (t) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
          });
    if (p != null && mounted) setState(() => _cover = _newCover = p);
  }

  Future<void> _pick() async {
    final c = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: Icon(Icons.photo_camera_outlined, color: sh.primary), title: const Text('Camera'), onTap: () => Navigator.pop(sh, 'camera')),
          ListTile(leading: Icon(Icons.photo_library_outlined, color: sh.primary), title: const Text('Gallery'), onTap: () => Navigator.pop(sh, 'gallery')),
          if (_photo != null) ListTile(leading: Icon(Icons.hide_image_outlined, color: sh.primary), title: const Text('No photo'), onTap: () => Navigator.pop(sh, 'none')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (c == null || !mounted) return;
    if (c == 'none') {
      setState(() {
        _photo = null;
        _newPhoto = '';
      });
      return;
    }
    final p = await pickSquarePhoto(c == 'camera' ? ImageSource.camera : ImageSource.gallery, (t) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    });
    if (p != null && mounted) setState(() => _photo = _newPhoto = p);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a name')));
      return;
    }
    setState(() => _busy = true);
    try {
      await Identities.instance.put(widget.kind, name: _name.text.trim(), about: _about.text.trim(), photo: _newPhoto, cover: _newCover, members: _circle ? _in : null);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(context, e);
    }
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Remove ${Identities.label(widget.kind)}?'),
        content: const Text('These people will see your main profile again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await Identities.instance.remove(widget.kind);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final title = Identities.label(widget.kind);
    final people = (_people ?? const <(String, String)>[]).where((x) => _q.isEmpty || x.$2.toLowerCase().contains(_q)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [
        if (_was != null) IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline_rounded), onPressed: _busy ? null : _remove),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : const Text('Save'),
          ),
        ),
      ),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                height: 226,
                child: Stack(children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: 172,
                    child: Material(
                      color: bc.raised,
                      borderRadius: BorderRadius.circular(26),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _pickCover,
                        child: _cover == null
                            ? null
                            : Ink.image(image: ResizeImage(FileImage(File(_cover!)), width: 1080), fit: BoxFit.cover),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 12,
                    top: 12,
                    child: Material(
                      color: _cover == null ? bc.surface : const Color(0x99000000),
                      shape: const StadiumBorder(),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: _pickCover,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 9, 15, 9),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.photo_camera_rounded, size: 18, color: _cover == null ? bc.text : Colors.white),
                            const SizedBox(width: 7),
                            Text(_cover == null ? 'Add cover' : 'Edit cover', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: _cover == null ? bc.text : Colors.white)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _pick,
                      child: Stack(children: [
                        Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(color: bc.bg, shape: BoxShape.circle),
                          child: Avatar(initials: Messenger.initialsOf(_name.text), colorIndex: 2, size: 104, photo: _photo),
                        ),
                        Positioned(
                          right: 1,
                          bottom: 3,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(color: bc.bg, shape: BoxShape.circle),
                            child: CircleAvatar(radius: 16, backgroundColor: context.primary, child: Icon(Icons.photo_camera_rounded, size: 17, color: context.onPrimary)),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
              if (_cover == null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text("Without a cover here, they see none. Your main cover isn't shown to them.", style: TextStyle(fontSize: 14, height: 1.4, color: bc.muted)),
                ),
              const SizedBox(height: 22),
              TextField(controller: _name, maxLength: 60, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Name', counterText: '')),
              const SizedBox(height: 14),
              TextField(controller: _about, maxLength: 140, decoration: const InputDecoration(labelText: 'About', counterText: '')),
              const SizedBox(height: 18),
              if (!_circle)
                Text("Numbers you haven't saved in your phone see this instead of your main profile. Anyone you put in a circle sees that circle's.",
                    style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted))
              else ...[
                Text('Who is in $title', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: bc.text)),
                if ((_people?.length ?? 0) > 8)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: TextField(
                      onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                      decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search_rounded)),
                    ),
                  ),
                if (_people != null && _people!.isEmpty)
                  Padding(padding: const EdgeInsets.only(top: 12), child: Text('None of your contacts are on BAATLY yet.', style: TextStyle(color: bc.muted))),
              ],
            ]),
          ),
        ),
        if (_circle)
          SliverList.builder(
            itemCount: people.length,
            itemBuilder: (context, n) {
              final (id, name) = people[n];
              final other = Identities.instance.people[id];
              return CheckboxListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                value: _in.contains(id),
                onChanged: (v) => setState(() => v == true ? _in.add(id) : _in.remove(id)),
                secondary: Avatar(initials: Messenger.initialsOf(name), colorIndex: id.length % 7, photo: Messenger.instance.photoOf(id), size: 42),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: other == null || other == widget.kind ? null : Text(_in.contains(id) ? 'Moves here from ${Identities.label(other)}' : 'In ${Identities.label(other)}'),
              );
            },
          ),
      ]),
    );
  }
}

/// "Change": which identity this person or group sees.
Future<void> chooseIdentity(BuildContext context, Chat chat) async {
  final ids = Identities.instance;
  final group = chat.isRealGroup;
  final now = group ? ids.groups[chat.groupId] : ids.kindFor(chat);
  final stranger = !group && ids.mine.containsKey(Identities.unknown) && Identities.isUnsaved(chat);
  // Value of each choice; '' = no choice of its own.
  final options = [
    if (group) 'main',
    for (final k in Identities.circles)
      if (ids.mine.containsKey(k)) k,
    '',
  ];
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sh) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(group ? 'Appear in ${chat.name} as' : '${chat.name} sees you as', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
        for (final o in options)
          () {
            final auto = o.isEmpty && group;
            final kind = o == 'main' || (o.isEmpty && !stranger) ? null : (o.isEmpty ? Identities.unknown : o);
            final on = group ? (now ?? '') == o : now == kind;
            return ListTile(
              leading: auto ? CircleAvatar(radius: 22, backgroundColor: sh.bc.raised, child: Icon(Icons.auto_awesome_rounded, color: sh.primary)) : identityAvatar(kind, 44),
              title: Text(auto ? 'Automatic' : _nameOf(kind), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(auto ? 'Each person sees the one you gave them' : Identities.label(kind)),
              trailing: Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: on ? sh.primary : sh.bc.muted),
              onTap: () => Navigator.pop(sh, o),
            );
          }(),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (pick == null || !context.mounted) return;
  try {
    if (group) {
      await ids.setGroup(chat.groupId!, pick.isEmpty ? null : pick);
    } else {
      await ids.setPerson(chat.peerId!, pick.isEmpty ? null : pick);
    }
  } catch (e) {
    if (context.mounted) _toast(context, e);
  }
}

/// On top of a chat: who I am here.
class IdentityStrip extends StatelessWidget {
  final Chat chat;
  const IdentityStrip({super.key, required this.chat});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Identities.instance,
        builder: (context, _) {
          final ids = Identities.instance;
          if (!ids.showsStrip(chat)) return const SizedBox.shrink();
          final bc = context.bc;
          final group = chat.isRealGroup;
          final kind = group ? null : ids.kindFor(chat);
          final l = group ? (ids.circlesIn(chat).toList()..sort()) : const <String>[];
          return Material(
            color: bc.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 0, 6),
              child: Row(children: [
                group ? Icon(Icons.info_outline_rounded, color: context.primary) : identityAvatar(kind, 34),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(group ? 'People from ${l.sublist(0, l.length - 1).join(', ')} and ${l.last} are here' : Identities.label(kind),
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: bc.text)),
                    Text(group ? 'Choose one identity for everyone' : '${chat.name} sees you like this',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: bc.muted)),
                  ]),
                ),
                TextButton(onPressed: () => chooseIdentity(context, chat), child: Text(group ? 'Choose' : 'Change')),
                IconButton(tooltip: 'Hide', icon: Icon(Icons.close_rounded, size: 18, color: bc.muted), onPressed: () => unawaited(ids.hideStrip(chat))),
              ]),
            ),
          );
        },
      );
}

/// The same choice in Chat info / Group info. Nothing until Split Identity is set up.
class IdentityTile extends StatelessWidget {
  final Chat chat;
  const IdentityTile({super.key, required this.chat});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Identities.instance,
        builder: (context, _) {
          final ids = Identities.instance;
          if (!ids.isOn || chat.left) return const SizedBox.shrink();
          final group = chat.isRealGroup;
          final kind = group ? ids.groups[chat.groupId] : ids.kindFor(chat);
          return ListTile(
            leading: Icon(Icons.theater_comedy_outlined, color: context.primary),
            title: Text(group ? 'You appear as' : 'They see you as'),
            subtitle: Text(group && kind == null ? 'Automatic: each person sees the one you gave them' : '${_nameOf(kind)} · ${Identities.label(kind)}'),
            onTap: () => chooseIdentity(context, chat),
          );
        },
      );
}
