import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../data/api.dart';
import '../../data/web_link.dart';
import '../../theme/app_theme.dart';
import '../../widgets/states.dart';

/// Settings, Linked devices: BAATLY on a computer.
class LinkedDevicesScreen extends StatefulWidget {
  /// For tests: what the server would say.
  final List<Map<String, dynamic>>? start;
  const LinkedDevicesScreen({super.key, this.start});
  @override
  State<LinkedDevicesScreen> createState() => _LinkedDevicesScreenState();
}

class _LinkedDevicesScreenState extends State<LinkedDevicesScreen> {
  late List<Map<String, dynamic>>? _list = widget.start;
  String? _error;
  bool _busy = false;

  List<Map<String, dynamic>> get _webs => [for (final s in _list ?? const <Map<String, dynamic>>[]) if (s['kind'] == 'web') s];

  @override
  void initState() {
    super.initState();
    WebLink.instance.addListener(_changed);
    if (widget.start == null) _load();
  }

  @override
  void dispose() {
    WebLink.instance.removeListener(_changed);
    super.dispose();
  }

  int _was = WebLink.instance.computers.length;
  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_was != WebLink.instance.computers.length) _load();
    _was = WebLink.instance.computers.length;
  }

  Future<void> _load() async {
    try {
      final d = await Api.instance.request('GET', '/v1/me/sessions');
      if (!mounted) return;
      setState(() {
        _list = [for (final x in (d['sessions'] as List? ?? [])) (x as Map).cast<String, dynamic>()];
        _error = null;
      });
      // Logged out while this phone wasn't looking.
      WebLink.instance.only({for (final s in _webs) '${s['id']}'});
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : "Couldn't load your devices");
    }
  }

  static String _ago(num? ms) {
    if (ms == null) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 10) return 'Active now'; // the server notes it every few minutes
    if (d.inHours < 1) return 'Last active ${d.inMinutes} min ago';
    if (d.inDays < 1) return 'Last active ${d.inHours} h ago';
    return 'Last active ${t.day}/${t.month}/${t.year}';
  }

  Future<void> _link() async {
    final bar = ScaffoldMessenger.of(context), nav = Navigator.of(context);
    if (_webs.length > 1) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Link another computer?'),
          content: const Text('BAATLY works in one browser and one desktop app at a time. A new browser logs out the old browser, a new desktop app the old one.'),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Continue'))],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      await Api.instance.confirmMe('Confirm it is you to link a computer');
      final done = await nav.push<bool>(MaterialPageRoute(builder: (_) => const ScanWebScreen()));
      if (done == true) {
        bar.showSnackBar(SnackBar(content: Text('${WebLink.instance.device.isEmpty ? 'Your computer' : WebLink.instance.device} is linked')));
        await _load();
      }
    } on ApiException catch (e) {
      if (e.code != 'CANCELLED') bar.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _name(Map<String, dynamic> s) => '${s['device'] ?? ''}'.isEmpty ? 'the other computer' : '${s['device']}';

  Future<void> _more(Map<String, dynamic> s) async {
    final at = DateTime.fromMillisecondsSinceEpoch((s['created_at'] as num?)?.toInt() ?? 0);
    final out = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sh) {
        final bc = sh.bc;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 70, height: 70, decoration: BoxDecoration(shape: BoxShape.circle, color: bc.raised), child: Icon(Icons.laptop_windows_rounded, size: 34, color: sh.primary)),
              const SizedBox(height: 14),
              Text(_name(s), textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600, letterSpacing: -0.4, color: bc.text)),
              const SizedBox(height: 8),
              Text('Linked on ${at.day}/${at.month}/${at.year} at ${TimeOfDay.fromDateTime(at).format(sh)}\n${_ago(s['last_seen_at'] as num?)}', textAlign: TextAlign.center, style: TextStyle(fontSize: 15.5, height: 1.5, color: bc.muted)),
              const SizedBox(height: 22),
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)), onPressed: () => Navigator.pop(sh, true), child: const Text('Log out')),
            ]),
          ),
        );
      },
    );
    if (out != true || !mounted) return;
    final bar = ScaffoldMessenger.of(context);
    try {
      await Api.instance.request('DELETE', '/v1/me/sessions/${s['id']}');
      WebLink.instance.onGone('${s['id']}');
      bar.showSnackBar(SnackBar(content: Text('${_name(s)} is logged out')));
    } catch (e) {
      bar.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : "Couldn't log out. Check your internet.")));
    }
    await _load();
  }

  Widget _row(Map<String, dynamic> web) {
    final bc = context.bc, part = WebLink.instance.syncing('${web['id']}');
    return InkWell(
                onTap: () => _more(web),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                  child: Column(children: [
                    Row(children: [
                      Container(width: 48, height: 48, decoration: BoxDecoration(color: bc.raised, borderRadius: BorderRadius.circular(15)), child: Icon(web['spot'] == 'desktop' ? Icons.desktop_windows_rounded : Icons.laptop_windows_rounded, size: 25, color: context.primary)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${web['device'] ?? ''}'.isEmpty ? 'Computer' : '${web['device']}', style: TextStyle(fontSize: 16.5, color: bc.text)),
                          Text(_ago(web['last_seen_at'] as num?), style: TextStyle(fontSize: 14, color: bc.muted)),
                        ]),
                      ),
                      Icon(Icons.chevron_right_rounded, color: bc.muted),
                    ]),
                    if (part != null) ...[
                      const SizedBox(height: 14),
                      ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: part, minHeight: 5, color: context.primary, backgroundColor: bc.raised)),
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerLeft, child: Text('Sending older messages. Keep BAATLY open.', style: TextStyle(fontSize: 14, color: bc.muted))),
                    ],
                  ]),
                ),
              );
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    final webs = _webs;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Linked devices')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          if (webs.isEmpty)
            ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 8),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Image.asset('assets/brand/baatu.webp', height: 128), Transform.translate(offset: const Offset(-10, 0), child: Image.asset('assets/brand/lyra.webp', height: 120))]),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(14, 6, 14, webs.isEmpty ? 22 : 18),
            child: Text(
              webs.isEmpty ? 'Use BAATLY on a computer. Open ${WebLink.site} there, then link it here.' : 'One browser and the desktop app can be linked at the same time. Log them out from here any time.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, height: 1.45, color: bc.muted),
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            onPressed: _busy || (_list == null && _error == null) ? null : _link,
            child: Text(webs.isEmpty ? 'Link a device' : 'Link another device'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 30),
              child: EmptyState(icon: Icons.cloud_off_rounded, title: _error!, hint: 'Check your internet.', action: 'Try again', onAction: _load),
            )
          else if (webs.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(6, 28, 6, 10), child: Text('Linked now', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: bc.muted))),
            Material(
              color: bc.surface,
              borderRadius: BorderRadius.circular(26),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [for (final web in webs) _row(web)]),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 18, 6, 0),
            child: Text('Your computer can read and send your messages, also when this phone is off. Locked chats and chats in vanish mode stay on the phone.', style: TextStyle(fontSize: 14, height: 1.45, color: bc.muted)),
          ),
        ]),
      ),
    );
  }
}

/// Shown while the computer logs in.
Future<bool> _loggingIn(BuildContext context, Future<void> Function() work) async {
  final nav = Navigator.of(context), bar = ScaffoldMessenger.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 30, vertical: 32),
          child: Row(children: [SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 3.6)), SizedBox(width: 22), Text('Logging in…', style: TextStyle(fontSize: 18.5, fontWeight: FontWeight.w500))]),
        ),
      ),
    ),
  );
  String? wrong;
  try {
    await work();
  } on ApiException catch (e) {
    wrong = e.message;
  } catch (_) {
    wrong = "Couldn't link it. Check your internet and try again.";
  }
  nav.pop();
  if (wrong != null) bar.showSnackBar(SnackBar(content: Text(wrong), duration: const Duration(seconds: 5)));
  return wrong == null;
}

class ScanWebScreen extends StatefulWidget {
  const ScanWebScreen({super.key});
  @override
  State<ScanWebScreen> createState() => _ScanWebScreenState();
}

class _ScanWebScreenState extends State<ScanWebScreen> {
  final _ctrl = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _found(String? raw) async {
    if (_busy || raw == null) return;
    final q = WebLink.parseQr(raw);
    if (q == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('This code is not from ${WebLink.site}')));
      return;
    }
    _busy = true;
    HapticFeedback.mediumImpact();
    try {
      await _ctrl.stop();
    } catch (_) {}
    if (!mounted) return;
    if (await _loggingIn(context, () => WebLink.instance.approve(q.$1, q.$2))) {
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    _busy = false;
    try {
      if (mounted) await _ctrl.start();
    } catch (_) {}
  }

  Future<void> _byCode() async {
    try {
      await _ctrl.stop();
    } catch (_) {}
    if (!mounted) return;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const WebCodeScreen()));
    if (!mounted) return;
    if (ok == true) return Navigator.of(context).pop(true);
    try {
      await _ctrl.start();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, systemOverlayStyle: SystemUiOverlayStyle.light, title: const Text('Scan QR code', style: TextStyle(color: Colors.white))),
        body: Stack(fit: StackFit.expand, children: [
          MobileScanner(
            controller: _ctrl,
            onDetect: (c) => _found(c.barcodes.firstOrNull?.rawValue),
            errorBuilder: (_, __) => const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Allow the camera to scan the code, or use your phone number below.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 16)))),
          ),
          const IgnorePointer(child: CustomPaint(painter: _Window(), child: SizedBox.expand())),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(36, kToolbarHeight + 14, 36, 14),
              child: Column(children: [
                const Text('Open ${WebLink.site} on your computer', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 16.5, height: 1.45)),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(48, 52), textStyle: const TextStyle(fontFamily: 'Geist', fontSize: 17, fontWeight: FontWeight.w600)),
                  onPressed: _byCode,
                  child: const Text('Link with phone number instead'),
                ),
              ]),
            ),
          ),
        ]),
      );
}

class _Window extends CustomPainter {
  const _Window();
  @override
  void paint(Canvas canvas, Size s) {
    final w = (s.shortestSide * 0.74).clamp(180.0, 340.0);
    final r = RRect.fromRectAndRadius(Rect.fromCenter(center: s.center(Offset.zero), width: w, height: w), const Radius.circular(38));
    canvas.drawPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & s), Path()..addRRect(r)), Paint()..color = Colors.black.withOpacity(0.6));
    canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_Window old) => false;
}

/// The code from the computer, typed here.
class WebCodeScreen extends StatefulWidget {
  const WebCodeScreen({super.key});
  @override
  State<WebCodeScreen> createState() => _WebCodeScreenState();
}

class _WebCodeScreenState extends State<WebCodeScreen> {
  static const _len = 8;
  final _c = TextEditingController(), _focus = FocusNode();
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    _busy = true;
    _focus.unfocus();
    final ok = await _loggingIn(context, () => WebLink.instance.byCode(_c.text));
    _busy = false;
    if (!mounted) return;
    if (ok) return Navigator.of(context).pop(true);
    setState(_c.clear);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc, t = _c.text;
    return Scaffold(
      backgroundColor: bc.bg,
      appBar: AppBar(title: const Text('Enter code')),
      body: ListView(padding: const EdgeInsets.fromLTRB(18, 8, 18, 24), children: [
        Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 24), child: Text('Type the code you see on your computer.', style: TextStyle(fontSize: 16.5, height: 1.45, color: bc.muted))),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _focus.requestFocus,
          child: Stack(children: [
            Opacity(
              opacity: 0,
              child: TextField(
                controller: _c,
                focusNode: _focus,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                keyboardType: TextInputType.visiblePassword,
                inputFormatters: [
                  TextInputFormatter.withFunction((_, v) {
                    final s = v.text.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
                    final cut = s.length > _len ? s.substring(0, _len) : s;
                    return TextEditingValue(text: cut, selection: TextSelection.collapsed(offset: cut.length));
                  }),
                ],
                onChanged: (v) {
                  setState(() {});
                  if (v.length == _len) _go();
                },
              ),
            ),
            Row(children: [
              for (var i = 0; i < _len; i++) ...[
                if (i == 4) Container(width: 8, height: 3, margin: const EdgeInsets.symmetric(horizontal: 4), decoration: BoxDecoration(color: bc.muted, borderRadius: BorderRadius.circular(2))),
                Expanded(
                  child: Container(
                    height: 54,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: bc.surface, borderRadius: BorderRadius.circular(13), border: Border.all(color: i == t.length ? context.primary : bc.line, width: 1.5)),
                    child: Text(i < t.length ? t[i] : '', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: bc.text)),
                  ),
                ),
              ],
            ]),
          ]),
        ),
        Container(
          margin: const EdgeInsets.only(top: 28),
          padding: const EdgeInsets.fromLTRB(17, 16, 17, 16),
          decoration: BoxDecoration(color: context.primary.withOpacity(0.12), borderRadius: BorderRadius.circular(24)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.gpp_maybe_rounded, size: 25, color: context.primary),
            const SizedBox(width: 13),
            Expanded(
              child: Text.rich(
                const TextSpan(children: [
                  TextSpan(text: 'Did someone send you this code?\n', style: TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: 'Then stop. Whoever gave it to you could read all your chats.'),
                ]),
                style: TextStyle(fontSize: 16, height: 1.42, color: bc.text),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}
