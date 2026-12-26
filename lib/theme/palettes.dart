import 'package:flutter/material.dart';

import 'tokens.dart';

/// One colour theme the user can pick in Settings › Chats › Theme.
/// [light] is the brand colour on light backgrounds (deeper, readable with white text),
/// [dark] the one used on dark backgrounds (a bit brighter).
class Palette {
  final String name;
  final Color light;
  final Color dark;
  final Color onPrimary;
  final List<Color>? gradient;
  /// Black and white: my bubbles and buttons are white on black (black on white in light mode)
  /// and [light] / [dark] is only a small accent, for things that need attention.
  final bool mono;
  const Palette(this.name, this.light, this.dark, {this.onPrimary = Colors.white, this.gradient, this.mono = false});

  /// Bubbles, buttons, switches, links.
  Color main(bool isDark) => mono ? (isDark ? Colors.white : Colors.black) : (isDark ? dark : light);
  /// Text and icons on [main].
  Color onMain(bool isDark) => mono ? (isDark ? Colors.black : Colors.white) : onPrimary;

  bool get isGradient => gradient != null;

  /// What to paint a swatch / filled button with.
  Gradient? get linear => gradient == null
      ? null
      : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: gradient!);
}

const basePalette = Palette('Mitti', Mitti.terracotta, Mitti.terracottaLight);

const palettes = <Palette>[
  basePalette,
  Palette('Neem', Color(0xFF1F8A70), Color(0xFF2BA37F)),
  Palette('Neel', Color(0xFF2F5BD3), Color(0xFF4A74E8)),
  Palette('Jamun', Color(0xFF7B4FC9), Color(0xFF9466E0)),
  Palette('Gulabi', Color(0xFFC9446E), Color(0xFFE05C86)),
  Palette('Samundar', Color(0xFF0E8C9B), Color(0xFF14A7B8)),
  Palette('Kesar', Color(0xFFE06C00), Color(0xFFF57C00)),
  Palette('Aam', Color(0xFFC99500), Color(0xFFF2B705), onPrimary: Color(0xFF1A1A1A)),
  Palette('Lal', Color(0xFFC62828), Color(0xFFE53935)),
  Palette('Coffee', Color(0xFF7E4E33), Color(0xFFA0694A)),
  Palette('Pista', Color(0xFF5F8226), Color(0xFF7FA33A)),
  Palette('Aasmaan', Color(0xFF0A84C6), Color(0xFF29A3E0)),
  Palette('Indigo', Color(0xFF4A55C4), Color(0xFF6673E0)),
  Palette('Rani', Color(0xFFA12483), Color(0xFFC2389F)),
  Palette('Sona', Color(0xFFA8821F), Color(0xFFD4A93C), onPrimary: Color(0xFF1A1A1A)),
  Palette('Graphite', Color(0xFF566570), Color(0xFF8A9AA6)),
  Palette('Gulmohar', Color(0xFFE5533D), Color(0xFFFF6F59)),
  Palette('Mehroon', Color(0xFFA3324F), Color(0xFFC2456A)),
  Palette('Lavender', Color(0xFF7C5FD6), Color(0xFFA68BEB)),
  Palette('Mint', Color(0xFF13A57A), Color(0xFF2FCB98)),
  Palette('Chandan', Color(0xFF9C7445), Color(0xFFC9A06E)),
  Palette('Sage', Color(0xFF5E7D66), Color(0xFF8AA892)),
  Palette('Sunset', Color(0xFFE0566E), Color(0xFFFF7E5F), gradient: [Color(0xFFFF7E5F), Color(0xFFD94D8A)]),
  Palette('Ocean', Color(0xFF1F6FD0), Color(0xFF3B8BEB), gradient: [Color(0xFF2F80ED), Color(0xFF14B8A6)]),
  Palette('Aurora', Color(0xFF6A45C4), Color(0xFF8A63D8), gradient: [Color(0xFF7B4FC9), Color(0xFF2F80ED)]),
  Palette('Aam Ras', Color(0xFFE0661A), Color(0xFFF79A2E), gradient: [Color(0xFFF7B733), Color(0xFFFC4A1A)]),
  // Saved choices are numbers: only ever add at the end.
  Palette('Black', Color(0xFFD63E1A), Color(0xFFFF5B35), mono: true),
];

/// Current brand colour (light shade) for places without a BuildContext. Kept in sync by AppState.
Color brandColor = Mitti.terracottaLight;

Palette paletteAt(int i) => palettes[i.clamp(0, palettes.length - 1)];

/// What everything is painted on: cream and clay for Mitti, clean white and true black for the rest.
class Surfaces {
  final Color bg, surface, raised, bubble, text, muted, line, menu;
  const Surfaces(this.bg, this.surface, this.raised, this.bubble, this.text, this.muted, this.line, this.menu);

  static const _clayDark = Surfaces(Color(0xFF120E0C), Color(0xFF1C1613), Color(0xFF2A201B), Color(0xFF2A201B), Color(0xFFF5ECE3), Color(0xFFA39385), Color(0xFF2E2520), Color(0xFF241C18));
  static const _cream = Surfaces(Color(0xFFFBF6EF), Color(0xFFFFFFFF), Color(0xFFF1E7DB), Color(0xFFFFFFFF), Color(0xFF2A211C), Color(0xFF7F6F63), Color(0xFFEAE0D5), Color(0xFFFFFFFF));
  static const _dark = Surfaces(Color(0xFF000000), Color(0xFF141416), Color(0xFF222225), Color(0xFF222225), Color(0xFFFFFFFF), Color(0xFF98989F), Color(0xFF27272A), Color(0xFF1C1C1F));
  static const _light = Surfaces(Color(0xFFFFFFFF), Color(0xFFF5F5F7), Color(0xFFECECEF), Color(0xFFECECEF), Color(0xFF000000), Color(0xFF6B6B73), Color(0xFFE4E4E8), Color(0xFFFFFFFF));

  static Surfaces of(bool dark, [Palette p = basePalette]) => identical(p, basePalette) || p.name == basePalette.name ? (dark ? _clayDark : _cream) : (dark ? _dark : _light);
}
