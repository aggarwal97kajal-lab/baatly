import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/app_state.dart';
import '../../data/assistant.dart';
import '../../data/media.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../widgets/photo_viewer.dart';
import '../../widgets/states.dart';
import 'media_widgets.dart';
import 'message_tools.dart';

const _teal = Color(0xFF2F5D62);

/// Baatu (reminders and tasks) or Lyra (documents).
class AssistantMark extends StatelessWidget {
  final bool lyra;
  final double size;
  const AssistantMark({super.key, required this.lyra, this.size = 32});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: lyra ? _teal : Mitti.terracotta, shape: BoxShape.circle),
        child: Text(lyra ? 'L' : 'B', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.46, height: 1)),
      );
}

const assistantTabs = {'all': 'All', 'reminders': 'Reminders', 'documents': 'Documents', 'important': 'Important', 'tasks': 'Tasks'};

class AssistantTabs extends StatelessWidget {
  final String tab;
  final ValueChanged<String> onTab;
  const AssistantTabs({super.key, required this.tab, required this.onTab});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Container(
      height: 54,
      color: bc.bg,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        children: [
          for (final e in assistantTabs.entries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Semantics(
                selected: e.key == tab,
                button: true,
                child: Material(
                  color: e.key == tab ? context.primary : bc.raised,
                  borderRadius: BorderRadius.circular(19),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onTab(e.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      child: Center(child: Text(e.value, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: e.key == tab ? context.onPrimary : bc.text))),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// At the top of Saved Messages: what the two of them do.
class AssistantIntro extends StatelessWidget {
  const AssistantIntro({super.key});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    Widget line(bool lyra, String name, String text) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AssistantMark(lyra: lyra),
          const SizedBox(width: 11),
          Expanded(
            child: Text.rich(TextSpan(children: [TextSpan(text: '$name  ', style: TextStyle(fontWeight: FontWeight.w700, color: bc.text)), TextSpan(text: text)]),
                style: TextStyle(fontSize: 14, height: 1.4, color: bc.muted)),
          ),
        ]);
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 10, 4, 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(24)),
      child: Column(children: [
        line(false, 'Baatu', 'Write “Remind me to pay the rent tomorrow at 10” and I will. For a task, write “Todo: call the plumber”.'),
        const SizedBox(height: 13),
        line(true, 'Lyra', 'Send a file and I put it in its folder by its name: bills, ID cards, tickets and more.'),
        const SizedBox(height: 13),
        Text('Only you can see what you save here.', style: TextStyle(fontSize: 12.5, color: bc.muted)),
      ]),
    );
  }
}

/// "Tomorrow, 10:00 AM": always with AM or PM, a wrong half of the day is a missed reminder.
String reminderWhen(DateTime at) {
  final day = dayTime(at).split(', ').first;
  return '$day, ${at.hour % 12 == 0 ? 12 : at.hour % 12}:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'AM' : 'PM'}';
}

/// What Baatu or Lyra says under something I saved. Null: nothing.
Widget? assistantCard(BuildContext context, Chat chat, Message m) {
  if (m.deleted || m.leaving) return null;
  final r = Assistant.reminderOf(m);
  if (r != null) return _Say(lyra: false, child: _ReminderCard(chat: chat, m: m, asks: r['at'] == null, repeats: r['rep'] == true));
  if (Assistant.isTask(m)) return _Say(lyra: false, child: _TaskRow(m: m));
  if (m.kind == MsgKind.doc || (m.kind == MsgKind.image && m.media?['fd'] != null)) return _Say(lyra: true, child: _FolderCard(m: m));
  return null;
}

class _Say extends StatelessWidget {
  final bool lyra;
  final Widget child;
  const _Say({required this.lyra, required this.child});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Padding(
      padding: const EdgeInsets.only(top: 3, bottom: 6, right: 40),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        AssistantMark(lyra: lyra),
        const SizedBox(width: 8),
        Flexible(
          child: Material(
            color: bc.inBubble,
            borderRadius: BorderRadius.circular(21),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(15, 9, 15, 0),
                child: Text(lyra ? 'Lyra' : 'Baatu', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: lyra ? (context.isDark ? const Color(0xFF8FC1C6) : _teal) : context.primary)),
              ),
              child,
            ]),
          ),
        ),
      ]),
    );
  }
}

Widget _tile(BuildContext context, IconData icon, {Color? color}) => Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(color: context.bc.raised, borderRadius: BorderRadius.circular(13)),
      child: Icon(icon, size: 22, color: color ?? context.primary),
    );

void _say(BuildContext context, String s) {
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
}

Future<void> _changeTime(BuildContext context, Chat chat, Message m) async {
  final n = DateTime.now();
  final at = await pickWhen(context, title: 'When should I remind you?', quick: [
    ('In 1 hour', n.add(const Duration(hours: 1))),
    if (n.hour < 17) ('This evening', DateTime(n.year, n.month, n.day, 18)),
    ('Tomorrow morning', DateTime(n.year, n.month, n.day + 1, 9)),
  ]);
  if (at == null) return;
  if (!await Assistant.setTime(chat, m, at) && context.mounted) _say(context, 'Saved. It is set as soon as you are online.');
}

Future<void> _reminderOptions(BuildContext context, Chat chat, Message m) async {
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sh) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.schedule_rounded), title: const Text('Change time'), onTap: () => Navigator.pop(sh, 'time')),
        ListTile(leading: const Icon(Icons.notifications_off_outlined), title: const Text('Remove reminder'), onTap: () => Navigator.pop(sh, 'off')),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (!context.mounted) return;
  if (pick == 'time') await _changeTime(context, chat, m);
  if (pick == 'off') await Assistant.removeReminder(m);
}

class _ReminderCard extends StatelessWidget {
  final Chat chat;
  final Message m;
  final bool asks, repeats;
  const _ReminderCard({required this.chat, required this.m, required this.asks, required this.repeats});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final at = Assistant.timeOf(m);
    final over = at != null && !at.isAfter(DateTime.now());
    final waiting = at != null && !over && !Assistant.willRing(m);
    final sub = at == null
        ? 'When? Tap to choose a time'
        : over
            ? '${reminderWhen(at)}, done'
            : waiting
                ? '${reminderWhen(at)}. Waiting for internet'
                : reminderWhen(at);
    return InkWell(
      onTap: () => at == null || over ? _changeTime(context, chat, m) : _reminderOptions(context, chat, m),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 7, 17, 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _tile(context, over ? Icons.alarm_on_rounded : Icons.alarm_rounded, color: over ? bc.muted : null),
          const SizedBox(width: 11),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(Assistant.titleOf(m), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w600, color: bc.text)),
              const SizedBox(height: 1),
              Text(sub, style: TextStyle(fontSize: 14, height: 1.3, color: at == null ? context.primary : bc.muted)),
              if (repeats) Text("I can't repeat a reminder yet, so this rings once.", style: TextStyle(fontSize: 13, height: 1.35, color: bc.muted)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  final Message m;
  const _TaskRow({required this.m});
  @override
  Widget build(BuildContext context) {
    final done = Assistant.isDone(m);
    final bc = context.bc;
    return InkWell(
      onTap: () => Assistant.setDone(m, !done),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13, 7, 17, 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(done ? Icons.check_circle_rounded : Icons.radio_button_off_rounded, size: 25, color: done ? context.primary : bc.muted),
          const SizedBox(width: 10),
          Flexible(child: Text(done ? 'Done' : 'Added to your tasks', style: TextStyle(fontSize: 16, color: bc.text))),
        ]),
      ),
    );
  }
}

const _icons = <String, IconData>{
  'bills': Icons.receipt_long_rounded,
  'ids': Icons.badge_outlined,
  'tickets': Icons.flight_rounded,
  'medical': Icons.medical_services_outlined,
  'money': Icons.account_balance_outlined,
  'work': Icons.school_outlined,
  'other': Icons.folder_outlined,
};

/// Choose the folder of a file or photo.
Future<void> pickFolder(BuildContext context, Message m) async {
  final id = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sh) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.fromLTRB(22, 0, 22, 6), child: Text('Which folder?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          for (final e in Assistant.folders.entries)
            ListTile(
              leading: Icon(_icons[e.key]),
              title: Text(e.value.$1),
              trailing: Assistant.folderOf(m) == e.key ? Icon(Icons.check_rounded, color: sh.primary) : null,
              onTap: () => Navigator.pop(sh, e.key),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    ),
  );
  if (id != null) Assistant.setFolder(m, id);
}

class _FolderCard extends StatelessWidget {
  final Message m;
  const _FolderCard({required this.m});
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final f = Assistant.folderOf(m);
    return InkWell(
      onTap: () => pickFolder(context, m),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 4, 15, 11),
        child: f == null
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("I can't tell from its name. Where does it go?", style: TextStyle(fontSize: 16, height: 1.35, color: bc.text)),
                const SizedBox(height: 2),
                Text('Choose a folder', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: context.primary)),
              ])
            : Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Saved in '),
                  TextSpan(text: Assistant.folders[f]!.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const TextSpan(text: '.'),
                ]),
                style: TextStyle(fontSize: 16, height: 1.35, color: bc.text)),
      ),
    );
  }
}

/// Everything of one kind in Saved Messages.
class AssistantView extends StatelessWidget {
  final Chat chat;
  final String tab;
  final Widget Function(Message) bubble;
  const AssistantView({super.key, required this.chat, required this.tab, required this.bubble});

  @override
  Widget build(BuildContext context) {
    final all = [for (final m in chat.messages) if (!m.deleted && !m.leaving) m];
    return switch (tab) {
      'reminders' => _reminders(context, all),
      'documents' => _documents(context, all),
      'tasks' => _tasks(context, all),
      _ => _important(context, all),
    };
  }

  Widget _head(BuildContext context, bool lyra, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
        child: Row(children: [
          AssistantMark(lyra: lyra),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(fontSize: 15, height: 1.35, color: context.bc.muted))),
        ]),
      );

  Widget _box(BuildContext context, List<Widget> rows) => Material(
        color: context.bc.surface,
        borderRadius: BorderRadius.circular(26),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, w) in rows.indexed) ...[if (i > 0) Divider(height: 1, color: context.bc.line), w],
        ]),
      );

  Widget _reminders(BuildContext context, List<Message> all) {
    final bc = context.bc;
    final now = DateTime.now();
    final list = [for (final m in all) if (Assistant.reminderOf(m) != null) m];
    if (list.isEmpty) return const EmptyState(icon: Icons.alarm_rounded, title: 'No reminders', hint: 'Write what and when, like “Pay the rent tomorrow at 10”.');
    final open = [for (final m in list) if (Assistant.timeOf(m)?.isAfter(now) ?? true) m]..sort((a, b) => (Assistant.timeOf(a) ?? now).compareTo(Assistant.timeOf(b) ?? now));
    final past = [for (final m in list) if (!open.contains(m)) m]..sort((a, b) => Assistant.timeOf(b)!.compareTo(Assistant.timeOf(a)!));
    Widget row(Message m) {
      final at = Assistant.timeOf(m);
      final old = past.contains(m);
      return ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 5, 12, 5),
        leading: _tile(context, old ? Icons.alarm_on_rounded : Icons.alarm_rounded, color: old ? bc.muted : null),
        title: Text(Assistant.titleOf(m), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: old ? bc.muted : bc.text)),
        subtitle: Text(at == null ? 'Choose a time' : '${reminderWhen(at)}${old || Assistant.willRing(m) ? '' : '. Waiting for internet'}', style: TextStyle(fontSize: 14, color: at == null ? context.primary : bc.muted)),
        onTap: () => at == null || old ? _changeTime(context, chat, m) : _reminderOptions(context, chat, m),
      );
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), children: [
      if (open.isNotEmpty) ...[_head(context, false, open.length == 1 ? '1 reminder coming up' : '${open.length} reminders coming up'), _box(context, [for (final m in open) row(m)])],
      if (past.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(6, 20, 6, 9), child: Text('Earlier', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: bc.muted))),
        _box(context, [for (final m in past.take(30)) row(m)]),
      ],
    ]);
  }

  Widget _tasks(BuildContext context, List<Message> all) {
    final bc = context.bc;
    final list = [for (final m in all) if (Assistant.isTask(m)) m];
    if (list.isEmpty) return const EmptyState(icon: Icons.check_circle_outline_rounded, title: 'No tasks', hint: 'What you write here is added as a task.');
    final open = [for (final m in list) if (!Assistant.isDone(m)) m];
    final done = [for (final m in list.reversed) if (Assistant.isDone(m)) m];
    Widget row(Message m) {
      final d = Assistant.isDone(m);
      return ListTile(
        contentPadding: const EdgeInsets.fromLTRB(16, 3, 6, 3),
        leading: Icon(d ? Icons.check_circle_rounded : Icons.radio_button_off_rounded, size: 26, color: d ? context.primary : bc.muted),
        title: Text(Assistant.titleOf(m), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: d ? bc.muted : bc.text, decoration: d ? TextDecoration.lineThrough : null)),
        trailing: IconButton(tooltip: 'Remove from tasks', icon: Icon(Icons.close_rounded, size: 19, color: bc.muted), onPressed: () => Assistant.setTask(m, false)),
        onTap: () => Assistant.setDone(m, !d),
      );
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), children: [
      _head(context, false, open.isEmpty ? 'Nothing left to do' : Assistant.nudgeTitle(open.length)),
      if (open.isNotEmpty) _box(context, [for (final m in open) row(m)]),
      if (done.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(6, 20, 6, 9), child: Text('Done', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: bc.muted))),
        _box(context, [for (final m in done.take(50)) row(m)]),
      ],
      const SizedBox(height: 16),
      const _NudgeSwitch(),
    ]);
  }

  Widget _important(BuildContext context, List<Message> all) {
    final list = [for (final m in all.reversed) if (m.starred) m];
    if (list.isEmpty) return const EmptyState(icon: Icons.star_outline_rounded, title: 'Nothing important yet', hint: 'Hold a message and tap Star to keep it here.');
    return ListView(reverse: true, padding: const EdgeInsets.all(12), children: [for (final m in list) bubble(m)]);
  }

  Widget _documents(BuildContext context, List<Message> all) {
    final bc = context.bc;
    final docs = [for (final m in all) if (Assistant.isDocument(m)) m];
    if (docs.isEmpty) return const EmptyState(icon: Icons.folder_outlined, title: 'No documents yet', hint: 'Send a file here and Lyra puts it in its folder.');
    final by = <String, List<Message>>{};
    for (final m in docs) {
      by.putIfAbsent(Assistant.folderOf(m) ?? '', () => []).add(m);
    }
    final sorted = docs.length - (by['']?.length ?? 0);
    Widget row(String id, String name, IconData icon) => ListTile(
          contentPadding: const EdgeInsets.fromLTRB(18, 7, 14, 7),
          leading: _tile(context, icon, color: context.isDark ? const Color(0xFF8FC1C6) : _teal),
          title: Text(name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: bc.text)),
          subtitle: Text(by[id]!.length == 1 ? '1 file' : '${by[id]!.length} files', style: TextStyle(fontSize: 14, color: bc.muted)),
          trailing: Icon(Icons.chevron_right_rounded, color: bc.muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderScreen(chat: chat, id: id, name: name))),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), children: [
      _head(context, true, sorted == 0 ? 'Choose folders for these and I keep them sorted' : sorted == 1 ? 'Lyra sorted 1 document' : 'Lyra sorted $sorted documents'),
      _box(context, [
        for (final e in Assistant.folders.entries)
          if (by.containsKey(e.key)) row(e.key, e.value.$1, _icons[e.key]!),
        if (by.containsKey('')) row('', 'Not sorted yet', Icons.help_outline_rounded),
      ]),
    ]);
  }
}

/// "Tell me at 7 in the evening."
class _NudgeSwitch extends StatefulWidget {
  const _NudgeSwitch();
  @override
  State<_NudgeSwitch> createState() => _NudgeSwitchState();
}

class _NudgeSwitchState extends State<_NudgeSwitch> {
  bool _on = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) => mounted ? setState(() => _on = p.getBool('nudge_off') != true) : null, onError: (_) => null);
  }

  @override
  Widget build(BuildContext context) => Material(type: MaterialType.transparency, child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        title: Text('Remind me of open tasks', style: TextStyle(fontSize: 15.5, color: context.bc.text)),
        subtitle: Text('Baatu tells you at 7 in the evening', style: TextStyle(fontSize: 13.5, color: context.bc.muted)),
        value: _on,
        onChanged: (v) async {
          setState(() => _on = v);
          final p = await SharedPreferences.getInstance();
          await p.setBool('nudge_off', !v);
          await Assistant.planNudge();
        },
      ));
}

class FolderScreen extends StatelessWidget {
  final Chat chat;
  final String id, name;
  const FolderScreen({super.key, required this.chat, required this.id, required this.name});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: AppState.instance,
        builder: (context, _) {
          final bc = context.bc;
          final list = [for (final m in chat.messages.reversed) if (Assistant.isDocument(m) && (Assistant.folderOf(m) ?? '') == id) m];
          return Scaffold(
            backgroundColor: bc.bg,
            appBar: AppBar(title: Text(name)),
            body: list.isEmpty
                ? const EmptyState(icon: Icons.folder_outlined, title: 'Nothing here', hint: 'Files you move here show up in this folder.')
                : ListView(padding: const EdgeInsets.symmetric(vertical: 6), children: [
                    for (final m in list)
                      ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(18, 4, 6, 4),
                        leading: m.kind == MsgKind.image && m.mediaPath != null && File(m.mediaPath!).existsSync()
                            ? ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(File(m.mediaPath!), width: 42, height: 42, fit: BoxFit.cover, cacheWidth: 130))
                            : _tile(context, m.kind == MsgKind.image ? Icons.photo_outlined : Icons.insert_drive_file_rounded),
                        title: Text(m.kind == MsgKind.image ? (m.text.trim().isEmpty ? 'Photo' : m.text.trim()) : (m.media?['name'] as String?) ?? 'Document', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text([if (m.media?['size'] is int) MediaFiles.size(m.media!['size'] as int), chatTime(m.time)].join(', ')),
                        trailing: IconButton(tooltip: 'Move to another folder', icon: Icon(Icons.drive_file_move_outline, color: bc.muted), onPressed: () => pickFolder(context, m)),
                        onTap: () => m.kind == MsgKind.image && m.mediaPath != null
                            ? PhotoViewerScreen.open(context, m.mediaPath, name)
                            : Navigator.of(context).push(MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: const Text('Document')), body: Center(child: DocContent(m: m, fg: bc.text))))),
                      ),
                  ]),
          );
        },
      );
}
