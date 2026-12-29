import 'package:flutter/material.dart';

import 'palettes.dart';
import 'tokens.dart';

class AppTheme {
  AppTheme._();

  static ThemeData light([Palette p = basePalette]) {
    final sf = Surfaces.of(false, p);
    final scheme = ColorScheme.fromSeed(
      seedColor: p.light,
      brightness: Brightness.light,
    ).copyWith(
      primary: p.main(false),
      onPrimary: p.onMain(false),
      secondary: p.main(false),
      onSecondary: p.onMain(false),
      secondaryContainer: sf.raised,
      onSecondaryContainer: sf.text,
      primaryContainer: sf.raised,
      onPrimaryContainer: sf.text,
      surfaceTint: Colors.transparent,
      surfaceContainerHighest: sf.raised,
      surfaceContainerHigh: sf.raised,
      surfaceContainer: sf.surface,
      surfaceContainerLow: sf.surface,
      onSurfaceVariant: sf.muted,
      outline: sf.muted,
      outlineVariant: sf.line,
      surface: sf.surface,
      onSurface: sf.text,
      error: Mitti.error,
    );
    return _base(scheme, sf).copyWith(
      scaffoldBackgroundColor: sf.bg,
      dividerColor: sf.line,
      extensions: [BaatlyColors.from(p, sf, false)],
    );
  }

  static ThemeData dark([Palette p = basePalette]) {
    final sf = Surfaces.of(true, p);
    final scheme = ColorScheme.fromSeed(
      seedColor: p.light,
      brightness: Brightness.dark,
    ).copyWith(
      primary: p.main(true),
      onPrimary: p.onMain(true),
      secondary: p.main(true),
      onSecondary: p.onMain(true),
      secondaryContainer: sf.raised,
      onSecondaryContainer: sf.text,
      primaryContainer: sf.raised,
      onPrimaryContainer: sf.text,
      surfaceTint: Colors.transparent,
      surfaceContainerHighest: sf.raised,
      surfaceContainerHigh: sf.raised,
      surfaceContainer: sf.surface,
      surfaceContainerLow: sf.surface,
      onSurfaceVariant: sf.muted,
      outline: sf.muted,
      outlineVariant: sf.line,
      surface: sf.surface,
      onSurface: sf.text,
      error: const Color(0xFFF2B8B5),
    );
    return _base(scheme, sf).copyWith(
      scaffoldBackgroundColor: sf.bg,
      dividerColor: sf.line,
      extensions: [BaatlyColors.from(p, sf, true)],
    );
  }

  /// Geist reads best a touch tighter than Material's defaults.
  static const _t = TextStyle(letterSpacing: -0.15);
  static const _tight = TextTheme(
    headlineSmall: TextStyle(letterSpacing: -0.7, fontWeight: FontWeight.w600),
    titleLarge: TextStyle(letterSpacing: -0.5, fontWeight: FontWeight.w600),
    titleMedium: _t,
    titleSmall: _t,
    bodyLarge: _t,
    bodyMedium: _t,
    bodySmall: _t,
    labelLarge: _t,
    labelMedium: _t,
    labelSmall: _t,
  );

  static ThemeData _base(ColorScheme scheme, Surfaces sf) {
    final isDark = scheme.brightness == Brightness.dark;
    final text = sf.text;
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: 'Geist',
      brightness: scheme.brightness,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: text, displayColor: text).merge(_tight),
      appBarTheme: AppBarTheme(
        backgroundColor: sf.bg,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Geist',
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.5,
          color: text,
        ),
      ),
      cardTheme: CardThemeData(
        color: sf.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: BorderSide(color: sf.line)),
      ),
      listTileTheme: const ListTileThemeData(contentPadding: EdgeInsets.symmetric(horizontal: 20)),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: isDark ? sf.surface : Colors.white,
        modalBackgroundColor: isDark ? sf.surface : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: sf.menu,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: sf.menu,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: BorderSide(color: sf.line)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? sf.raised : sf.text,
        contentTextStyle: const TextStyle(fontFamily: 'Geist', fontSize: 14.5, color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        elevation: 4,
        shape: const StadiumBorder(),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        side: BorderSide(color: sf.line),
        backgroundColor: sf.raised,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: sf.raised,
          disabledForegroundColor: sf.muted,
          minimumSize: const Size.fromHeight(58),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontFamily: 'Geist',
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.onPrimary : Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected)
            ? scheme.primary
            : (isDark ? sf.raised : Color.lerp(sf.raised, Colors.black, 0.06)!)),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }
}

/// The blue of read ticks on a bubble of this colour. On a blue bubble it is a lighter one.
Color readTickOn(Color bubble) => bubble.computeLuminance() > 0.5 ? const Color(0xFF1677D8) : bubble.b > bubble.r ? const Color(0xFF9FDCFF) : const Color(0xFF4FC3FF);

/// Extra brand colours not covered by Material's ColorScheme.
@immutable
class BaatlyColors extends ThemeExtension<BaatlyColors> {
  final Color bg;
  final Color surface;
  final Color raised; // chips, search, incoming bubble on plain bg
  final Color text;
  final Color muted;
  final Color line;
  final Color outBubble;
  final Color onOutBubble;
  final Color inBubble;
  /// Menus and dialogs.
  final Color menu;
  /// Set for gradient themes: paint out-bubbles / send button with it.
  final Gradient? accentGradient;
  /// The colour that asks for attention: unread counts, new stories.
  final Color accent;
  /// Text on [accent].
  final Color onAccent;

  /// My bubbles, the send button, the open tab. A flat colour unless the theme has a gradient.
  Gradient get brand => accentGradient ?? LinearGradient(colors: [outBubble, outBubble]);
  Color get onBrand => onOutBubble;
  /// Read ticks on my bubble.
  Color get readTick => readTickOn(outBubble);
  /// Floating things: menus, the tab bar, round buttons.
  Color get glass => menu.withOpacity(bg.computeLuminance() < 0.5 ? 0.82 : 0.9);
  /// Round buttons and tiles on a dark screen: a little light from above.
  Gradient get lit => LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(raised, Colors.white, 0.05)!, surface]);

  const BaatlyColors({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.text,
    required this.muted,
    required this.line,
    required this.outBubble,
    required this.onOutBubble,
    required this.inBubble,
    required this.menu,
    this.accentGradient,
    required this.accent,
    required this.onAccent,
  });

  factory BaatlyColors.from(Palette p, Surfaces sf, bool dark) => BaatlyColors(
        bg: sf.bg,
        surface: sf.surface,
        raised: sf.raised,
        text: sf.text,
        muted: sf.muted,
        line: sf.line,
        outBubble: p.main(dark),
        onOutBubble: p.onMain(dark),
        inBubble: sf.bubble,
        menu: sf.menu,
        accentGradient: p.linear,
        accent: dark ? p.dark : p.light,
        onAccent: p.mono && dark ? const Color(0xFF200500) : p.onPrimary,
      );

  @override
  BaatlyColors copyWith() => this;

  @override
  BaatlyColors lerp(ThemeExtension<BaatlyColors>? other, double t) {
    if (other is! BaatlyColors) return this;
    return t < 0.5 ? this : other;
  }
}

extension BaatlyContext on BuildContext {
  BaatlyColors get bc => Theme.of(this).extension<BaatlyColors>()!;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get primary => Theme.of(this).colorScheme.primary;
  /// Text and icons on [primary].
  Color get onPrimary => Theme.of(this).colorScheme.onPrimary;
}
