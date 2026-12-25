import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// First-launch tour: highlights the main buttons one by one, only once.
final tourCamera = GlobalKey();
final tourMenu = GlobalKey();
final tourNewChat = GlobalKey();
final tourNav = List.generate(4, (_) => GlobalKey());

Future<void> showTourOnce(BuildContext context) async {
  final SharedPreferences p;
  try {
    p = await SharedPreferences.getInstance();
  } catch (_) {
    return; // storage unavailable (tests)
  }
  // Skip if another screen is on top (e.g. opened from a notification): next launch.
  if (p.getBool('tour_done') == true || !context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
  await p.setBool('tour_done', true);
  if (!context.mounted) return;
  await showGeneralDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    pageBuilder: (_, __, ___) => const _Tour(),
  );
}

class _Tour extends StatefulWidget {
  const _Tour();
  @override
  State<_Tour> createState() => _TourState();
}

class _TourState extends State<_Tour> {
  int _i = 0;

  static final _steps = <(GlobalKey, String, String)>[
    (tourNewChat, 'New chat', 'Start a chat or create a group.'),
    (tourCamera, 'Camera', 'Take a photo and send it to your chats.'),
    (tourMenu, 'Menu', 'Settings, new list, broadcast and QR scan. Change your chat wallpaper in Settings.'),
    (tourNav[0], 'Chats', 'All your conversations. Hold a photo to preview a chat without opening it.'),
    (tourNav[1], 'Status', 'Share and view status updates.'),
    (tourNav[2], 'Calls', 'Voice and video call history.'),
    (tourNav[3], 'Community', 'Keep related groups together.'),
  ];

  @override
  Widget build(BuildContext context) {
    final step = _steps[_i];
    final box = step.$1.currentContext?.findRenderObject() as RenderBox?;
    final size = MediaQuery.of(context).size;
    final hole = box != null && box.hasSize ? (box.localToGlobal(Offset.zero) & box.size).inflate(6) : Rect.zero;
    final below = hole.center.dy < size.height / 2;
    final last = _i == _steps.length - 1;
    return Stack(children: [
      Positioned.fill(child: CustomPaint(painter: _Spotlight(hole))),
      Positioned(
        left: 20,
        right: 20,
        top: below ? hole.bottom + 14 : null,
        bottom: below ? null : size.height - hole.top + 14,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 10, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(step.$2, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(step.$3),
              Row(children: [
                Text('${_i + 1}/${_steps.length}'),
                const Spacer(),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Skip')),
                TextButton(onPressed: () => last ? Navigator.pop(context) : setState(() => _i++), child: Text(last ? 'Done' : 'Next')),
              ]),
            ]),
          ),
        ),
      ),
    ]);
  }
}

class _Spotlight extends CustomPainter {
  final Rect hole;
  _Spotlight(this.hole);

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(hole, const Radius.circular(22));
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(r),
      Paint()..color = Colors.black.withOpacity(0.75),
    );
    canvas.drawRRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _Spotlight old) => old.hole != hole;
}
