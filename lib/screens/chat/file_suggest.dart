import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../../data/file_finder.dart';
import '../../theme/app_theme.dart';
import 'message_tools.dart' show dayTime;

String fileSize(int b) => b <= 0 ? '' : b < 1024 * 1024 ? '${(b / 1024).ceil()} KB' : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
String _about(FoundFile f) => [dayTime(f.at).split(', ').first, fileSize(f.size)].where((x) => x.isNotEmpty).join(', ');

class FileMark extends StatelessWidget {
  final String ext;
  const FileMark({super.key, required this.ext});
  @override
  Widget build(BuildContext context) => Container(
        width: 42,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: switch (ext) { 'pdf' => const Color(0xFFB8402E), 'xls' || 'xlsx' || 'csv' || 'ods' => const Color(0xFF2E7D55), 'doc' || 'docx' || 'odt' || 'rtf' => const Color(0xFF2F6F8F), 'ppt' || 'pptx' || 'odp' => const Color(0xFFB0601A), _ => const Color(0xFF6E5F55) },
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text((ext.isEmpty ? 'file' : ext).toUpperCase(), maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
      );
}

/// Above the keyboard: files that fit what is being written. Nothing is sent from here.
class FileSuggestions extends StatelessWidget {
  final List<FoundFile> files;
  final void Function(FoundFile f) onAttach;
  final VoidCallback onClose;
  const FileSuggestions({super.key, required this.files, required this.onAttach, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(24), boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 18, offset: Offset(0, 4))]),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: Row(children: [
            Expanded(child: Text(files.length == 1 ? 'Is it this file?' : 'Is it one of these?', style: TextStyle(fontSize: 13.5, color: bc.muted))),
            IconButton(onPressed: onClose, tooltip: 'No', icon: Icon(Icons.close_rounded, size: 19, color: bc.muted)),
          ]),
        ),
        for (final f in files)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 9),
            child: Row(children: [
              FileMark(ext: f.ext),
              const SizedBox(width: 11),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(f.ext.isEmpty ? f.name : f.name.substring(0, f.name.length - f.ext.length - 1), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(height: 1.25, fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.text)),
                  Text(_about(f), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: bc.muted)),
                ]),
              ),
              const SizedBox(width: 6),
              IconButton(onPressed: () => previewFile(context, f, onAttach: () => onAttach(f)), tooltip: 'Preview', icon: Icon(Icons.visibility_outlined, size: 22, color: bc.text)),
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 15)), onPressed: () => onAttach(f), child: const Text('Attach')),
            ]),
          ),
      ]),
    );
  }
}

/// The chosen file, waiting in the typing box for Send.
class AttachedFile extends StatelessWidget {
  final FoundFile file;
  final VoidCallback onRemove;
  const AttachedFile({super.key, required this.file, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(9, 8, 2, 8),
      decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        FileMark(ext: file.ext),
        const SizedBox(width: 11),
        Expanded(
          child: InkWell(
            onTap: () => previewFile(context, file),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.text)),
              Text('Goes with your message', style: TextStyle(fontSize: 13, color: bc.muted)),
            ]),
          ),
        ),
        IconButton(onPressed: onRemove, tooltip: 'Remove file', icon: Icon(Icons.close_rounded, size: 20, color: bc.muted)),
      ]),
    );
  }
}

Future<void> previewFile(BuildContext context, FoundFile f, {VoidCallback? onAttach}) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _Preview(file: f, onAttach: onAttach),
    );

class _Preview extends StatefulWidget {
  final FoundFile file;
  final VoidCallback? onAttach;
  const _Preview({required this.file, this.onAttach});
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  FoundFile get f => widget.file;
  String? _path, _page, _text;
  List<List<String>>? _rows;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      if (f.size < 60 * 1024 * 1024) _path = await FileFinder.instance.bring(f, toSend: false);
      final p = _path;
      if (p != null) {
        if (f.ext == 'pdf') {
          final dir = Directory('${Directory.systemTemp.path}/look');
          await dir.create(recursive: true);
          _page = await PickedFolders.page(p, '${dir.path}/page_${DateTime.now().microsecondsSinceEpoch}.png');
        } else if (const {'jpg', 'jpeg', 'png'}.contains(f.ext)) {
          _page = p;
        } else if (const {'xlsx', 'csv'}.contains(f.ext)) {
          _rows = await Isolate.run(() => tableRows(p));
        } else if (const {'txt', 'json', 'xml'}.contains(f.ext)) {
          final r = await File(p).open();
          _text = String.fromCharCodes((await r.read(4000))).trim();
          await r.close();
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _done = true);
  }

  Widget _inside(BuildContext context) {
    final bc = context.bc;
    if (!_done) return const SizedBox(height: 180, child: Center(child: CircularProgressIndicator()));
    if (_page != null) return ClipRRect(borderRadius: BorderRadius.circular(18), child: Image.file(File(_page!), width: double.infinity, fit: BoxFit.fitWidth, cacheWidth: 1000));
    final rows = _rows;
    if (rows != null) {
      return Container(
        decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder(horizontalInside: BorderSide(color: bc.line, width: 0.8)),
            children: [
              for (final (i, r) in rows.indexed)
                TableRow(children: [
                  for (final c in r)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(c, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: double.tryParse(c) == null ? TextAlign.left : TextAlign.right, style: TextStyle(fontSize: 14.5, color: bc.text, fontWeight: i == 0 ? FontWeight.w600 : FontWeight.w400)),
                      ),
                    ),
                ]),
            ],
          ),
        ),
      );
    }
    if (_text != null) {
      return Container(width: double.infinity, padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(20)), child: Text(_text!, maxLines: 14, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.45, color: bc.text)));
    }
    return Padding(padding: const EdgeInsets.symmetric(vertical: 34), child: Center(child: Text(_path == null ? "This file can't be opened now" : 'No preview for this kind of file', style: TextStyle(color: bc.muted))));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              FileMark(ext: f.ext),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: bc.text)),
                  Text(_about(f), style: TextStyle(fontSize: 13.5, color: bc.muted)),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            Flexible(child: SingleChildScrollView(child: _inside(context))),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _path == null
                      ? null
                      : () async {
                          final r = await OpenFilex.open(_path!);
                          if (r.type != ResultType.done && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No app found to open ${f.ext.toUpperCase()} files')));
                        },
                  child: const Text('Open'),
                ),
              ),
              if (widget.onAttach != null) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onAttach!();
                    },
                    child: const Text('Attach'),
                  ),
                ),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Settings › Chats › Suggest files.
class SuggestFilesScreen extends StatefulWidget {
  const SuggestFilesScreen({super.key});
  @override
  State<SuggestFilesScreen> createState() => _SuggestFilesScreenState();
}

class _SuggestFilesScreenState extends State<SuggestFilesScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(FileFinder.instance.look(force: true));
  }

  @override
  Widget build(BuildContext context) {
    final ff = FileFinder.instance, bc = context.bc;
    return Scaffold(
      appBar: AppBar(title: const Text('Suggest files')),
      body: ListenableBuilder(
        listenable: ff,
        builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(18, 10, 18, 30), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 18),
            child: Text('Write "sending the balance sheet" in a chat, and files with that name show up above the keyboard. BAATLY looks only where you allow it, and the names stay on this phone.', style: TextStyle(fontSize: 15.5, height: 1.45, color: bc.muted)),
          ),
          Material(
            color: bc.surface,
            borderRadius: BorderRadius.circular(26),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              SwitchListTile(
                secondary: const Icon(Icons.forum_outlined),
                title: const Text('Files from your chats'),
                subtitle: const Text('Sent and received in BAATLY. Not from locked chats'),
                value: ff.fromChats,
                onChanged: ff.setFromChats,
              ),
              for (final f in ff.folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(ff.lost(f.uri) ? "Can't look here any more. Remove it and add it again" : ff.count(f.uri) == null ? 'Looking…' : ff.count(f.uri) == 1 ? '1 file' : '${ff.count(f.uri)} files'),
                  trailing: IconButton(tooltip: 'Remove folder', icon: Icon(Icons.close_rounded, color: bc.muted), onPressed: () => ff.removeFolder(f.uri)),
                ),
              ListTile(leading: Icon(Icons.create_new_folder_outlined, color: context.primary), title: Text('Add a folder', style: TextStyle(color: context.primary, fontWeight: FontWeight.w600)), onTap: ff.addFolder),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 18, 6, 0),
            child: Text("Android doesn't let any app choose the whole Downloads folder. A folder inside it works, and so does Documents.", style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
          ),
        ]),
      ),
    );
  }
}
