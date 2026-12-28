import 'chat_tools.dart';
import '../../widgets/states.dart';
import 'package:gal/gal.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';

import '../../data/app_state.dart';
import '../../data/capsules.dart';
import '../../data/media.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/photo_viewer.dart';
import 'capsule_animation.dart';
import 'media_widgets.dart';
import 'rewind_screen.dart' show longDate;

String _clock(DateTime t) => '${hhmm(t)} ${t.hour < 12 ? 'AM' : 'PM'}';

/// "8 November 2027", with the time when it isn't midnight.
String capsuleDate(DateTime t) => t.hour == 0 && t.minute == 0 ? longDate(t) : '${longDate(t)}, ${_clock(t)}';

String _inside(Map<String, dynamic> md) {
  String? part(String k, String one, String many) {
    final n = (md[k] as num?)?.toInt() ?? 0;
    return n == 0 ? null : '$n ${n == 1 ? one : many}';
  }

  return [
    part('np', 'photo', 'photos'),
    part('nv', 'video', 'videos'),
    part('na', 'voice note', 'voice notes'),
    if (((md['nt'] as num?) ?? 0) > 0) 'a message',
  ].whereType<String>().join(' · ');
}

/// New capsule: name, photos / videos, voice note, message and the date it opens.
class CapsuleCreateScreen extends StatefulWidget {
  const CapsuleCreateScreen({super.key});
  @override
  State<CapsuleCreateScreen> createState() => _CapsuleCreateScreenState();
}

class _CapsuleCreateScreenState extends State<CapsuleCreateScreen> {
  final _title = TextEditingController();
  final _note = TextEditingController();
  final _items = <CapsuleItem>[];
  final _rec = AudioRecorder();
  DateTime? _at;
  DateTime? _recSince;
  Timer? _tick;
  bool _busy = false;

  @override
  void dispose() {
    _tick?.cancel();
    _title.dispose();
    _note.dispose();
    unawaited(_rec.dispose());
    super.dispose();
  }

  void _toast(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  int get _room => Capsules.maxItems - _items.length;

  Future<void> _pick() async {
    if (_room <= 0) return _toast('A capsule holds up to ${Capsules.maxItems} files');
    try {
      final files = await ImagePicker().pickMultipleMedia(maxWidth: 1600, imageQuality: 85);
      if (files.length > _room) _toast('A capsule holds up to ${Capsules.maxItems} files');
      for (final f in files.take(_room)) {
        if (await File(f.path).length() > Capsules.maxFile) {
          _toast('Files up to 60 MB can go in a capsule');
          continue;
        }
        _items.add(CapsuleItem(MediaFiles.mime(f.name).startsWith('video') ? MsgKind.video : MsgKind.image, f.path));
      }
      if (mounted) setState(() {});
    } catch (_) {
      _toast("Couldn't open your gallery");
    }
  }

  Future<void> _record() async {
    final since = _recSince;
    if (since != null) {
      _tick?.cancel();
      final path = await _rec.stop();
      final secs = DateTime.now().difference(since).inSeconds;
      if (!mounted) return;
      setState(() {
        _recSince = null;
        if (path != null && secs >= 1) _items.add(CapsuleItem(MsgKind.voice, path, seconds: secs));
      });
      return;
    }
    if (_room <= 0) return _toast('A capsule holds up to ${Capsules.maxItems} files');
    try {
      if (!await _rec.hasPermission()) return _toast('Allow microphone to record voice notes');
      final path = '${(await MediaFiles.dir()).path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 22050, numChannels: 1), path: path);
      if (!mounted) return;
      setState(() => _recSince = DateTime.now());
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } catch (_) {
      _toast("Couldn't start recording");
    }
  }

  Future<void> _date() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      helpText: 'Opens on',
      initialDate: _at ?? now.add(const Duration(days: 1)),
      firstDate: DateUtils.dateOnly(now),
      lastDate: DateTime(now.year + 20, now.month, now.day),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, helpText: 'At what time?', initialTime: const TimeOfDay(hour: 0, minute: 0));
    if (t == null || !mounted) return;
    final at = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (!at.isAfter(DateTime.now().add(const Duration(minutes: 1)))) return _toast('Choose a time in the future');
    setState(() => _at = at);
  }

  bool get _ready => _title.text.trim().isNotEmpty && _at != null && _recSince == null && (_items.isNotEmpty || _note.text.trim().isNotEmpty);

  Future<void> _lock() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Lock this capsule?'),
        content: Text('Nobody can open it before ${capsuleDate(_at!)}, not even you. Keep your own copy of the photos: a capsule is lost if both phones are lost or BAATLY is removed without a backup.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Lock')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final md = await Capsules.create(
        title: _title.text.trim(),
        note: _note.text.trim(),
        items: _items,
        openAt: _at!,
      );
      // The card goes into the chat now; locking and uploading carry on behind it.
      if (mounted) return Navigator.pop(context, md);
    } catch (_) {
      _toast("Couldn't read one of these files. Remove it and try again.");
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final at = _at;
    final since = _recSince;
    Widget row(IconData i, String label, {String? sub, Widget? trailing, VoidCallback? onTap, Color? color}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: bc.surface,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(i, color: color ?? context.primary),
              title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: sub == null ? null : Text(sub),
              trailing: trailing,
              onTap: onTap,
            ),
          ),
        );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('New capsule')),
        body: SafeArea(
          child: AbsorbPointer(
            absorbing: _busy,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              TextField(
                controller: _title,
                maxLength: 40,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Name', hintText: 'Diwali 2026'),
              ),
              const SizedBox(height: 6),
              if (_items.any((x) => x.kind != MsgKind.voice)) ...[
                GridView.count(
                  crossAxisCount: 4,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final it in _items.where((x) => x.kind != MsgKind.voice).toList())
                      Stack(fit: StackFit.expand, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: it.kind == MsgKind.image
                              ? Image.file(File(it.path), cacheWidth: 300, fit: BoxFit.cover)
                              : ColoredBox(color: bc.raised, child: Icon(Icons.videocam_rounded, color: bc.muted)),
                        ),
                        Positioned(
                          top: 2,
                          right: 2,
                          child: GestureDetector(
                            onTap: () => setState(() => _items.remove(it)),
                            child: const CircleAvatar(radius: 12, backgroundColor: Colors.black54, child: Icon(Icons.close_rounded, size: 15, color: Colors.white)),
                          ),
                        ),
                      ]),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              row(Icons.add_photo_alternate_outlined, 'Add photos and videos', onTap: _pick),
              for (final it in _items.where((x) => x.kind == MsgKind.voice).toList())
                row(Icons.graphic_eq_rounded, 'Voice note · ${MediaFiles.fmtDur(it.seconds)}',
                    trailing: IconButton(tooltip: 'Remove', onPressed: () => setState(() => _items.remove(it)), icon: const Icon(Icons.close_rounded))),
              row(
                since == null ? Icons.mic_none_rounded : Icons.stop_circle_rounded,
                since == null ? 'Record a voice note' : 'Recording ${MediaFiles.fmtDur(DateTime.now().difference(since).inSeconds)} · tap to stop',
                color: since == null ? null : const Color(0xFFE5484D),
                onTap: _record,
              ),
              TextField(
                controller: _note,
                maxLength: 2000,
                minLines: 3,
                maxLines: 8,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Message for that day', alignLabelWithHint: true),
              ),
              const SizedBox(height: 6),
              row(Icons.event_rounded, at == null ? 'Choose when it opens' : capsuleDate(at), sub: at == null ? null : 'Opens on', onTap: _date),
              const SizedBox(height: 10),
              FilledButton(onPressed: _ready && !_busy ? _lock : null, child: const Text('Lock capsule')),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The card in the chat: locked, ready to open, or open.
class CapsuleContent extends StatefulWidget {
  final Message m;
  final Color fg;
  final Color accent;
  const CapsuleContent({super.key, required this.m, required this.fg, required this.accent});
  @override
  State<CapsuleContent> createState() => _CapsuleContentState();
}

class _CapsuleContentState extends State<CapsuleContent> {
  bool _busy = false;

  Future<void> _tap() async {
    final m = widget.m;
    var first = false; // the opening plays only the first time
    final messenger = ScaffoldMessenger.of(context);
    if (!Capsules.isOpen(m)) {
      if (Capsules.needsSealing(m)) {
        messenger.showSnackBar(const SnackBar(content: Text('This capsule is still being locked')));
        return;
      }
      final at = Capsules.opensAt(m);
      if (DateTime.now().isBefore(at)) {
        messenger.showSnackBar(SnackBar(content: Text('This capsule opens on ${capsuleDate(at)}')));
        return;
      }
      if (_busy) return;
      setState(() => _busy = true);
      final problem = await Capsules.open(m);
      if (!mounted) return;
      setState(() => _busy = false);
      if (problem != null) {
        messenger.showSnackBar(SnackBar(content: Text(problem)));
        return;
      }
      first = true;
    }
    if (!mounted) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CapsuleViewScreen(m: m))));
    if (!first) return;
    // Over the opened page, so photos go on unlocking behind it.
    final o = (m.media?['open'] as Map?) ?? {};
    await CapsuleAnimation.play(context, lock: false, title: '${m.media?['title'] ?? ''}', date: longDate(m.time), pieces: CapsulePiece.from(o['items'] as List? ?? [], '${o['note'] ?? ''}'));
  }

  @override
  Widget build(BuildContext context) {
    final md = widget.m.media ?? {};
    final at = Capsules.opensAt(widget.m);
    final open = Capsules.isOpen(widget.m);
    final ready = !DateTime.now().isBefore(at);
    final sealing = Capsules.needsSealing(widget.m);
    return ValueListenableBuilder<double?>(valueListenable: widget.m.transfer, builder: (context, p, _) => InkWell(
      onTap: _tap,
      child: SizedBox(
        width: chatWidth(context, 0.62),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(open || ready ? Icons.lock_open_rounded : Icons.lock_clock_rounded, size: 40, color: widget.accent),
            const SizedBox(height: 6),
            Text((md['title'] as String?) ?? 'Capsule', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: widget.fg)),
            Text(_inside(md), textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: widget.fg.withOpacity(0.75))),
            const SizedBox(height: 8),
            Text(
              sealing
                  ? (widget.m.busy ? (p == null ? 'Locking…' : 'Locking… ${(p * 100).round()}%') : 'Waiting for internet to lock')
                  : _busy ? 'Opening…' : (open ? 'Tap to view' : (ready ? 'Tap to open' : 'Opens ${capsuleDate(at)}')),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: widget.accent),
            ),
          ]),
        ),
      ),
    ));
  }
}

/// Saves one thing from a capsule: photos and videos to the gallery, a voice
/// note wherever the user chooses. True when it was saved.
Future<bool> _save(Map<String, dynamic> x, String title) async {
  final path = x['p'] as String;
  if (x['t'] == 'voice') {
    final name = '${title.replaceAll(RegExp(r'[^\w\- ]+'), '').trim()} voice note.m4a'.trim();
    return await FilePicker.platform.saveFile(fileName: name, bytes: await File(path).readAsBytes()) != null;
  }
  if (!await Gal.hasAccess(toAlbum: true)) await Gal.requestAccess(toAlbum: true);
  x['t'] == 'video' ? await Gal.putVideo(path, album: 'BAATLY') : await Gal.putImage(path, album: 'BAATLY');
  return true;
}

Future<void> _saveAll(BuildContext context, List<Map<String, dynamic>> items, String title) async {
  final messenger = ScaffoldMessenger.of(context);
  var saved = 0, failed = 0;
  for (final x in items) {
    try {
      if (await _save(x, title)) saved++;
    } catch (_) {
      failed++;
    }
  }
  if (saved == 0 && failed == 0) return; // closed the "save as" window
  messenger.showSnackBar(SnackBar(
    content: Text(failed > 0
        ? (saved == 0 ? "Couldn't save. Check the phone's storage and photo permission." : 'Saved $saved, $failed could not be saved')
        : items.length == 1
            ? (items.first['t'] == 'voice' ? 'Voice note saved' : 'Saved to gallery')
            : 'Saved $saved files'),
  ));
}

/// Everything that was inside.
class CapsuleViewScreen extends StatelessWidget {
  final Message m;
  const CapsuleViewScreen({super.key, required this.m});

  // Files appear as they unlock.
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: AppState.instance, builder: (context, _) => _page(context));

  Widget _page(BuildContext context) {
    final bc = context.bc;
    final title = (m.media?['title'] as String?) ?? 'Capsule';
    final open = (m.media?['open'] as Map?)?.cast<String, dynamic>() ?? {};
    final items = [for (final x in (open['items'] as List? ?? [])) if ((x as Map)['gone'] != true && (x['p'] == null || File(x['p'] as String).existsSync())) x.cast<String, dynamic>()];
    final note = open['note'] as String? ?? '';
    final lost = (open['items'] as List? ?? []).where((x) => (x as Map)['gone'] == true).length + ((open['lost'] as num?)?.toInt() ?? 0);
    final seen = items.where((x) => x['t'] != 'voice').toList();
    final here = items.where((x) => x['p'] != null).toList();
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [
        if (here.length > 1) IconButton(tooltip: 'Save all', icon: const Icon(Icons.download_rounded), onPressed: () => sharingIsOff(context, chatOf(m)) ? null : _saveAll(context, here, title)),
      ]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Locked on ${longDate(m.time)}', style: TextStyle(color: bc.muted)),
          const SizedBox(height: 14),
          if (note.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(18)),
              child: SelectableText(note, style: TextStyle(fontSize: 16, height: 1.45, color: bc.text)),
            ),
          GridView.count(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              for (final x in seen)
                if (x['p'] == null)
                  ClipRRect(borderRadius: BorderRadius.circular(18), child: ColoredBox(color: bc.raised, child: const Center(child: CircularProgressIndicator())))
                else
                GestureDetector(
                  onTap: () => x['t'] == 'video'
                      ? Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoPlayerScreen(path: x['p'] as String)))
                      : PhotoViewerScreen.open(context, x['p'] as String, title),
                  child: Stack(fit: StackFit.expand, children: [
                    ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: x['t'] == 'video'
                        ? ColoredBox(color: bc.raised, child: Icon(Icons.play_circle_fill_rounded, size: 48, color: context.primary))
                        : Image.file(File(x['p'] as String), cacheWidth: 700, fit: BoxFit.cover),
                    ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: IconButton.filled(
                        tooltip: 'Save to gallery',
                        style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                        icon: const Icon(Icons.download_rounded, size: 20),
                        onPressed: () => sharingIsOff(context, chatOf(m)) ? null : _saveAll(context, [x], title),
                      ),
                    ),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 12),
          for (final (i, x) in items.where((x) => x['t'] == 'voice' && x['p'] != null).indexed)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                Expanded(child: VoiceContent(
                m: Message(
                  id: '${m.id}_v$i',
                  text: '',
                  fromMe: false,
                  time: m.time,
                  kind: MsgKind.voice,
                  voiceSeconds: (x['dur'] as num?)?.toInt() ?? 0,
                  mediaPath: x['p'] as String,
                  media: {'type': 'voice', 'name': 'voice.m4a', 'dur': (x['dur'] as num?)?.toInt() ?? 0},
                ),
                fg: bc.text,
                accent: context.primary,
              )),
                IconButton(tooltip: 'Save voice note', icon: const Icon(Icons.download_rounded), onPressed: () => sharingIsOff(context, chatOf(m)) ? null : _saveAll(context, [x], title)),
              ]),
            ),
          if (lost > 0)
            Text(lost == 1 ? '1 file never reached this phone and is no longer available.' : '$lost files never reached this phone and are no longer available.', style: TextStyle(color: bc.muted)),
        ]),
      ),
    );
  }
}
