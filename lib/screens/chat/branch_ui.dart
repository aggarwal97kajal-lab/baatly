import 'package:flutter/material.dart';

import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/topic_colors.dart';
import '../../widgets/common.dart';
import '../../widgets/mini_bubble.dart';

/// The words of a message, for its branch.
String branchWords(Message m) => messagePreview(m).$2.split('\n').where((l) => !l.startsWith('↪ ')).join(' ').trim();

/// Under a message that others branched off from.
class BranchChip extends StatelessWidget {
  final Topic topic;
  final int count;
  final VoidCallback? onTap;
  const BranchChip({super.key, required this.topic, required this.count, this.onTap});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final ink = topicInk(topic.color, context.isDark);
    return Padding(
      padding: const EdgeInsets.only(top: 3, bottom: 6),
      child: Material(
        color: bc.surface,
        shape: StadiumBorder(side: BorderSide(color: ink.withOpacity(0.45))),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 38, maxWidth: 270),
            padding: const EdgeInsets.fromLTRB(11, 7, 14, 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.fork_right_rounded, size: 19, color: ink),
              const SizedBox(width: 6),
              Flexible(child: Text(topic.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink))),
              Text(count == 0 ? '' : count == 1 ? ', 1 message' : ', $count messages', style: TextStyle(fontSize: 14, color: bc.muted)),
              if (topic.unread > 0)
                Container(width: 8, height: 8, margin: const EdgeInsets.only(left: 8), decoration: BoxDecoration(color: context.primary, shape: BoxShape.circle)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// On top of a branch: what it grew from.
class BranchOrigin extends StatelessWidget {
  final Chat chat;
  final Topic topic;
  final bool empty;
  const BranchOrigin({super.key, required this.chat, required this.topic, required this.empty});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final f = topic.from!;
    final ink = topicInk(topic.color, context.isDark);
    Message? m;
    for (final x in chat.messages) {
      if (x.id == f['m']) m = x;
    }
    final by = '${f['u']}';
    final who = by == Messenger.instance.myId ? 'you' : chat.isGroup ? Messenger.instance.nameIn(chat, by) : chat.name.split(' ').first;
    final kept = '${f['t'] ?? ''}';
    final words = m == null ? kept : m.deleted ? 'This message was deleted' : branchWords(m);
    return Column(children: [
      Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
        decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(22), border: Border.all(color: ink.withOpacity(0.35))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.fork_right_rounded, size: 19, color: ink),
            const SizedBox(width: 6),
            Expanded(
              child: Text('Started from $who, ${hhmm(DateTime.fromMillisecondsSinceEpoch((f['a'] as num?)?.toInt() ?? 0))}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
            ),
          ]),
          const SizedBox(height: 5),
          Text(words.isEmpty ? 'This message is gone' : words, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, height: 1.35, letterSpacing: -0.2, color: words.isEmpty || m?.deleted == true ? bc.muted : bc.text)),
        ]),
      ),
      if (empty)
        Padding(
          padding: const EdgeInsets.fromLTRB(30, 10, 30, 12),
          child: Text('What you send now stays in this branch. The chat goes on as it was.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, height: 1.4, color: bc.muted)),
        ),
    ]);
  }
}
