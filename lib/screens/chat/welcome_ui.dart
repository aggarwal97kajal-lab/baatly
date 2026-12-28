import 'package:flutter/material.dart';

import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/states.dart';
import 'links.dart';

/// What a new member finds in the group. Nobody else has it.
class WelcomeCard extends StatelessWidget {
  final Chat chat;
  final Message m;
  final String name;
  final VoidCallback onRules, onHello;
  final VoidCallback? onClose;
  const WelcomeCard({super.key, required this.chat, required this.m, required this.name, required this.onRules, required this.onHello, this.onClose});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final hi = name.trim().split(' ').first;
    final rules = m.media?['a'] == 1 && chat.description.trim().isNotEmpty;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 16),
      decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(26), border: Border.all(color: context.primary.withOpacity(0.35))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Image.asset('assets/brand/lyra.webp', height: 76, excludeFromSemantics: true),
          const SizedBox(width: 13),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(hi.isEmpty ? 'Welcome' : 'Welcome, $hi', style: TextStyle(fontSize: 20, height: 1.2, letterSpacing: -0.5, fontWeight: FontWeight.w600, color: bc.text)),
                const SizedBox(height: 4),
                Row(children: [
                  Icon(Icons.visibility_off_outlined, size: 16, color: bc.muted),
                  const SizedBox(width: 5),
                  Flexible(child: Text('Only you can see this', style: TextStyle(fontSize: 13.5, color: bc.muted))),
                ]),
              ]),
            ),
          ),
          if (onClose != null) IconButton(tooltip: 'Remove', onPressed: onClose, icon: Icon(Icons.close_rounded, size: 20, color: bc.muted)),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 12, right: 8),
          child: LinkText('${m.media?['t'] ?? ''}', style: TextStyle(fontSize: 16, height: 1.42, letterSpacing: -0.2, color: bc.text), linkColor: context.primary),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Row(children: [
            if (rules) ...[
              Expanded(child: FilledButton(style: _slim.copyWith(backgroundColor: WidgetStatePropertyAll(bc.raised), foregroundColor: WidgetStatePropertyAll(bc.text)), onPressed: onRules, child: const Text('Read the rules', maxLines: 1))),
              const SizedBox(width: 9),
            ],
            Expanded(child: FilledButton(style: _slim, onPressed: onHello, child: const Text('Say hello', maxLines: 1))),
          ]),
        ),
      ]),
    );
  }

  static final _slim = FilledButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 10));
}

/// Group settings, for admins: what new members see.
class WelcomeEditor extends StatefulWidget {
  final Chat chat;
  /// For tests: what is there now, instead of asking the server.
  final ({bool on, String text, bool about})? start;
  const WelcomeEditor({super.key, required this.chat, this.start});
  @override
  State<WelcomeEditor> createState() => _WelcomeEditorState();
}

class _WelcomeEditorState extends State<WelcomeEditor> {
  final _c = TextEditingController();
  bool _on = false, _about = true, _loaded = false, _failed = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final w = widget.start ?? await Messenger.instance.welcomeOf(widget.chat);
      if (!mounted) return;
      _c.text = w.text;
      _on = w.on || w.text.isEmpty; // came here to write one
      _about = w.about;
      _loaded = true;
      setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final bar = ScaffoldMessenger.of(context);
    try {
      await Messenger.instance.setWelcome(widget.chat, on: _on, text: _c.text.trim(), about: _about);
      bar.showSnackBar(SnackBar(content: Text(_on ? 'New members will see this' : 'Welcome message is off')));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      bar.showSnackBar(SnackBar(content: Text(e is ApiException && e.message.isNotEmpty ? e.message : "Couldn't save. Check your internet.")));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final hasRules = widget.chat.description.trim().isNotEmpty;
    Widget box(Widget w) => Material(color: bc.surface, borderRadius: BorderRadius.circular(26), clipBehavior: Clip.antiAlias, child: w);
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Welcome message')),
      body: _failed
          ? EmptyState(icon: Icons.cloud_off_rounded, title: "Couldn't load it", hint: 'Check your internet.', action: 'Try again', onAction: _load)
          : !_loaded
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                  box(SwitchListTile(
                    contentPadding: const EdgeInsets.fromLTRB(20, 6, 14, 6),
                    title: const Text('Welcome new members'),
                    subtitle: const Text('Only the person who joins sees it'),
                    value: _on,
                    onChanged: (v) => setState(() => _on = v),
                  )),
                  const SizedBox(height: 14),
                  box(Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                    child: TextField(
                      controller: _c,
                      minLines: 4,
                      maxLines: 10,
                      maxLength: 1000,
                      onChanged: (_) => setState(() {}),
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(fontSize: 16, height: 1.42, color: bc.text),
                      decoration: InputDecoration(
                        hintText: 'Say what this group is for and what to do first',
                        hintStyle: TextStyle(color: bc.muted),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  )),
                  const SizedBox(height: 14),
                  box(SwitchListTile(
                    contentPadding: const EdgeInsets.fromLTRB(20, 6, 14, 6),
                    title: const Text('Add a button to the rules'),
                    subtitle: Text(hasRules ? 'Opens the group description' : 'Write the rules in the group description first'),
                    value: _about && hasRules,
                    onChanged: hasRules ? (v) => setState(() => _about = v) : null,
                  )),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 14, 6, 20),
                    child: Text('This text is kept on our server so it is ready when somebody joins. Unlike your messages, it is not end-to-end encrypted.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
                  ),
                  FilledButton(onPressed: _busy || (_on && _c.text.trim().isEmpty) ? null : _save, child: Text(_busy ? 'Saving…' : 'Save')),
                ]),
    );
  }
}

/// Takes the welcome off this phone.
void removeWelcome(Chat chat, Message m) {
  chat.messages.remove(m);
  AppState.instance.changed();
}
