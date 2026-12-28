import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter/services.dart';
import 'package:lottie/lottie.dart';

/// Google's animated Noto emoji (CC BY 4.0). They are in the app: nothing is downloaded.
class EmojiMotion {
  EmojiMotion._();

  static const _folder = 'assets/emoji_motion/';
  /// Which there are, and where in each (0..1) it looks like the emoji itself: some begin with nothing yet.
  static Map<String, double> _have = {};
  static final _open = <String, Future<LottieComposition?>>{};

  static Future<void> load() async {
    if (_have.isNotEmpty) return;
    try {
      _have = {
        for (final l in (await rootBundle.loadString('${_folder}index.txt')).trim().split('\n'))
          if (l.split(' ') case [final code, ...final at]) code: at.isEmpty ? 0 : double.parse(at.first),
      };
    } catch (_) {}
  }

  /// "❤️" -> 2764, "👍🏽" -> 1f44d_1f3fd.
  static String codeOf(String e) => [for (final r in e.runes) if (r != 0xFE0F) r.toRadixString(16)].join('_');

  /// How it looks when it isn't moving.
  static double restOf(String e) => _have[codeOf(e)] ?? 0;

  /// Each emoji of a message that is nothing else.
  static List<String> split(String t) => [for (final c in t.characters) if (c.trim().isNotEmpty) c];

  /// How [emoji] moves. Null: this one only has its picture.
  static Future<LottieComposition?> of(String emoji) {
    final code = codeOf(emoji);
    final had = _open.remove(code);
    final f = had ?? _read(code);
    _open[code] = f; // the newest at the end
    if (_open.length > 40) _open.remove(_open.keys.first);
    return f;
  }

  static Future<LottieComposition?> _read(String code) async {
    await load();
    if (!_have.containsKey(code)) return null;
    try {
      final b = await rootBundle.load('$_folder$code.lot');
      return await LottieComposition.fromBytes(gzip.decode(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes)));
    } catch (_) {
      return null;
    }
  }
}

/// How two emoji play together.
enum ComboStyle {
  /// They bump, and things fly off in all directions.
  burst,

  /// Things float up from them.
  rise,

  /// Things fall around them.
  rain,

  /// The second one circles the first.
  orbit,

  /// The first one flies to the second.
  fly
}

class EmojiCombo {
  final ComboStyle style;

  /// What flies around.
  final List<String> bits;
  const EmojiCombo(this.style, this.bits);

  static const _b = ComboStyle.burst, _u = ComboStyle.rise, _r = ComboStyle.rain, _o = ComboStyle.orbit, _f = ComboStyle.fly;

  /// In either order.
  static const _pairs = <(String, String), EmojiCombo>{
    ('❤️', '🔥'): EmojiCombo(_u, ['🔥', '❤️']),
    ('❤️', '🌹'): EmojiCombo(_r, ['🌹', '❤️']),
    ('😍', '🌹'): EmojiCombo(_r, ['🌹', '❤️']),
    ('😘', '❤️'): EmojiCombo(_u, ['❤️', '💋']),
    ('😍', '❤️'): EmojiCombo(_u, ['❤️', '💕']),
    ('🥰', '❤️'): EmojiCombo(_u, ['❤️', '💕']),
    ('🤗', '❤️'): EmojiCombo(_u, ['❤️', '✨']),
    ('💍', '❤️'): EmojiCombo(_b, ['💎', '❤️', '✨']),
    ('🎂', '🎉'): EmojiCombo(_b, ['🎈', '🎊', '✨']),
    ('🎂', '🥳'): EmojiCombo(_b, ['🎈', '🎊', '🎁']),
    ('🎂', '🎁'): EmojiCombo(_b, ['🎈', '🎀', '✨']),
    ('🎉', '🥳'): EmojiCombo(_b, ['🎊', '🎈', '✨']),
    ('🎉', '🎊'): EmojiCombo(_b, ['🎈', '✨', '⭐']),
    ('🥂', '🎉'): EmojiCombo(_b, ['✨', '🎊']),
    ('🏆', '🎉'): EmojiCombo(_b, ['⭐', '🎊', '✨']),
    ('💯', '🔥'): EmojiCombo(_u, ['🔥', '💯']),
    ('💪', '🔥'): EmojiCombo(_u, ['🔥', '💥']),
    ('😎', '🔥'): EmojiCombo(_u, ['🔥', '✨']),
    ('🏏', '🔥'): EmojiCombo(_b, ['🏏', '💥', '⭐']),
    ('🏏', '🏆'): EmojiCombo(_b, ['🇮🇳', '⭐', '🎊']),
    ('⚽', '🥅'): EmojiCombo(_f, ['⭐', '🎊']),
    ('🤝', '❤️'): EmojiCombo(_u, ['❤️', '✨']),
    ('🙏', '🌸'): EmojiCombo(_r, ['🌸', '🌼']),
    ('🙏', '❤️'): EmojiCombo(_u, ['❤️', '✨']),
    ('🪔', '✨'): EmojiCombo(_b, ['✨', '🎆', '⭐']),
    ('🪔', '🎆'): EmojiCombo(_b, ['✨', '🎇', '⭐']),
    ('🌧️', '☕'): EmojiCombo(_r, ['💧']),
    ('🌧️', '☔'): EmojiCombo(_r, ['💧']),
    ('☕', '❤️'): EmojiCombo(_u, ['❤️', '☕']),
    ('☕', '🍪'): EmojiCombo(_b, ['🍪', '✨']),
    ('🍕', '🍔'): EmojiCombo(_b, ['🍟', '😋']),
    ('✈️', '🌍'): EmojiCombo(_o, ['☁️']),
    ('✈️', '🏖️'): EmojiCombo(_f, ['☀️', '🌴']),
    ('🚀', '🌕'): EmojiCombo(_f, ['⭐', '✨']),
    ('🚀', '🔥'): EmojiCombo(_u, ['🔥', '⭐']),
    ('🌙', '⭐'): EmojiCombo(_r, ['⭐', '✨']),
    ('🌙', '😴'): EmojiCombo(_u, ['💤', '⭐']),
    ('🌍', '🌙'): EmojiCombo(_o, ['⭐']),
    ('💰', '🤑'): EmojiCombo(_r, ['💸', '🪙']),
    ('🤑', '💸'): EmojiCombo(_r, ['💸', '🪙']),
    ('😂', '🤣'): EmojiCombo(_b, ['😂', '🤣']),
    ('😭', '💔'): EmojiCombo(_r, ['💧', '💔']),
    ('😢', '💔'): EmojiCombo(_r, ['💧', '💔']),
    ('🎵', '💃'): EmojiCombo(_u, ['🎵', '🎶']),
    ('💃', '🕺'): EmojiCombo(_o, ['🎵', '✨']),
    ('🐱', '🐶'): EmojiCombo(_b, ['🐾', '❤️']),
    ('😡', '🔥'): EmojiCombo(_u, ['🔥', '💢']),
    ('👻', '🎃'): EmojiCombo(_o, ['🦇']),
  };

  /// The same one, twice or three times.
  static const _same = <String, ComboStyle>{'❤️': _u, '🔥': _u, '😘': _u, '🥰': _u, '😍': _u, '😭': _r, '😢': _r, '🌹': _r, '🌸': _r, '🎈': _u, '💸': _r, '💔': _r, '😴': _u};

  static String _bare(String e) => EmojiMotion.codeOf(e).split('_').where((x) => !RegExp(r'^1f3f[b-f]$').hasMatch(x)).join('_');
  static final _byCode = <String, EmojiCombo>{
    for (final e in _pairs.entries) ...{'${_bare(e.key.$1)}+${_bare(e.key.$2)}': e.value, '${_bare(e.key.$2)}+${_bare(e.key.$1)}': e.value},
  };
  static final _sameByCode = {for (final e in _same.entries) _bare(e.key): e.value};
  static int get count => _pairs.length;

  /// The combination these make, whatever their order or skin tone.
  static EmojiCombo? of(List<String> e) {
    if (e.length < 2 || e.length > 3) return null;
    final c = [for (final x in e) _bare(x)];
    if (c.toSet().length == 1) return EmojiCombo(_sameByCode[c.first] ?? _b, [e.first]);
    return e.length == 2 ? _byCode['${c[0]}+${c[1]}'] : null;
  }

  /// For [fly] and [orbit]: is the first of the two the one that moves?
  static bool firstMoves(List<String> e) => const {'2708', '1f680', '26bd', '1f319', '1f47b', '1f483'}.contains(_bare(e.first));
}
