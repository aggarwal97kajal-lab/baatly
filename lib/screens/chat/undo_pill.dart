import '../../data/app_state.dart';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';

/// Under a message in its undo time: how long is left, and "Undo".
class UndoPill extends StatefulWidget {
  final Message m;
  final int of;
  final Future<void> Function() onUndo;
  const UndoPill({super.key, required this.m, required this.of, required this.onUndo});
  @override
  State<UndoPill> createState() => _UndoPillState();
}

class _UndoPillState extends State<UndoPill> with SingleTickerProviderStateMixin {
  // Not longer than the setting; longer when it was changed meanwhile.
  late final int _ms = max(widget.of * 1000, Messenger.undoLeft(widget.m).inMilliseconds);
  late final _c = AnimationController(vsync: this, duration: Duration(milliseconds: max(1, _ms)));
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _c.value = _ms == 0 ? 0 : Messenger.undoLeft(widget.m).inMilliseconds / _ms;
    _c.addStatusListener((s) {
      if (s == AnimationStatus.dismissed && mounted) setState(() {});
    });
    _c.reverse();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    if (!_busy && _c.value == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Material(
        color: bc.raised,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.onUndo();
                  if (mounted) setState(() => _busy = false);
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 8, 17, 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 28,
                height: 28,
                child: _busy
                    ? Padding(padding: const EdgeInsets.all(3), child: CircularProgressIndicator(strokeWidth: 2.6, color: context.primary))
                    : AnimatedBuilder(
                        animation: _c,
                        builder: (_, __) => Stack(alignment: Alignment.center, children: [
                          SizedBox(width: 26, height: 26, child: CircularProgressIndicator(value: _c.value, strokeWidth: 2.8, color: context.primary, backgroundColor: bc.line)),
                          Text('${(_c.value * _ms / 1000).ceil()}', style: TextStyle(fontSize: 12, height: 1, fontWeight: FontWeight.w600, color: bc.text, fontFeatures: const [FontFeature.tabularFigures()])),
                        ]),
                      ),
              ),
              const SizedBox(width: 9),
              Text('Undo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: bc.text)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Undo time" in Chats settings.
class UndoTimeScreen extends StatelessWidget {
  const UndoTimeScreen({super.key});

  static const choices = [0, 5, 10, 15];
  static String label(int s) => s == 0 ? 'Off' : '$s seconds';

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Undo time')),
      // Straight from the setting: a copy kept here was lost whenever the app redrew.
      body: ListenableBuilder(
        listenable: AppState.instance,
        builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 16),
            child: Text('A message you send waits this long. Until then you can take it back, and they never get it.', style: TextStyle(fontSize: 15, height: 1.45, color: bc.muted)),
          ),
          Material(
            color: bc.surface,
            borderRadius: BorderRadius.circular(26),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final (i, s) in choices.indexed) ...[
                if (i > 0) Divider(height: 1, color: bc.line),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                  title: Text(label(s), style: const TextStyle(fontSize: 16.5)),
                  trailing: Icon(s == AppState.instance.undoSeconds ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: s == AppState.instance.undoSeconds ? context.primary : bc.muted),
                  onTap: () => AppState.instance.toggle(() => AppState.instance.undoSeconds = s),
                ),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
            child: Text('Everything you send arrives that much later. It also goes out if you close BAATLY before the time is over.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
          ),
        ]),
      ),
    );
  }
}
