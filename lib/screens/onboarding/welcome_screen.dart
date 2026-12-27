import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config.dart';
import '../../data/accounts.dart';
import '../../theme/tokens.dart';
import 'phone_screen.dart';

/// The first screen: two chat bubbles sharing a secret. Always dark, like the artwork.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final narrow = mq.size.width < 360;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Mitti.night,
        body: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(
                child: Column(children: [
                  Expanded(child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 200), child: const _Friends())),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(28, 4, 28, 22 + mq.padding.bottom),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Say it.\nOnly they hear it.', style: TextStyle(fontSize: narrow ? 34 : 42, height: 1.12, fontWeight: FontWeight.w600, letterSpacing: -1.8, color: Colors.white)),
                        ),
                        const SizedBox(height: 14),
                        const Text('Chats and calls that only you and your people can open.', style: TextStyle(fontSize: 17, height: 1.5, color: Color(0xFFCBBDB0))),
                        SizedBox(height: narrow ? 22 : 34),
                        if (Accounts.signedOutNotice) ...[
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(14)),
                            child: const Text('You were logged out. Your number is in use on another phone. Log in here to move BAATLY back to this one. Your chats are still on this phone.',
                                style: TextStyle(fontSize: 14.5, height: 1.45, color: Colors.white)),
                          ),
                          const SizedBox(height: 16),
                        ],
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: Mitti.terracottaLight, foregroundColor: Colors.white, minimumSize: const Size.fromHeight(60)),
                          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PhoneScreen())),
                          child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Continue with phone number')),
                        ),
                        const SizedBox(height: 18),
                        const _Legal(),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The artwork stands on the text; the name sits in the space above their heads.
class _Friends extends StatelessWidget {
  const _Friends();

  // Measured on the picture: 1080 wide, 1393 high, the heads start at 547.
  static const _ratio = 1393 / 1080, _heads = (1393 - 547) / 1080;

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
        delegate: _FriendsLayout(MediaQuery.of(context).padding.top),
        children: [
          // The picture's own colour at its top edge, for tall phones.
          LayoutId(id: 0, child: const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF1A0D09), Color(0xFF1A0D09), Mitti.night], stops: [0, 0.6, 1])))),
          LayoutId(id: 1, child: Image.asset('assets/brand/welcome.webp', fit: BoxFit.fill, excludeFromSemantics: true, filterQuality: FilterQuality.medium)),
          LayoutId(
            id: 2,
            child: const Text('BAATLY', style: TextStyle(fontSize: 33, height: 1, fontWeight: FontWeight.w600, letterSpacing: 13, color: Color(0xFFF9EBD2))),
          ),
        ],
      );
}

class _FriendsLayout extends MultiChildLayoutDelegate {
  final double top;
  _FriendsLayout(this.top);

  @override
  void performLayout(Size size) {
    // Full width; on short screens smaller, so the heads are never cut off.
    final w = math.min(size.width, (size.height - top - 8) / _Friends._heads);
    layoutChild(0, BoxConstraints.tight(size));
    positionChild(0, Offset.zero);
    layoutChild(1, BoxConstraints.tight(Size(size.width, size.width * _Friends._ratio)));
    // Short screens: same width, moved down, so there is never an edge at the sides.
    final heads = size.height - w * _Friends._heads;
    positionChild(1, Offset(0, w < size.width ? heads - 547 / 1080 * size.width : size.height - size.width * _Friends._ratio));
    final t = layoutChild(2, BoxConstraints.loose(size));
    final room = heads - top;
    positionChild(2, room < t.height + 40 ? Offset(0, -size.height) : Offset((size.width - t.width) / 2, top + (room - t.height) * 0.5));
  }

  @override
  bool shouldRelayout(_FriendsLayout old) => old.top != top;
}

class _Legal extends StatelessWidget {
  const _Legal();
  static const _style = TextStyle(fontSize: 12, color: Color(0xFFA39385));

  Widget _link(String label, String path) => InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => launchUrl(Uri.parse('$kApiBase$path'), mode: LaunchMode.externalApplication).ignore(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(label, style: _style.copyWith(color: const Color(0xFFE3D5C7), decoration: TextDecoration.underline, decorationColor: const Color(0xFFA39385))),
        ),
      );

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('By continuing, you agree to our ', style: _style),
          _link('Terms', '/terms'),
          const Text(' and ', style: _style),
          _link('Privacy Policy', '/privacy'),
        ],
      );
}
