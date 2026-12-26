import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/tokens.dart';
import 'phone_screen.dart';

/// The first screen. Always dark: the artwork is made for black.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Mitti.night,
        body: Stack(fit: StackFit.expand, children: [
          Image.asset('assets/brand/silk_tall.webp', fit: BoxFit.cover, alignment: Alignment.topCenter),
          const DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Color(0x00120E0C), Mitti.night], stops: [0, 0.25, 0.72])),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(28, 80, 28, 24),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Say it.\nOnly they hear it.',
                              style: TextStyle(fontSize: MediaQuery.of(context).size.width < 360 ? 34 : 42, height: 1.06, fontWeight: FontWeight.w600, letterSpacing: -2, color: Colors.white)),
                          const SizedBox(height: 16),
                          const Text('Chats and calls that only you and your people can open.', style: TextStyle(fontSize: 17, height: 1.45, color: Color(0xFFCBBDB0))),
                          const SizedBox(height: 34),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Mitti.terracottaLight, foregroundColor: Colors.white),
                            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PhoneScreen())),
                            child: const Text('Continue with phone number'),
                          ),
                          const SizedBox(height: 16),
                          const Center(
                            child: Text('By continuing, you agree to our Terms and Privacy Policy', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Color(0xFFA39385))),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
