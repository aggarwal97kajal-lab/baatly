import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../data/contacts.dart';
import '../../data/messenger.dart';
import '../../data/models.dart';
import '../../theme/app_theme.dart';
import '../chat/contact_actions.dart';
import '../onboarding/otp_screen.dart';

/// Settings, Account, Change number: what stays, and what is needed.
class ChangeNumberScreen extends StatelessWidget {
  const ChangeNumberScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.bc.bg,
        appBar: AppBar(title: const Text('Change number')),
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(22, 16, 22, 16), children: const [
                Sims(),
                _Point(Icons.check_circle_rounded, 'Everything stays', 'Chats, groups, channels, scheduled messages and your username.'),
                _Point(Icons.sms_rounded, 'Keep the new SIM ready', 'We send a code to the new number. The old SIM is not needed.'),
                _Point(Icons.smartphone_rounded, 'Changing your phone too?', 'Change the number here first, then log in on the new phone.'),
              ]),
            ),
            _Foot('Next', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewNumberScreen()))),
          ]),
        ),
      );
}

class _Foot extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  const _Foot(this.text, this.onTap);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
        child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)), onPressed: onTap, child: Text(text)),
      );
}

class _Point extends StatelessWidget {
  final IconData icon;
  final String title, text;
  const _Point(this.icon, this.title, this.text);
  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 42, height: 42, decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(14)), child: Icon(icon, size: 22, color: context.primary)),
        const SizedBox(width: 15),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, letterSpacing: -0.2, color: bc.text)),
            const SizedBox(height: 2),
            Text(text, style: TextStyle(fontSize: 15, height: 1.42, color: bc.muted)),
          ]),
        ),
      ]),
    );
  }
}

/// The old SIM and the new one.
class Sims extends StatefulWidget {
  final bool done;
  const Sims({super.key, this.done = false});
  @override
  State<Sims> createState() => _SimsState();
}

class _SimsState extends State<Sims> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.done && MediaQuery.maybeDisableAnimationsOf(context) != true) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc, main = context.primary, on = context.onPrimary;
    final done = widget.done;
    return ExcludeSemantics(
      child: SizedBox(
        height: 140,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _sim(done ? bc.raised : main, done ? bc.muted : on, 86),
          const SizedBox(width: 18),
          if (done)
            Icon(Icons.arrow_forward_rounded, size: 30, color: bc.text)
          else
            AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Row(children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 11,
                    height: 11,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: main.withOpacity(0.25 + 0.75 * max(0, sin(_c.value * 2 * pi - i * 0.9)))),
                  ),
              ]),
            ),
          const SizedBox(width: 18),
          _sim(done ? main : Color.alphaBlend(main.withOpacity(0.2), bc.bg), done ? on : main, done ? 100 : 92),
        ]),
      ),
    );
  }

  Widget _sim(Color c, Color ink, double w) => CustomPaint(
        painter: _SimPainter(c),
        child: SizedBox(width: w, height: w * 1.24, child: Center(child: Image.asset('assets/brand/mark_white.png', width: w * 0.46, color: ink))),
      );
}

class _SimPainter extends CustomPainter {
  final Color color;
  _SimPainter(this.color);
  @override
  void paint(Canvas canvas, Size s) {
    final r = s.width * 0.2, cut = s.width * 0.32;
    canvas.drawPath(
      Path()
        ..moveTo(r, 0)
        ..lineTo(s.width - cut, 0)
        ..lineTo(s.width, cut)
        ..lineTo(s.width, s.height - r)
        ..arcToPoint(Offset(s.width - r, s.height), radius: Radius.circular(r))
        ..lineTo(r, s.height)
        ..arcToPoint(Offset(0, s.height - r), radius: Radius.circular(r))
        ..lineTo(0, r)
        ..arcToPoint(Offset(r, 0), radius: Radius.circular(r))
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_SimPainter old) => old.color != color;
}

class NewNumberScreen extends StatefulWidget {
  const NewNumberScreen({super.key});
  @override
  State<NewNumberScreen> createState() => _NewNumberScreenState();
}

class _NewNumberScreenState extends State<NewNumberScreen> {
  final _old = TextEditingController(), _new = TextEditingController();
  String? _wrong;

  static String _ten(String t) {
    final d = t.replaceAll(RegExp(r'\D'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  bool get _ready => _ten(_old.text).length == 10 && _ten(_new.text).length == 10;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    super.dispose();
  }

  void _next() {
    final mine = _ten(AppState.instance.phone), was = _ten(_old.text), now = _ten(_new.text);
    final wrong = was != mine
        ? "The old number isn't the one of this account"
        : now == mine
            ? 'This is your number already'
            : !RegExp(r'^[6-9]').hasMatch(now)
                ? "The new number doesn't look right"
                : null;
    setState(() => _wrong = wrong);
    if (wrong == null) Navigator.of(context).push(MaterialPageRoute(builder: (_) => TellScreen(number: now)));
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    Widget field(String label, TextEditingController c, {bool auto = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(6, 20, 6, 9), child: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.muted))),
          TextField(
            controller: c,
            autofocus: auto,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
            onChanged: (_) => setState(() => _wrong = null),
            onSubmitted: (_) => _ready ? _next() : null,
            style: TextStyle(fontSize: 18, letterSpacing: 0.3, color: bc.text),
            decoration: InputDecoration(
              hintText: 'Phone number',
              filled: true,
              fillColor: bc.surface,
              contentPadding: const EdgeInsets.symmetric(vertical: 17),
              prefixIcon: Padding(padding: const EdgeInsets.only(left: 18, right: 12), child: Text('+91', style: TextStyle(fontSize: 18, color: bc.text))),
              prefixIconConstraints: const BoxConstraints(),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: bc.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: context.primary, width: 1.5)),
            ),
          ),
        ]);
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Change number')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 18), children: [
              field('Your old number', _old, auto: true),
              field('Your new number', _new),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 16, 6, 16),
                child: Text(_wrong ?? 'If the new number already has a BAATLY account, we will tell you before anything changes.',
                    style: TextStyle(fontSize: 15, height: 1.45, color: _wrong == null ? bc.muted : Theme.of(context).colorScheme.error)),
              ),
            ]),
          ),
          _Foot('Next', _ready ? _next : null),
        ]),
      ),
    );
  }
}

/// Who gets to know the new number, then the code.
class TellScreen extends StatefulWidget {
  final String number;
  const TellScreen({super.key, required this.number});
  @override
  State<TellScreen> createState() => _TellScreenState();
}

class _TellScreenState extends State<TellScreen> {
  var _who = NumberNews.chats;
  bool _busy = false;

  Future<String?> _askPin() => showDialog<String>(context: context, builder: (_) => const _PinDialog());

  Future<void> _next() async {
    setState(() => _busy = true);
    final nav = Navigator.of(context), bar = ScaffoldMessenger.of(context);
    try {
      await Api.instance.confirmMe('Confirm it is you to change your number');
      String? pin;
      if (await Api.instance.twoStepEnabled()) {
        if (!mounted) return;
        pin = await _askPin();
        if (pin == null) return;
      }
      final r = await Api.instance.sendNumberCode('91', widget.number, pin: pin);
      if (!mounted) return;
      final done = await nav.push<bool>(MaterialPageRoute(
        builder: (_) => OtpScreen(
          phone: '+91 ${widget.number}',
          countryCode: '+91',
          number: widget.number,
          request: r,
          again: () => Api.instance.sendNumberCode('91', widget.number, pin: pin),
          onCode: (id, code) => Messenger.instance.changeNumber(id, code, _who),
        ),
      ));
      if (done == true) unawaited(nav.pushReplacement(MaterialPageRoute(builder: (_) => const NumberChangedScreen())));
    } on ApiException catch (e) {
      if (e.code != 'CANCELLED') bar.showSnackBar(SnackBar(content: Text(e.message), duration: const Duration(seconds: 6)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Tell people?')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 16), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 18),
                child: Text('They get a line in your chat with the new number.', style: TextStyle(fontSize: 16, height: 1.45, color: bc.muted)),
              ),
              Material(
                color: bc.surface,
                borderRadius: BorderRadius.circular(26),
                clipBehavior: Clip.antiAlias,
                child: Column(children: [
                  for (final (i, (w, t)) in const [(NumberNews.contacts, 'Everyone in my contacts'), (NumberNews.chats, 'People I have chatted with'), (NumberNews.nobody, 'Nobody')].indexed) ...[
                    if (i > 0) Divider(height: 1, color: bc.line),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 3),
                      title: Text(t, style: const TextStyle(fontSize: 17)),
                      trailing: Icon(_who == w ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, color: _who == w ? context.primary : bc.muted),
                      onTap: () => setState(() => _who = w),
                    ),
                  ],
                ]),
              ),
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(22)),
                child: Row(children: [
                  Icon(_who == NumberNews.nobody ? Icons.info_outline_rounded : Icons.visibility_off_outlined, size: 23, color: context.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _who == NumberNews.nobody
                          ? 'If somebody else gets your old number, people may think it is still you.'
                          : 'Your groups read that your number changed. People who may not see your number don’t get the new one.',
                      style: TextStyle(fontSize: 15, height: 1.42, color: bc.text),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
          _Foot(_busy ? 'One moment…' : 'Next', _busy ? null : _next),
        ]),
      ),
    );
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog();
  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Your two-step PIN'),
        content: TextField(
          controller: _c,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(hintText: '6 digits'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: _c.text.length == 6 ? () => Navigator.pop(context, _c.text) : null, child: const Text('Next')),
        ],
      );
}

class NumberChangedScreen extends StatelessWidget {
  const NumberChangedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return Scaffold(
      backgroundColor: bc.bg,
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(children: [
                  const Sims(done: true),
                  const SizedBox(height: 30),
                  Text('Your number is changed', textAlign: TextAlign.center, style: TextStyle(fontSize: 28, height: 1.15, letterSpacing: -0.9, fontWeight: FontWeight.w600, color: bc.text)),
                  const SizedBox(height: 10),
                  Text(ContactBook.pretty(AppState.instance.phone), style: TextStyle(fontSize: 19, color: bc.text)),
                  const SizedBox(height: 14),
                  Text('Use this number the next time you log in.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, height: 1.45, color: bc.muted)),
                ]),
              ),
            ),
          ),
          _Foot('Done', () => Navigator.of(context).popUntil((r) => r.isFirst)),
        ]),
      ),
    );
  }
}

/// In the chat of somebody who changed their number.
class NumberCard extends StatelessWidget {
  final Chat chat;
  final Message m;
  const NumberCard({super.key, required this.chat, required this.m});

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final phone = '${m.media?['nn'] ?? ''}';
    final saved = ContactBook.instance.names.containsKey(phone);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(22)),
        padding: EdgeInsets.fromLTRB(18, 13, 18, phone.isEmpty || saved ? 13 : 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.sim_card_rounded, size: 18, color: context.primary),
            const SizedBox(width: 7),
            Flexible(child: Text(m.text, style: TextStyle(fontSize: 15, color: bc.text))),
          ]),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(ContactBook.pretty(phone), style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, color: bc.text)),
            if (!saved) TextButton(onPressed: () => viewInAddressBook(context, chat, phone: phone), child: const Text('Save to contacts')),
          ],
        ]),
      ),
    );
  }
}
