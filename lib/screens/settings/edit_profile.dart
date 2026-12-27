import 'dart:async';

import 'package:flutter/material.dart';

import '../../config.dart';
import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../theme/app_theme.dart';

Future<void> showEditProfile(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const EditProfile(),
    );

/// Name, username and about. What is wrong is said here, under its field, and the sheet stays open.
class EditProfile extends StatefulWidget {
  final Future<void> Function(String name, String username, String about)? save;
  final Future<bool> Function(String username)? available;
  const EditProfile({super.key, this.save, this.available});
  @override
  State<EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<EditProfile> {
  static const _taken = 'This username is already taken';
  final _s = AppState.instance;
  late final _name = TextEditingController(text: _s.name);
  late final _user = TextEditingController(text: _s.username);
  late final _about = TextEditingController(text: _s.about);
  Timer? _wait;
  String? _userError, _error;
  bool _free = false, _saving = false;

  String get _u => _user.text.trim().toLowerCase();

  bool get _online => kHasBackend && Api.instance.loggedIn;

  @override
  void dispose() {
    _wait?.cancel();
    _name.dispose();
    _user.dispose();
    _about.dispose();
    super.dispose();
  }

  void _typed(String _) {
    _wait?.cancel();
    final u = _u;
    setState(() {
      _free = false;
      _error = null;
      _userError = u.isEmpty || u == _s.username || RegExp(r'^[a-z0-9._]*$').hasMatch(u) ? null : 'Only letters, numbers, dots and _';
    });
    if (_userError != null || u.length < 3 || u == _s.username) return;
    _wait = Timer(const Duration(milliseconds: 450), () => unawaited(_check(u)));
  }

  Future<void> _check(String u) async {
    final ask = widget.available ?? (_online ? Api.instance.usernameAvailable : null);
    if (ask == null) return;
    try {
      final ok = await ask(u);
      if (!mounted || _u != u) return; // typed on meanwhile
      setState(() {
        _free = ok;
        _userError = ok ? null : _taken;
      });
    } catch (_) {} // Save asks again
  }

  Future<void> _save() async {
    final n = _name.text.trim().isNotEmpty ? _name.text.trim() : _s.name;
    final u = _u.isNotEmpty ? _u : _s.username;
    final a = _about.text.trim();
    if (u != _s.username && u.length < 3) {
      setState(() => _userError = 'At least 3 letters or numbers');
      return;
    }
    _wait?.cancel();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.save != null) {
        await widget.save!(n, u, a);
      } else if (_online && u.isNotEmpty) {
        await Api.instance.updateProfile(name: n, username: u, about: a);
      }
      _s.toggle(() {
        _s.name = n;
        _s.username = u;
        _s.about = a;
      });
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _free = false;
        e.code.contains('USERNAME') ? _userError = e.message : _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = "Couldn't save. Check your internet and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.bc;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Edit profile', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 14),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('username'),
          controller: _user,
          maxLength: 20,
          autocorrect: false,
          onChanged: _typed,
          decoration: InputDecoration(
            labelText: 'Username',
            prefixText: '@',
            errorText: _userError,
            helperText: _free ? 'Available' : null,
            helperStyle: TextStyle(color: context.isDark ? const Color(0xFF7FC79A) : const Color(0xFF2E7D55)),
          ),
        ),
        const SizedBox(height: 10),
        TextField(controller: _about, maxLength: 140, decoration: const InputDecoration(labelText: 'About')),
        const SizedBox(height: 10),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        FilledButton(
          onPressed: _saving || _userError != null ? null : _save,
          child: _saving ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: bc.muted)) : const Text('Save'),
        ),
      ]),
    );
  }
}
