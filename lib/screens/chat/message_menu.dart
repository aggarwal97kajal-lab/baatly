import '../../data/app_state.dart';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';

/// One line in the menu of a held message.
class MessageAction {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;
  /// Greyed out with a lock; [onTap] says why.
  final bool locked;
  const MessageAction(this.icon, this.label, this.onTap, {this.danger = false, this.locked = false});
}

/// Holding a message: everything else goes soft, the message stays, with
/// reactions above it and what you can do with it below.
Future<void> showMessageMenu(
  BuildContext context, {
  required RenderBox box,
  required bool mine,
  required Widget bubble,
  required String? reaction,
  required ValueChanged<String> onReact,
  required List<MessageAction> Function() options,
}) async {
  final actions = options();
  final at = box.localToGlobal(Offset.zero);
  final size = box.size;
  final theme = Theme.of(context);
  final run = await showGeneralDialog<VoidCallback>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    transitionDuration: Mitti.fast,
    transitionBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    pageBuilder: (page, anim, _) => Theme(
      data: theme,
      child: Builder(builder: (context) {
        final bc = context.bc;
        final mq = MediaQuery.of(context);
        const rowH = 48.0, barH = 56.0, gap = 8.0;
        final top = mq.padding.top + 8;
        final room = mq.size.height - top - mq.padding.bottom - 12;
        final menuH = math.min(actions.length * rowH, room * 0.62);
        final bubbleH = math.min(size.height, math.max(40.0, room - barH - menuH - gap * 2));
        final total = barH + bubbleH + menuH + gap * 2;
        final y = (at.dy - barH - gap).clamp(top, math.max(top, top + room - total)).toDouble();
        final side = mine ? Alignment.centerRight : Alignment.centerLeft;
        final edge = BoxDecoration(
          color: bc.menu.withOpacity(0.96),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: context.isDark ? const Color(0x24FFFFFF) : bc.line, width: 0.8),
        );
        return Stack(children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.pop(page),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: ColoredBox(color: context.isDark ? const Color(0x8C000000) : const Color(0x66FFFFFF)),
              ),
            ),
          ),
          Positioned(
            top: y,
            left: 14,
            right: 14,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Align(
                alignment: side,
                child: ScaleTransition(
                  alignment: side,
                  scale: Tween(begin: 0.8, end: 1.0).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutBack)),
                  child: FittedBox(
                    child: Container(
                      height: barH,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: edge.copyWith(borderRadius: BorderRadius.circular(barH / 2)),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          for (final e in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
                            InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => Navigator.pop(page, () => onReact(e)),
                              child: Container(
                                width: 44,
                                height: 44,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(shape: BoxShape.circle, color: reaction == e ? bc.text.withOpacity(0.16) : null),
                                child: Text(e, style: const TextStyle(fontSize: 27, height: 1.2)),
                              ),
                            ),
                          InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () async {
                              final e = await _anyEmoji(context);
                              if (e != null && page.mounted) Navigator.pop(page, () => onReact(e));
                            },
                            child: Container(
                              width: 38,
                              height: 38,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              decoration: BoxDecoration(shape: BoxShape.circle, color: bc.text.withOpacity(0.12)),
                              child: Icon(Icons.add_rounded, size: 22, color: bc.text),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: gap),
              Align(
                alignment: side,
                child: SizedBox(
                  width: math.min(size.width + 1, mq.size.width - 28),
                  height: bubbleH,
                  // A long message can be scrolled here instead of pushing the menu away.
                  child: SingleChildScrollView(child: Material(type: MaterialType.transparency, child: IgnorePointer(child: bubble))),
                ),
              ),
              const SizedBox(height: gap),
              Align(
                alignment: side,
                child: Container(
                  width: 256,
                  height: menuH,
                  clipBehavior: Clip.antiAlias,
                  decoration: edge,
                  child: Material(
                    type: MaterialType.transparency,
                    child: ListenableBuilder(listenable: AppState.instance, builder: (_, __) {
                      final actions = options(); // sharing may be stopped while this is open
                      return ListView.builder(
                      padding: EdgeInsets.zero,
                      itemExtent: rowH,
                      itemCount: actions.length,
                      itemBuilder: (_, i) {
                        final a = actions[i];
                        final c = a.danger ? const Color(0xFFFF6B5E) : a.locked ? bc.text.withOpacity(0.38) : bc.text;
                        return InkWell(
                          onTap: () => Navigator.pop(page, a.onTap),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            decoration: i == 0 ? null : BoxDecoration(border: Border(top: BorderSide(color: bc.text.withOpacity(0.09), width: 0.8))),
                            child: Row(children: [
                              Expanded(child: Text(a.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: c))),
                              Icon(a.locked ? Icons.lock_outline_rounded : a.icon, size: 21, color: c),
                            ]),
                          ),
                        );
                      },
                    );
                    }),
                  ),
                ),
              ),
            ]),
          ),
        ]);
      }),
    ),
  );
  run?.call();
}

Future<String?> _anyEmoji(BuildContext context) => showModalBottomSheet<String>(
      context: context,
      builder: (s) => SafeArea(
        child: SizedBox(
          height: 320,
          child: EmojiPicker(
            onEmojiSelected: (_, em) => Navigator.pop(s, em.emoji),
            config: Config(
              height: 320,
              emojiViewConfig: EmojiViewConfig(backgroundColor: context.bc.surface, columns: 8, emojiSizeMax: 28),
              categoryViewConfig: CategoryViewConfig(backgroundColor: context.bc.surface, indicatorColor: context.primary, iconColorSelected: context.primary),
              bottomActionBarConfig: const BottomActionBarConfig(enabled: false),
            ),
          ),
        ),
      ),
    );
