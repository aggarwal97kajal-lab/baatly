import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/api.dart';
import '../../data/day_profile.dart';
import '../../theme/app_theme.dart';
import '../../widgets/photo_viewer.dart';
import 'profile_photo.dart';

/// "6 AM", "9:30 PM"
String clockText(int m) {
  final h = m ~/ 60 % 24, r = m % 60;
  return '${h % 12 == 0 ? 12 : h % 12}${r == 0 ? '' : ':${r.toString().padLeft(2, '0')}'} ${h < 12 ? 'AM' : 'PM'}';
}

/// The profile photo changes by the time of day.
class DynamicProfileScreen extends StatefulWidget {
  final DayProfile? of;
  const DynamicProfileScreen({super.key, this.of});
  @override
  State<DynamicProfileScreen> createState() => _DynamicProfileScreenState();
}

class _DynamicProfileScreenState extends State<DynamicProfileScreen> {
  late final _d = widget.of ?? DayProfile.instance;
  String? _busy;

  @override
  void initState() {
    super.initState();
    if (widget.of == null) unawaited(_d.sync());
  }

  void _toast(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _run(String what, Future<void> Function() f) async {
    if (_busy != null) return;
    setState(() => _busy = what);
    try {
      await f();
    } catch (e) {
      _toast(e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't change it. Check your internet.");
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _options(DaySlot s) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6), child: Text(s.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
          if (s.photo != null) ListTile(leading: const Icon(Icons.visibility_outlined), title: const Text('View photo'), onTap: () => Navigator.pop(sh, 'view')),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Gallery'), onTap: () => Navigator.pop(sh, 'gallery')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Camera'), onTap: () => Navigator.pop(sh, 'camera')),
          ListTile(leading: const Icon(Icons.schedule_rounded), title: const Text('Change time'), subtitle: Text('${clockText(s.from)} to ${clockText(s.to)}'), onTap: () => Navigator.pop(sh, 'time')),
          if (s.photo != null) ListTile(leading: const Icon(Icons.person_outline_rounded), title: const Text('Show my usual photo'), onTap: () => Navigator.pop(sh, 'none')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    switch (pick) {
      case 'view':
        PhotoViewerScreen.open(context, s.photo, s.name);
      case 'none':
        await _run(s.name, () => _d.removePhoto(s));
      case 'time':
        Future<int?> ask(int m, String help) async {
          final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60), helpText: help);
          return t == null ? null : t.hour * 60 + t.minute;
        }
        final from = await ask(s.from, 'From');
        if (from == null || !mounted) return;
        final to = await ask(s.to, 'To');
        if (to == null) return;
        if (from == to) return _toast('The start and the end must be different');
        await _run(s.name, () => _d.setTimes(s, from, to));
      default:
        final path = await pickSquarePhoto(pick == 'camera' ? ImageSource.camera : ImageSource.gallery, _toast);
        if (path != null) await _run(s.name, () => _d.setPhoto(s, path));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Dynamic profile')),
      body: ListenableBuilder(
        listenable: _d,
        builder: (context, _) {
          final now = _d.current;
          return ListView(padding: const EdgeInsets.fromLTRB(16, 6, 16, 24), children: [
            Material(
              color: bc.surface,
              borderRadius: BorderRadius.circular(26),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                contentPadding: const EdgeInsets.fromLTRB(18, 6, 14, 6),
                title: const Text('Change my photo by time'),
                subtitle: Text('Switches by itself, even when your phone is off', style: TextStyle(color: bc.muted)),
                value: _d.on,
                onChanged: _busy != null ? null : (v) => _run('on', () => _d.setOn(v)),
              ),
            ),
            const SizedBox(height: 16),
            Opacity(
              opacity: _d.on ? 1 : 0.55,
              child: Material(
                color: bc.surface,
                borderRadius: BorderRadius.circular(26),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (i, s) in _d.slots.indexed) ...[
                    if (i > 0) Divider(height: 1, color: bc.line),
                    InkWell(
                      onTap: _busy != null ? null : () => _options(s),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
                        child: Row(children: [
                          SizedBox(
                            width: 58,
                            height: 58,
                            child: _busy == s.name
                                ? const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)))
                                : ClipOval(
                                    child: s.photo != null
                                        ? Image.file(File(s.photo!), fit: BoxFit.cover, cacheWidth: 200)
                                        : i == _d.slots.length - 1 && !_d.on
                                            ? Image.asset('assets/brand/sleeping.webp', fit: BoxFit.cover)
                                            : ColoredBox(color: bc.raised, child: Icon(Icons.add_a_photo_outlined, size: 22, color: context.primary)),
                                  ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s.name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: bc.text)),
                              const SizedBox(height: 1),
                              Text('${clockText(s.from)} to ${clockText(s.to)}', style: TextStyle(fontSize: 14, color: bc.muted)),
                              if (_d.on && s.photo == null) Text('Add a photo', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: context.primary)),
                              if (s == now) Text('On show now', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: context.primary)),
                            ]),
                          ),
                          Icon(Icons.chevron_right_rounded, color: bc.muted),
                        ]),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 16, 6, 0),
              child: Text(
                'Tap a row to choose its photo or time. When no photo is set, your usual one is shown. The same people see it as your profile photo.',
                style: TextStyle(fontSize: 14, height: 1.5, color: bc.muted),
              ),
            ),
          ]);
        },
      ),
    );
  }
}
