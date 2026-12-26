import 'package:baatly_bubble/baatly_bubble.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config.dart';
import '../../data/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// After the update: what bubbles are, and Android's permission. Once.
Future<void> askForBubblesOnce(BuildContext context) async {
  if (!kPushEnabled || !AppState.instance.bubbles) return;
  try {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('bubbles_asked') == true || await BaatlyBubble.allowed()) return;
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    await p.setBool('bubbles_asked', true);
    if (!context.mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reply from anywhere'),
        content: const Text('A new message can float over other apps as a round photo. Tap it to read and reply without opening BAATLY.\n\nOn the next screen, find BAATLY and turn on "Display over other apps".'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
        ],
      ),
    );
    if (yes == true) await BaatlyBubble.ask();
  } catch (_) {}
}

class BubblesScreen extends StatefulWidget {
  const BubblesScreen({super.key});
  @override
  State<BubblesScreen> createState() => _BubblesScreenState();
}

class _BubblesScreenState extends State<BubblesScreen> with WidgetsBindingObserver {
  bool? _allowed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Android's settings: is it on now?
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final ok = await BaatlyBubble.allowed();
    if (mounted) setState(() => _allowed = ok);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance, bc = context.bc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Chat bubbles')),
        body: ListView(padding: const EdgeInsets.fromLTRB(0, 8, 0, 32), children: [
          if (s.bubbles && _allowed == false) ...[
            GroupCard(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('One step left', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: bc.text)),
                  const SizedBox(height: 6),
                  Text('Turn on "Display over other apps" for BAATLY.', style: TextStyle(fontSize: 15, height: 1.4, color: bc.muted)),
                  const SizedBox(height: 14),
                  FilledButton(onPressed: BaatlyBubble.ask, child: const Text('Turn on')),
                  const SizedBox(height: 14),
                  Text('Is the switch grey? Open App info, tap ⋮ at the top right, choose "Allow restricted settings", then come back here.', style: TextStyle(fontSize: 14, height: 1.4, color: bc.muted)),
                  const SizedBox(height: 4),
                  TextButton(onPressed: BaatlyBubble.appInfo, style: TextButton.styleFrom(padding: EdgeInsets.zero), child: const Text('Open App info')),
                ]),
              ),
            ]),
          ],
          GroupCard(children: [
            SwitchListTile(
              title: const Text('Chat bubbles'),
              subtitle: const Text('New messages in every chat float over other apps'),
              value: s.bubbles,
              onChanged: (v) {
                s.toggle(() => s.bubbles = v);
                if (!v) BaatlyBubble.clearAll();
              },
            ),
            SwitchListTile(
              title: const Text('Show message text'),
              subtitle: const Text('Also for notifications'),
              value: s.notifPreview,
              onChanged: s.bubbles ? (v) => s.toggle(() => s.notifPreview = v) : null,
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
            child: Text(
              'Locked and muted chats never get a bubble. Drag a bubble to the ✕ at the bottom to remove it.'
              '${s.appLock ? '\n\nApp lock is on, so a bubble opens BAATLY and asks for your fingerprint first.' : ''}'
              '\n\nNo bubbles while BAATLY is closed? On Xiaomi, Redmi, Vivo, Oppo and Realme phones also turn on Autostart for BAATLY in the phone settings.',
              style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted),
            ),
          ),
        ]),
      ),
    );
  }
}
