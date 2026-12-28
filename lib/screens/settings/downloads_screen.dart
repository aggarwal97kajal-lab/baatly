import 'package:flutter/material.dart';

import '../../data/downloads.dart';
import '../../data/media.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/states.dart';
import '../chat/chat_screen.dart';
import '../chat/chat_tools.dart';

/// Everything on its way to this phone: pause, go on, and what comes first.
class DownloadsScreen extends StatelessWidget {
  final Downloads? of;
  const DownloadsScreen({super.key, this.of});

  static IconData _icon(Message m) => switch (m.kind) {
        MsgKind.video => Icons.movie_rounded,
        MsgKind.image => Icons.photo_rounded,
        MsgKind.voice => Icons.audiotrack_rounded,
        _ => MediaFiles.ext('${m.media?['name'] ?? ''}').toLowerCase() == 'pdf' ? Icons.picture_as_pdf_rounded : Icons.insert_drive_file_rounded,
      };

  static String _name(Message m) {
    final n = '${m.media?['name'] ?? ''}'.trim();
    return n.isNotEmpty ? n : switch (m.kind) { MsgKind.video => 'Video', MsgKind.image => 'Photo', MsgKind.voice => 'Audio', _ => 'Document' };
  }

  Future<void> _more(BuildContext context, Downloads s, Download d) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(_name(d.m), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          if (s.first != d) ListTile(leading: Icon(Icons.keyboard_double_arrow_up_rounded, color: sh.primary), title: const Text('Download first'), subtitle: const Text('The others wait until it is here'), onTap: () => Navigator.pop(sh, 'first')),
          ListTile(leading: const Icon(Icons.wifi_rounded), title: Text(d.wifiOnly ? 'Also on mobile data' : 'Only on Wi-Fi'), onTap: () => Navigator.pop(sh, 'wifi')),
          ListTile(leading: const Icon(Icons.chat_bubble_outline_rounded), title: const Text('Show in chat'), onTap: () => Navigator.pop(sh, 'chat')),
          ListTile(leading: const Icon(Icons.close_rounded, color: Color(0xFFE5392F)), title: const Text('Cancel download', style: TextStyle(color: Color(0xFFE5392F))), onTap: () => Navigator.pop(sh, 'off')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!context.mounted) return;
    switch (pick) {
      case 'first':
        s.putFirst(d.m);
      case 'wifi':
        s.setWifiOnly(d.m, !d.wifiOnly);
      case 'chat':
        _open(context, d.m);
      case 'off':
        s.remove(d.m);
    }
  }

  static void _open(BuildContext context, Message m) {
    final c = chatOf(m);
    if (c != null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: c)));
  }

  @override
  Widget build(BuildContext context) {
    final s = of ?? Downloads.instance;
    final bc = context.bc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final list = s.list, done = s.done;
        final moving = list.where((d) => !d.paused && !d.failed).length;
        final left = list.fold<double>(0, (a, d) => a + d.size * (1 - d.part));
        Widget tile(Message m, String sub, Widget end, {double? bar, Color? barColor, bool first = false, VoidCallback? onTap}) => InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 13, 8, 13),
                child: Row(children: [
                  Container(width: 44, height: 44, decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(14)), child: Icon(_icon(m), size: 23, color: context.primary)),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: Text(_name(m), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: bc.text))),
                        if (first)
                          Container(
                            margin: const EdgeInsets.only(left: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: context.primary, borderRadius: BorderRadius.circular(9)),
                            child: Text('First', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.onPrimary)),
                          ),
                      ]),
                      const SizedBox(height: 1),
                      Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, color: bc.muted, fontFeatures: const [FontFeature.tabularFigures()])),
                      if (bar != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 9, right: 6),
                          child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: bar, minHeight: 5, color: barColor, backgroundColor: bc.raised)),
                        ),
                    ]),
                  ),
                  end,
                ]),
              ),
            );
        Widget box(List<Widget> rows) => Material(
              color: bc.surface,
              borderRadius: BorderRadius.circular(26),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [for (final (i, w) in rows.indexed) ...[if (i > 0) Divider(height: 1, color: bc.line), w]]),
            );
        return Scaffold(
          backgroundColor: bc.bg,
          appBar: AppBar(title: const Text('Downloads'), actions: [
            if (list.isNotEmpty) TextButton(onPressed: moving > 0 ? s.pauseAll : s.resumeAll, child: Text(moving > 0 ? 'Pause all' : 'Resume all')),
          ]),
          body: list.isEmpty && done.isEmpty
              ? const EmptyState(icon: Icons.download_rounded, title: 'Nothing is downloading', hint: 'Files above 4 MB show up here while they download.')
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                  if (list.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 0, 6, 11),
                      child: Text('${list.length == 1 ? '1 file' : '${list.length} files'}, ${MediaFiles.size(left.round())} left', style: TextStyle(fontSize: 14.5, color: bc.muted)),
                    ),
                    box([
                      for (final d in list)
                        // Its own bar moves without redrawing the list.
                        ValueListenableBuilder<double?>(
                          valueListenable: d.m.transfer,
                          builder: (context, _, __) {
                            final why = s.why(d);
                            final p = d.part.clamp(0.0, 1.0);
                            final amount = d.size == 0 ? '${(p * 100).floor()}%' : MediaFiles.partOf(d.size, p);
                            return tile(
                              d.m,
                              why == null ? '$amount${d.speed > 1024 ? ', ${MediaFiles.size(d.speed.round())}/s' : ''}' : p > 0 && (d.paused || d.failed) ? '$why, $amount' : why,
                              Row(mainAxisSize: MainAxisSize.min, children: [
                                IconButton(
                                  tooltip: d.paused || d.failed ? 'Resume' : 'Pause',
                                  icon: Icon(d.paused || d.failed ? Icons.play_arrow_rounded : Icons.pause_rounded, color: bc.text),
                                  onPressed: () => d.paused || d.failed ? s.resume(d.m) : s.pause(d.m),
                                ),
                                IconButton(tooltip: 'More', icon: Icon(Icons.more_vert_rounded, color: bc.muted), onPressed: () => _more(context, s, d)),
                              ]),
                              bar: p,
                              barColor: d.running ? context.primary : bc.muted,
                              first: d == s.first,
                              onTap: () => _more(context, s, d),
                            );
                          },
                        ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 13, 6, 0),
                      child: Text('Paused files above 16 MB go on from where they stopped. Smaller ones start again.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
                    ),
                  ],
                  if (done.isNotEmpty) ...[
                    Padding(padding: const EdgeInsets.fromLTRB(6, 22, 6, 9), child: Text('Done', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: bc.muted))),
                    box([
                      for (final m in done.take(20))
                        tile(m, MediaFiles.size((m.media?['size'] as num?)?.toInt() ?? 0), const Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.check_circle_rounded, color: Color(0xFF2E7D55))), onTap: () => _open(context, m)),
                    ]),
                  ],
                ]),
        );
      },
    );
  }
}
