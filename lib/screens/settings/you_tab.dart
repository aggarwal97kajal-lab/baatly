import 'admin_screen.dart';
import 'identities_screen.dart';
import 'package:flutter/material.dart';
import '../../data/accounts.dart';

import '../../config.dart';
import '../../data/api.dart';
import '../../data/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../onboarding/passkey_setup_screen.dart';
import '../onboarding/splash_screen.dart';
import 'appearance_screen.dart';
import 'privacy_screen.dart';
import '../chat/starred_screen.dart';
import 'profile_photo.dart';
import 'qr_screen.dart';
import 'accounts_ui.dart';
import '../../widgets/photo_viewer.dart';
import 'wallpaper_screen.dart';
import 'more_settings.dart';
import 'chats_settings.dart';

/// Settings (opened from the ⋮ menu on Chats). Same content as the old "You" tab.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) => const YouTab(asPage: true);
}

class YouTab extends StatelessWidget {
  final bool asPage;
  const YouTab({super.key, this.asPage = false});

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance;
    final bc = context.bc;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final name = s.name.isEmpty ? 'You' : s.name;
        final parts = name.split(' ').where((p) => p.isNotEmpty).toList();
        final ini = (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
        return Scaffold(
          backgroundColor: bc.bg,
          body: SafeArea(
            bottom: false,
            child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
              if (asPage)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 10, 0, 14),
                  child: Row(children: [
                    RoundIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(width: 14),
                    const Expanded(child: LargeTitle('Settings')),
                  ]),
                )
              else
                const SizedBox(height: 12),
              // Always white on its own artwork, in light mode too.
              Semantics(
                button: true,
                label: 'Edit profile',
                child: GestureDetector(
                  onTap: () => _editProfile(context),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    child: SizedBox(
                      height: 208,
                      child: Stack(fit: StackFit.expand, children: [
                        Image.asset('assets/brand/silk_warm.webp', fit: BoxFit.cover),
                        const DecoratedBox(
                          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0xB3000000)], stops: [0.25, 1])),
                        ),
                        Positioned(
                          left: 18,
                          right: 16,
                          bottom: 18,
                          child: Row(children: [
                            GestureDetector(
                              onTap: () => s.myPhoto != null ? PhotoViewerScreen.open(context, s.myPhoto, name) : changeProfilePhoto(context),
                              child: Stack(clipBehavior: Clip.none, children: [
                                Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                                  child: Avatar(initials: ini, colorIndex: 2, size: 74, photo: s.myPhoto),
                                ),
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Semantics(
                                    button: true,
                                    label: 'Change photo',
                                    child: GestureDetector(
                                      onTap: () => changeProfilePhoto(context),
                                      child: const CircleAvatar(radius: 14, backgroundColor: Colors.white, child: Icon(Icons.photo_camera_rounded, size: 15, color: Colors.black)),
                                    ),
                                  ),
                                ),
                              ]),
                            ),
                            const SizedBox(width: 15),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 27, height: 1.15, letterSpacing: -1, fontWeight: FontWeight.w600, color: Colors.white)),
                                if (s.about.isNotEmpty)
                                  Text(s.about, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, color: Color(0xE6FFFFFF))),
                                if (s.username.isNotEmpty)
                                  Text('@${s.username}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, color: Color(0xB3FFFFFF))),
                              ]),
                            ),
                            const SizedBox(width: 10),
                            RoundIconButton(
                              tooltip: 'QR code',
                              size: 46,
                              onPhoto: true,
                              icon: Icons.qr_code_rounded,
                              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QrScreen())),
                            ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (kHasBackend && Api.instance.loggedIn) ...[
                const _Group(children: [AccountsSection()]),
                const SizedBox(height: 12),
              ],
              _Group(children: [
                _row(context, Icons.key_rounded, 'Account', trailing: s.phone.isEmpty ? null : s.phone, onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountScreen()))),
                _row(context, Icons.lock_outline_rounded, 'Privacy', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PrivacyScreen()))),
                _row(context, Icons.theater_comedy_outlined, 'Split Identity', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SplitIdentityScreen()))),
                _row(context, Icons.fingerprint_rounded, 'Fingerprint login',
                    trailing: !kHasBackend ? 'Not in demo' : (Api.instance.hasFingerprint ? 'On' : 'Turn on'),
                    onTap: !kHasBackend
                        ? null
                        : Api.instance.hasFingerprint
                            ? () => _passkeyInfo(context)
                            : () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PasskeySetupScreen(next: const _PopBack())))),
                _row(context, Icons.shield_outlined, 'Security', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SecurityScreen()))),
              ]),
              const SizedBox(height: 12),
              _Group(children: [
                _row(context, Icons.star_outline_rounded, 'Starred messages',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StarredScreen()))),
                _row(context, Icons.chat_bubble_outline_rounded, 'Chats',
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChatsSettingsScreen()))),
                _row(context, Icons.notifications_none_rounded, 'Notifications', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NotificationsScreen()))),
                _row(context, Icons.data_usage_rounded, 'Storage and data', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StorageDataScreen()))),
                _row(context, Icons.devices_rounded, 'Linked devices', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()))),
              ]),
              const SizedBox(height: 12),
              _Group(children: [
                _row(context, Icons.contrast_rounded, 'Appearance',
                    trailing: switch (s.themeMode) { ThemeMode.light => 'Light', ThemeMode.dark => 'Dark', _ => 'System' },
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AppearanceScreen()))),
                _row(context, Icons.wallpaper_rounded, 'Chat wallpaper',
                    trailing: s.wallpaper.label,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WallpaperScreen()))),
              ]),
              const SizedBox(height: 12),
              _Group(children: [
                const _AdminRow(),
                _row(context, Icons.help_outline_rounded, 'Help', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpScreen()))),
                _row(context, Icons.info_outline_rounded, 'About BAATLY', onTap: () => _about(context)),
                _row(context, Icons.logout_rounded, 'Log out', onTap: () async {
                  await Api.instance.logout();
                  await AppState.instance.resetDemo();
                  if (await Accounts.instance.afterLogout()) return;
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const SplashScreen()), (_) => false);
                }),
              ]),
              const SizedBox(height: 18),
              Center(child: Text('BAATLY v0.1.0', style: TextStyle(fontSize: 12, color: bc.muted))),
              SizedBox(height: asPage ? 32 : 120),
            ]),
          ),
        );
      },
    );
  }

  Widget _row(BuildContext context, IconData icon, String title, {String? trailing, VoidCallback? onTap}) {
    final bc = context.bc;
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
      minTileHeight: 56,
      horizontalTitleGap: 13,
      leading: IconTile(icon: icon),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16.5, letterSpacing: -0.25)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (trailing != null) Text(trailing, style: TextStyle(fontSize: 14.5, color: bc.muted)),
        Icon(Icons.chevron_right_rounded, size: 21, color: bc.muted),
      ]),
      onTap: onTap ?? () => showComingSoon(context, title),
    );
  }

  void _editProfile(BuildContext context) {
    final s = AppState.instance;
    final name = TextEditingController(text: s.name);
    final about = TextEditingController(text: s.about);
    final user = TextEditingController(text: s.username);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.of(sheet).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Edit profile', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 10),
          TextField(controller: user, maxLength: 30, autocorrect: false, decoration: const InputDecoration(labelText: 'Username', prefixText: '@')),
          const SizedBox(height: 10),
          TextField(controller: about, maxLength: 140, decoration: const InputDecoration(labelText: 'About')),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: () async {
              final n = name.text.trim().isNotEmpty ? name.text.trim() : s.name;
              final u = user.text.trim().isNotEmpty ? user.text.trim().toLowerCase() : s.username;
              if (kHasBackend && Api.instance.loggedIn && u.isNotEmpty) {
                try {
                  await Api.instance.updateProfile(name: n, username: u, about: about.text.trim());
                } on ApiException catch (e) {
                  if (sheet.mounted) ScaffoldMessenger.of(sheet).showSnackBar(SnackBar(content: Text(e.message)));
                  return;
                }
              }
              s.toggle(() {
                s.name = n;
                s.username = u;
                s.about = about.text.trim();
              });
              if (sheet.mounted) Navigator.pop(sheet);
            },
            child: const Text('Save'),
          ),
        ]),
      ),
    );
  }

  void _passkeyInfo(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.verified_user_rounded, size: 56, color: Color(0xFF3E7C5A)),
            const SizedBox(height: 12),
            const Text('Fingerprint login is on', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'Next time you open BAATLY after logging out, tap "Log in with fingerprint" — no OTP needed. It works only on this phone.',
              textAlign: TextAlign.center,
              style: TextStyle(color: sheet.bc.muted, height: 1.4),
            ),
            const SizedBox(height: 18),
            FilledButton(onPressed: () => Navigator.pop(sheet), child: const Text('OK')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () async {
                Navigator.pop(sheet);
                try {
                  await Api.instance.disableFingerprint();
                  AppState.instance.setPasskey(false);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Fingerprint login turned off')));
                } on ApiException catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                  }
                }
              },
              child: const Text("Turn off fingerprint login", style: TextStyle(color: Color(0xFFE5392F))),
            ),
          ]),
        ),
      ),
    );
  }

  void _about(BuildContext context) {
    showAboutDialog(
      context: context,
      applicationName: 'BAATLY',
      applicationVersion: '0.1.0',
      applicationIcon: const BaatlyMark(size: 48),
      children: const [
        Text('Every conversation matters.\n\nMessages, calls and stories are end-to-end encrypted.'),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});
  @override
  Widget build(BuildContext context) => Material(
        // Material (not Container) so tap highlights are drawn inside the
        // rounded card instead of leaking out at the corners.
        color: context.bc.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: context.bc.line, width: 0.8)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0 && children[i - 1] is! _AdminRow) Divider(height: 0.8, thickness: 0.8, indent: 55, color: context.bc.line),
            c,
          ],
        ]),
      );
}

/// After creating a passkey from Settings, just go back.
class _PopBack extends StatelessWidget {
  const _PopBack();
  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    });
    return const Scaffold(body: SizedBox.shrink());
  }
}



/// Only there for people with a role.
class _AdminRow extends StatefulWidget {
  const _AdminRow();
  @override
  State<_AdminRow> createState() => _AdminRowState();
}

class _AdminRowState extends State<_AdminRow> {
  String _role = 'user';

  @override
  void initState() {
    super.initState();
    if (!kHasBackend || !Api.instance.loggedIn) return;
    Api.instance.request('GET', '/v1/me').then((d) {
      if (mounted) setState(() => _role = d['role'] as String? ?? 'user');
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => _role == 'user'
      ? const SizedBox.shrink()
      : ListTile(
          contentPadding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
      minTileHeight: 56,
      horizontalTitleGap: 13,
          leading: const IconTile(icon: Icons.admin_panel_settings_outlined),
          title: const Text('Admin', style: TextStyle(fontSize: 16.5, letterSpacing: -0.25)),
          trailing: Icon(Icons.chevron_right_rounded, color: context.bc.muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdminScreen(role: _role))),
        );
}
