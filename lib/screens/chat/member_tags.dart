import 'package:flutter/material.dart';

import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

const tagColors = [Color(0xFFC8553D), Color(0xFF2F6F8F), Color(0xFF7A4E9E), Color(0xFF2E7D55), Color(0xFFB5791B)];

/// "Founder", "CA": next to a member's name.
class MemberTag extends StatelessWidget {
  final String text;
  final int color;
  const MemberTag(this.text, this.color, {super.key});

  /// Null when they have none in this group.
  static Widget? of(Chat chat, String id) {
    final t = chat.tags[id];
    return t == null ? null : MemberTag(t.$1, t.$2);
  }

  @override
  Widget build(BuildContext context) {
    final base = tagColors[color.clamp(0, tagColors.length - 1)];
    final ink = context.isDark ? Color.lerp(base, Colors.white, 0.45)! : base;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
      decoration: BoxDecoration(color: ink.withOpacity(context.isDark ? 0.2 : 0.12), borderRadius: BorderRadius.circular(8)),
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, height: 1.35, fontWeight: FontWeight.w600, color: ink)),
    );
  }
}

/// A name with the tag after it; a long name gives way.
class TaggedName extends StatelessWidget {
  final Chat chat;
  final String id;
  final Widget name;
  const TaggedName({super.key, required this.chat, required this.id, required this.name});
  @override
  Widget build(BuildContext context) {
    final tag = MemberTag.of(chat, id);
    return tag == null ? name : Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: name), const SizedBox(width: 7), Flexible(flex: 0, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: tag))]);
  }
}

/// Admin gives a member a tag. Null: cancelled. Empty text: taken away.
Future<(String, int)?> editTag(BuildContext context, Chat chat, String id) => showModalBottomSheet<(String, int)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _TagSheet(chat: chat, id: id),
    );

class _TagSheet extends StatefulWidget {
  final Chat chat;
  final String id;
  const _TagSheet({required this.chat, required this.id});
  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  late final _had = widget.chat.tags[widget.id];
  late final _c = TextEditingController(text: _had?.$1 ?? '');
  late int _color = _had?.$2 ?? 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final ms = Messenger.instance;
    final me = widget.id == ms.myId;
    final name = me ? 'yourself' : ms.nameIn(widget.chat, widget.id);
    final text = _c.text.trim();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              if (!me) ...[Avatar(initials: Messenger.initialsOf(name), colorIndex: widget.id.length % 7, photo: ms.photoIn(widget.chat, widget.id), size: 46), const SizedBox(width: 13)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Tag for $name', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: bc.text)),
                  const SizedBox(height: 4),
                  if (text.isEmpty) Text('Everyone in the group sees it', style: TextStyle(fontSize: 14, height: 1.35, color: bc.muted)) else MemberTag(text, _color),
                ]),
              ),
            ]),
            const SizedBox(height: 18),
            TextField(
              controller: _c,
              autofocus: true,
              maxLength: 20,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Founder, CA, Designer…',
                filled: true,
                fillColor: bc.surface,
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide(color: bc.line)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide(color: context.primary, width: 1.5)),
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              for (final (i, c) in tagColors.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Semantics(
                    button: true,
                    selected: i == _color,
                    label: 'Colour ${i + 1}',
                    child: GestureDetector(onTap: () => setState(() => _color = i), child: CircleAvatar(radius: 20, backgroundColor: c, child: i == _color ? const Icon(Icons.check_rounded, size: 20, color: Colors.white) : null)),
                  ),
                ),
            ]),
            const SizedBox(height: 22),
            FilledButton(onPressed: text.isEmpty && _had == null ? null : () => Navigator.pop(context, (text, _color)), child: Text(text.isEmpty && _had != null ? 'Remove tag' : 'Save')),
            const SizedBox(height: 14),
          ]),
        ),
      ),
    );
  }
}
