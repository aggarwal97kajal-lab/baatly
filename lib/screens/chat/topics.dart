import 'package:flutter/material.dart';

import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/topic_colors.dart';
import '../../theme/tokens.dart';

void _toast(BuildContext context, String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

const _failed = "Couldn't do that. Check your internet and try again.";

/// On top of a chat that has topics: All, each topic, and + for a new one.
class TopicBar extends StatelessWidget {
  final Chat chat;
  const TopicBar({super.key, required this.chat});

  @override
  Widget build(BuildContext context) {
    final topics = chat.liveTopics;
    if (topics.isEmpty) return const SizedBox.shrink();
    final bc = context.bc;
    final open = chat.topicById(chat.openTopic);
    final can = Messenger.instance.canUseTopics(chat);
    final rest = open == null ? 0 : chat.unread - topics.fold<int>(0, (a, t) => a + t.unread);
    Widget chip(String text, Color color, bool on, int unread, VoidCallback onTap, {VoidCallback? onLongPress}) => Padding(
          padding: const EdgeInsets.only(right: 7),
          child: Semantics(
            button: true,
            selected: on,
            child: Material(
              color: on ? color : bc.raised,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                onLongPress: onLongPress,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 44, maxWidth: 220),
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  alignment: Alignment.center,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, letterSpacing: -0.2, fontWeight: FontWeight.w500, color: on ? (color == bc.text ? bc.bg : Colors.white) : bc.text)),
                    ),
                    if (unread > 0)
                      Container(
                        margin: const EdgeInsets.only(left: 7),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: context.primary, borderRadius: BorderRadius.circular(10)),
                        child: Text(unread > 99 ? '99+' : '$unread', style: TextStyle(fontSize: 12, height: 1.1, fontWeight: FontWeight.w600, color: context.onPrimary)),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        );
    return Container(
      height: 56,
      width: double.infinity,
      decoration: BoxDecoration(color: bc.bg, border: Border(bottom: BorderSide(color: bc.line, width: 0.8))),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 8, 7, 8),
        children: [
          chip('All', bc.text, open == null, rest > 0 ? rest : 0, () => Messenger.instance.showTopic(chat, null)),
          for (final t in topics)
            chip(t.name, topicColor(t.color), t == open, t.unread, () => Messenger.instance.showTopic(chat, t.id), onLongPress: can ? () => _options(context, t) : null),
          if (can)
            Semantics(
              button: true,
              label: 'New topic',
              excludeSemantics: true,
              child: Material(
                color: bc.raised,
                shape: const CircleBorder(),
                child: InkWell(customBorder: const CircleBorder(), onTap: () => newTopic(context, chat), child: SizedBox(width: 40, child: Icon(Icons.add_rounded, size: 21, color: bc.text))),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _options(BuildContext context, Topic t) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(alignment: Alignment.centerLeft, child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          ),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Rename'), onTap: () => Navigator.pop(sh, 'name')),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE5392F)),
            title: const Text('Delete topic', style: TextStyle(color: Color(0xFFE5392F))),
            subtitle: const Text('Its messages stay in the chat'),
            onTap: () => Navigator.pop(sh, 'del'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (pick == null || !context.mounted) return;
    if (pick == 'name') {
      final name = await _askName(context, chat, start: t.name);
      if (name == null || name == t.name) return;
      if (!await Messenger.instance.renameTopic(chat, t, name) && context.mounted) _toast(context, _failed);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete "${t.name}"?'),
        content: const Text('The topic goes for everyone in this chat. Its messages stay under All.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete', style: TextStyle(color: Color(0xFFE5392F)))),
        ],
      ),
    );
    if (ok == true && !await Messenger.instance.deleteTopic(chat, t) && context.mounted) _toast(context, _failed);
  }
}

/// Asks for a name, makes the topic and shows it. Null: cancelled.
Future<Topic?> newTopic(BuildContext context, Chat chat, {bool show = true}) async {
  if (chat.liveTopics.length >= Topic.max) {
    _toast(context, 'A chat can have ${Topic.max} topics. Delete one first.');
    return null;
  }
  final name = await _askName(context, chat);
  if (name == null) return null;
  for (final t in chat.liveTopics) {
    if (t.name.toLowerCase() != name.toLowerCase()) continue;
    if (show) Messenger.instance.showTopic(chat, t.id); // already there
    return t;
  }
  final t = Messenger.instance.createTopic(chat, name);
  if (show) Messenger.instance.showTopic(chat, t.id);
  return t;
}

Future<String?> _askName(BuildContext context, Chat chat, {String? start}) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _NameSheet(chat: chat, start: start),
    );

class _NameSheet extends StatefulWidget {
  final Chat chat;
  final String? start;
  const _NameSheet({required this.chat, this.start});
  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final _c = TextEditingController(text: widget.start ?? '');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    final n = _c.text.trim();
    if (n.isNotEmpty) Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final fresh = widget.start == null;
    return SafeArea(
      child: AnimatedPadding(
        duration: Mitti.fast,
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(fresh ? (chat.isNotes ? 'New topic' : 'New topic with ${chat.isGroup ? chat.name : chat.name.split(' ').first}') : 'Rename topic',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, letterSpacing: -0.5, fontWeight: FontWeight.w600, color: context.bc.text)),
          if (!chat.isNotes)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(chat.isGroup ? 'Everyone in the group will see this topic' : 'Both of you will see this topic', style: TextStyle(fontSize: 14.5, color: context.bc.muted)),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _c,
            autofocus: true,
            maxLength: Topic.maxName,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _done(),
            decoration: const InputDecoration(labelText: 'Topic name', counterText: ''),
          ),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _c,
            builder: (_, __) => FilledButton(onPressed: _c.text.trim().isEmpty ? null : _done, child: Text(fresh ? 'Create' : 'Save')),
          ),
        ]),
      ),
    );
  }
}

/// "Move to topic" for the selected messages.
Future<void> moveMessages(BuildContext context, Chat chat, List<Message> messages) async {
  final now = {for (final m in messages) chat.topicById(m.topic)?.id};
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sh) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(sh).size.height * 0.7),
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(messages.length == 1 ? 'Move message to' : 'Move ${messages.length} messages to', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
          for (final t in chat.liveTopics)
            ListTile(
              leading: Icon(Icons.circle, size: 18, color: topicColor(t.color)),
              title: Text(t.name),
              trailing: now.length == 1 && now.first == t.id ? Icon(Icons.check_rounded, color: sh.primary) : null,
              onTap: () => Navigator.pop(sh, t.id),
            ),
          ListTile(leading: const Icon(Icons.add_rounded), title: const Text('New topic'), onTap: () => Navigator.pop(sh, '+')),
          if (now.any((x) => x != null)) ListTile(leading: const Icon(Icons.close_rounded), title: const Text('No topic'), onTap: () => Navigator.pop(sh, '-')),
          const SizedBox(height: 8),
        ]),
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  final to = pick == '-' ? null : (pick == '+' ? await newTopic(context, chat, show: false) : chat.topicById(pick));
  if (pick != '-' && to == null) return;
  final ok = await Messenger.instance.moveToTopic(chat, messages, to);
  if (context.mounted) _toast(context, !ok ? _failed : (to == null ? 'Taken out of the topic' : 'Moved to ${to.name}'));
}
